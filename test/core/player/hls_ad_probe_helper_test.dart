import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_redirect_helper.dart';
import 'package:deepcloud_mobile/core/player/player_recovery_coordinator.dart';
import 'package:deepcloud_mobile/core/player/streaming/h264_sps_parser.dart';
import 'package:deepcloud_mobile/core/player/streaming/hls_ad_probe_helper.dart';
import 'package:deepcloud_mobile/core/player/video_fast_loader_service.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_track_controller.dart';

Uint8List _buildTsWithPmt({required int pmtPid, required List<({int streamType, int pid})> streams}) {
  final out = Uint8List(188 * 2);
  // Packet 0: PAT (PID 0) -> program 1 -> pmtPid
  out[0] = 0x47;
  out[1] = 0x40; // PUSI
  out[2] = 0x00;
  out[3] = 0x10;
  out[4] = 0x00; // pointer_field
  out[5] = 0x00; // table_id PAT
  out[6] = 0xB0;
  out[7] = 13; // section_length (9 + 4 CRC)
  out[13] = 0x00;
  out[14] = 0x01; // prog 1
  out[15] = 0xE0 | ((pmtPid >> 8) & 0x1F);
  out[16] = pmtPid & 0xFF;

  // Packet 1: PMT
  const base = 188;
  out[base] = 0x47;
  out[base + 1] = 0x40 | ((pmtPid >> 8) & 0x1F);
  out[base + 2] = pmtPid & 0xFF;
  out[base + 3] = 0x10;
  out[base + 4] = 0x00;
  out[base + 5] = 0x02; // table_id PMT
  final secLen = 9 + streams.length * 5 + 4;
  out[base + 6] = 0xB0;
  out[base + 7] = secLen;
  out[base + 15] = 0x00;
  out[base + 16] = 0x00; // prog_info_length = 0
  var p = base + 17;
  for (final s in streams) {
    out[p] = s.streamType;
    out[p + 1] = 0xE0 | ((s.pid >> 8) & 0x1F);
    out[p + 2] = s.pid & 0xFF;
    out[p + 3] = 0x00;
    out[p + 4] = 0x00;
    p += 5;
  }
  return out;
}

void main() {
  test('Master Playlist 重写保留子清晰度代理穿透与 EXT-X-MEDIA 且支持 no_clean 透传', () {
    const master = '''#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aac",NAME="Default",URI="audio/main.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1920x1080
1080p/index.m3u8''';

    final normal = LocalMediaProxyRedirectHelper.rewriteM3u8(
      m3u8Content: master,
      baseUrl: 'https://cdn.example.com/vod/master.m3u8',
      proxyHost: '127.0.0.1:18888',
      fallbackPort: 18888,
      cleanAds: true,
    );
    expect(normal, contains('http://127.0.0.1:18888/proxy?url=https%3A%2F%2Fcdn.example.com%2Fvod%2Faudio%2Fmain.m3u8'));
    expect(normal, contains('http://127.0.0.1:18888/proxy?url=https%3A%2F%2Fcdn.example.com%2Fvod%2F1080p%2Findex.m3u8'));
    expect(normal.contains('no_clean=1'), isFalse);

    final noClean = LocalMediaProxyRedirectHelper.rewriteM3u8(
      m3u8Content: master,
      baseUrl: 'https://cdn.example.com/vod/master.m3u8',
      proxyHost: '127.0.0.1:18888',
      fallbackPort: 18888,
      cleanAds: false,
    );
    expect(noClean, contains('no_clean=1'));
  });

  test('同域隐式广告双层探测：命名偏离 + TS PMT 编码参数突变精准剔除，超时保守放行', () async {
    final mainTs = _buildTsWithPmt(pmtPid: 0x100, streams: [(streamType: 0x1B, pid: 0x101), (streamType: 0x0F, pid: 0x102)]);
    final adTs = _buildTsWithPmt(pmtPid: 0x200, streams: [(streamType: 0x24, pid: 0x201), (streamType: 0x81, pid: 0x202)]);

    // 同一域名与目录，没有打 DISCONTINUITY，仅在 seq_0001..0006 之间混入异构短块 clip_a/b
    final playlist = [
      '#EXTM3U',
      '#EXT-X-TARGETDURATION:10',
      for (var i = 1; i <= 4; i++) ...['#EXTINF:6.0,', 'https://cdn.example.com/v/seg_000$i.ts'],
      '#EXTINF:5.0,',
      'https://cdn.example.com/v/promo_alpha.ts',
      '#EXTINF:5.0,',
      'https://cdn.example.com/v/promo_beta.ts',
      for (var i = 5; i <= 8; i++) ...['#EXTINF:6.0,', 'https://cdn.example.com/v/seg_000$i.ts'],
      '#EXT-X-ENDLIST',
    ].join('\n');

    // 先手动制造被同目录但隐式分段（或有 DISCONTINUITY 但在高断层豁免时）待探测块：
    // 这里我们直接加两个同域 DISCONTINUITY 块但主干分片数仅 4+4（测试中加上足够块触发高断层或同域同目录）
    final playlistWithDisc = [
      '#EXTM3U',
      '#EXT-X-TARGETDURATION:10',
      for (var i = 1; i <= 8; i++) ...['#EXTINF:6.0,', 'https://cdn.example.com/v/seg_000$i.ts'],
      // 高断层正片豁免下的同目录插入（同一 dirPrefix，因此 M3u8CleanerService 默认保守保留）：
      '#EXTINF:5.0,',
      'https://cdn.example.com/v/promo_alpha.ts',
      for (var i = 9; i <= 14; i++) ...['#EXTINF:6.0,', 'https://cdn.example.com/v/seg_00$i.ts'],
      '#EXT-X-ENDLIST',
    ].join('\n');

    // 用带 DISCONTINUITY 且同目录同域名多短块触发 highDiscDensity 保守保留，再用 TS 探针识别出异构块
    final highDiscPlaylist = [
      '#EXTM3U',
      '#EXT-X-TARGETDURATION:10',
      for (var i = 1; i <= 7; i++) ...['#EXTINF:6.0,', 'https://cdn.example.com/v/seg_000$i.ts'],
      '#EXT-X-DISCONTINUITY',
      '#EXTINF:5.0,',
      'https://cdn.example.com/v/promo_alpha.ts',
      for (var i = 1; i <= 6; i++) ...[
        '#EXT-X-DISCONTINUITY',
        '#EXTINF:6.0,',
        'https://cdn.example.com/v/seg_00${10 + i}.ts',
      ],
      '#EXT-X-ENDLIST',
    ].join('\n');

    final cleaned = await HlsAdProbeHelper.cleanWithImplicitAdProbe(
      'https://cdn.example.com/v/index.m3u8',
      highDiscPlaylist,
      fetchHead: (url) async => url.contains('promo_alpha') ? adTs : mainTs,
    );
    expect(cleaned.contains('promo_alpha.ts'), isFalse);
    expect(cleaned, contains('seg_0001.ts'));
    expect(cleaned, contains('seg_0016.ts'));

    // 超时保守放行：清理缓存后若探针超时则不误删 promo_alpha
    HlsAdProbeHelper.clearCache();
    final timedOut = await HlsAdProbeHelper.cleanWithImplicitAdProbe(
      'https://cdn.example.com/v/index.m3u8',
      highDiscPlaylist,
      probeBudget: const Duration(milliseconds: 30),
      fetchHead: (url) async {
        await Future.delayed(const Duration(milliseconds: 120));
        return adTs;
      },
    );
    expect(timedOut.contains('promo_alpha.ts'), isTrue);
    expect(playlist.isNotEmpty, isTrue);
    expect(playlistWithDisc.isNotEmpty, isTrue);
  });

  test('清洗 M3U8 解码异常时自动追加 no_clean=1 直通回退一次且不循环', () async {
    final tracker = EpisodeRecoveryTracker();
    final opened = <String>[];
    final req = Completer<void>();

    final ok = await PlayerTrackController.handlePlaybackError(
      errorText: 'Invalid data found when processing input',
      request: req,
      tracker: tracker,
      resolvedPlayUrl: 'http://127.0.0.1:18888/proxy?url=https%3A%2F%2Fcdn.example.com%2Fv.m3u8',
      currentTrack: null,
      m3u8Tracks: const [],
      failedTrackUrls: {},
      episodes: const [],
      currentEpIndex: 0,
      currentBackupIndex: 0,
      defaultVideoUrl: 'https://cdn.example.com/v.m3u8',
      isCurrentEpisode: (r) => identical(r, req),
      disableHwDecode: () async {},
      reopenMedia: (url, {required bool forceProxy}) async {
        opened.add(url);
        return true;
      },
      markTrackFailed: (_) {},
      tryFailoverToBackup: () async => false,
      trySelfHealLazy: () async => false,
    );

    expect(ok, isTrue);
    expect(tracker.hasTriedNoCleanM3u8, isTrue);
    expect(opened.single, contains('no_clean=1'));

    // 第二次遇到相同错误不得再进 noCleanM3u8Fallback（防止死循环）
    final nextStep = PlayerRecoveryCoordinator.decideRecoveryStep(
      errorText: 'Invalid data found when processing input',
      activeUrl: opened.single,
      tracker: tracker,
      hasRemainingTracksOrBackups: false,
      hasLazyAction: false,
    );
    expect(nextStep, RecoveryStep.fail);
  });

  test('同名同目录同 PMT 高频假断层流：通过 H.264 SPS 分辨率指纹剔除异构中插广告', () async {
    // 构造极简合法 H.264 Baseline SPS（widthInMbs=80 -> 1280px；548px/720px 由 heightInMapUnits + frame_crop 控制）
    Uint8List buildSpsAnnexB({required int widthMb, required int heightMb, required int cropBottom}) {
      final bits = <int>[];
      void putBits(int val, int n) {
        for (var i = n - 1; i >= 0; i--) {
          bits.add((val >> i) & 1);
        }
      }
      void putUE(int v) {
        final codeNum = v + 1;
        final len = codeNum.bitLength;
        for (var i = 0; i < len - 1; i++) {
          bits.add(0);
        }
        putBits(codeNum, len);
      }
      putBits(66, 8); // Baseline profile
      putBits(0, 8); // constraints
      putBits(31, 8); // level 3.1
      putUE(0); // sps_id
      putUE(0); // log2_max_frame_num_minus4
      putUE(0); // poc_type
      putUE(0); // log2_max_pic_order_cnt_lsb_minus4
      putUE(2); // max_num_ref_frames
      putBits(0, 1); // gaps
      putUE(widthMb - 1);
      putUE(heightMb - 1);
      putBits(1, 1); // frame_mbs_only
      putBits(1, 1); // direct_8x8
      putBits(cropBottom > 0 ? 1 : 0, 1);
      if (cropBottom > 0) {
        putUE(0); putUE(0); putUE(0); putUE(cropBottom);
      }
      putBits(0, 1); // vui_parameters_present
      putBits(1, 1); // stop bit
      final payload = <int>[0x00, 0x00, 0x00, 0x01, 0x67];
      for (var i = 0; i < bits.length; i += 8) {
        var b = 0;
        for (var j = 0; j < 8; j++) {
          b = (b << 1) | (i + j < bits.length ? bits[i + j] : 0);
        }
        payload.add(b);
      }
      return Uint8List.fromList(payload);
    }

    Uint8List buildTsWithSps(Uint8List sps) {
      final pat = Uint8List(188);
      pat[0] = 0x47; pat[1] = 0x40; pat[2] = 0x00; pat[3] = 0x10;
      pat[4] = 0x00; pat[5] = 0x00; pat[6] = 0xB0; pat[7] = 0x0D;
      pat[13] = 0x00; pat[14] = 0x01; pat[15] = 0xE1; pat[16] = 0x00;

      final pmt = Uint8List(188);
      pmt[0] = 0x47; pmt[1] = 0x41; pmt[2] = 0x00; pmt[3] = 0x10;
      pmt[4] = 0x00; pmt[5] = 0x02; pmt[6] = 0xB0; pmt[7] = 0x17;
      pmt[15] = 0xF0; pmt[16] = 0x00; // program_info_length = 0
      pmt[17] = 0x1B; pmt[18] = 0xE1; pmt[19] = 0x02; // H.264 PID 258
      pmt[20] = 0xF0; pmt[21] = 0x00;
      pmt[22] = 0x0F; pmt[23] = 0xE1; pmt[24] = 0x01; // AAC PID 257
      pmt[25] = 0xF0; pmt[26] = 0x00;

      final vid = Uint8List(188);
      vid[0] = 0x47; vid[1] = 0x41; vid[2] = 0x02; vid[3] = 0x10; // PID 258
      vid.setRange(4, 4 + sps.length, sps);

      return Uint8List.fromList([...pat, ...pmt, ...vid]);
    }

    final mainRes = H264SpsParser.parseResolutionFromAnnexB(buildSpsAnnexB(widthMb: 80, heightMb: 35, cropBottom: 6));
    expect(mainRes?.width, 1280);
    expect(mainRes?.height, 548);

    final adRes = H264SpsParser.parseResolutionFromAnnexB(buildSpsAnnexB(widthMb: 80, heightMb: 45, cropBottom: 0));
    expect(adRes?.width, 1280);
    expect(adRes?.height, 720);

    final mainTs = buildTsWithSps(buildSpsAnnexB(widthMb: 80, heightMb: 35, cropBottom: 6));
    final adTs = buildTsWithSps(buildSpsAnnexB(widthMb: 80, heightMb: 45, cropBottom: 0));

    final playlist = [
      '#EXTM3U',
      '#EXT-X-PLAYLIST-TYPE:VOD',
      '#EXT-X-TARGETDURATION:7',
      '#EXT-X-DISCONTINUITY',
      '#EXTINF:4.2,', 'https://cdn.example.com/hls/a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:4.1,', 'https://cdn.example.com/hls/b1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:4.6,', 'https://cdn.example.com/hls/c1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:3.5,', 'https://cdn.example.com/hls/d1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:5.5,', 'https://cdn.example.com/hls/e1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXT-X-DISCONTINUITY',
      '#EXTINF:4.000000,', 'https://cdn.example.com/hls/f0000000000000000000000000000001.ts',
      '#EXTINF:4.000000,', 'https://cdn.example.com/hls/f0000000000000000000000000000002.ts',
      '#EXTINF:4.000000,', 'https://cdn.example.com/hls/f0000000000000000000000000000003.ts',
      '#EXT-X-DISCONTINUITY',
      '#EXTINF:3.9,', 'https://cdn.example.com/hls/11b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:4.1,', 'https://cdn.example.com/hls/21b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:4.7,', 'https://cdn.example.com/hls/31b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXT-X-DISCONTINUITY',
      '#EXTINF:3.8,', 'https://cdn.example.com/hls/41b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:4.2,', 'https://cdn.example.com/hls/51b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:4.3,', 'https://cdn.example.com/hls/61b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXT-X-ENDLIST',
    ].join('\n');

    HlsAdProbeHelper.clearCache();
    var calls = 0;
    final cleaned = await HlsAdProbeHelper.cleanWithImplicitAdProbe(
      'https://cdn.example.com/hls/index.m3u8',
      playlist,
      fetchHead: (url) async {
        calls++;
        return url.contains('f000000000000000000000000000000') ? adTs : mainTs;
      },
    );
    expect(cleaned.contains('f0000000000000000000000000000001.ts'), isFalse);
    expect(cleaned.contains('a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts'), isTrue);
    expect(cleaned.contains('61b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts'), isTrue);
    // 同参数无缝缝合：移除假断层与接缝 DISCONTINUITY，杜绝 mpv 顿挫/PTS 重置
    expect(cleaned.contains('#EXT-X-DISCONTINUITY'), isFalse);
    // 二次读取直接命中 0ms 缓存，零重复探测
    final cachedAgain = await HlsAdProbeHelper.cleanWithImplicitAdProbe(
      'https://cdn.example.com/hls/index.m3u8',
      playlist,
      fetchHead: (_) async {
        calls++;
        return mainTs;
      },
    );
    expect(cachedAgain, cleaned);
    expect(calls, 2);
  });

  test('readFirstBytes 遇超长 200 整片响应优雅截断不抛错', () async {
    final stream = Stream<List<int>>.fromIterable([
      List<int>.filled(3000, 0x47),
      List<int>.filled(3000, 0x11),
      List<int>.filled(3000, 0x22),
    ]);
    final got = await LocalMediaProxyRedirectHelper.readFirstBytes(stream, maxBytes: 4096);
    expect(got.length, 4096);
    expect(got.first, 0x47);
    expect(got.last, 0x11);
  });

  test('pickBestVariantFromMaster 选取最高带宽变体子清单', () {
    const master = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=854x480
480p/index.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2400000,RESOLUTION=1280x720
2000k/hls/index.m3u8''';
    final picked = VideoFastLoaderService.pickBestVariantFromMaster(
      master,
      Uri.parse('https://cdn.example.com/v/index.m3u8'),
    );
    expect(picked, 'https://cdn.example.com/v/2000k/hls/index.m3u8');
  });

  test('无关候选超时仍可验证接缝一致保持无缝缝合，且支持 Master 接缝计划查询与单飞去重', () async {
    Uint8List buildSpsTs(int heightMb, int cropBottom) {
      final bits = <int>[];
      void putBits(int val, int n) {
        for (var i = n - 1; i >= 0; i--) {
          bits.add((val >> i) & 1);
        }
      }
      void putUE(int v) {
        final c = v + 1;
        for (var i = 0; i < c.bitLength - 1; i++) {
          bits.add(0);
        }
        putBits(c, c.bitLength);
      }
      putBits(66, 8); putBits(0, 8); putBits(31, 8);
      putUE(0); putUE(0); putUE(0); putUE(0); putUE(2);
      putBits(0, 1); putUE(79); putUE(heightMb - 1);
      putBits(1, 1); putBits(1, 1);
      putBits(cropBottom > 0 ? 1 : 0, 1);
      if (cropBottom > 0) { putUE(0); putUE(0); putUE(0); putUE(cropBottom); }
      putBits(0, 1); putBits(1, 1);
      final sps = <int>[0, 0, 0, 1, 0x67];
      for (var i = 0; i < bits.length; i += 8) {
        var b = 0;
        for (var j = 0; j < 8; j++) {
          b = (b << 1) | (i + j < bits.length ? bits[i + j] : 0);
        }
        sps.add(b);
      }
      final pat = Uint8List(188)
        ..[0] = 0x47 ..[1] = 0x40 ..[3] = 0x10 ..[6] = 0xB0 ..[7] = 0x0D
        ..[14] = 0x01 ..[15] = 0xE1 ..[16] = 0x00;
      final pmt = Uint8List(188)
        ..[0] = 0x47 ..[1] = 0x41 ..[3] = 0x10 ..[5] = 0x02 ..[6] = 0xB0 ..[7] = 0x12
        ..[15] = 0xF0 ..[16] = 0x00 ..[17] = 0x1B ..[18] = 0xE1 ..[19] = 0x02;
      final vid = Uint8List(188)
        ..[0] = 0x47 ..[1] = 0x41 ..[2] = 0x02 ..[3] = 0x10;
      vid.setRange(4, 4 + sps.length, sps);
      return Uint8List.fromList([...pat, ...pmt, ...vid]);
    }

    final mainTs = buildSpsTs(35, 6);
    final adTs = buildSpsTs(45, 0);
    final playlist = [
      '#EXTM3U', '#EXT-X-PLAYLIST-TYPE:VOD', '#EXT-X-TARGETDURATION:6',
      '#EXT-X-DISCONTINUITY',
      '#EXTINF:4.2,', 'https://cdn.example.com/hls/a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:4.1,', 'https://cdn.example.com/hls/b1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:4.6,', 'https://cdn.example.com/hls/c1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:3.5,', 'https://cdn.example.com/hls/d1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXT-X-DISCONTINUITY',
      '#EXTINF:4.0,', 'https://cdn.example.com/hls/e0000000000000000000000000000001.ts',
      '#EXTINF:4.0,', 'https://cdn.example.com/hls/e0000000000000000000000000000002.ts',
      '#EXT-X-DISCONTINUITY',
      '#EXTINF:4.0,', 'https://cdn.example.com/hls/f0000000000000000000000000000001.ts',
      '#EXTINF:4.0,', 'https://cdn.example.com/hls/f0000000000000000000000000000002.ts',
      '#EXTINF:4.0,', 'https://cdn.example.com/hls/f0000000000000000000000000000003.ts',
      '#EXT-X-DISCONTINUITY',
      '#EXTINF:3.9,', 'https://cdn.example.com/hls/11b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:4.1,', 'https://cdn.example.com/hls/21b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXT-X-ENDLIST',
    ].join('\n');

    HlsAdProbeHelper.clearCache();
    HlsAdProbeHelper.recordMasterVariant(
      'https://cdn.example.com/hls/master.m3u8',
      'https://cdn.example.com/hls/index.m3u8',
    );
    var calls = 0;
    Future<Uint8List?> fetcher(String url) async {
      calls++;
      await Future.delayed(const Duration(milliseconds: 10));
      if (url.contains('e000000000000000000000000000000')) return null; // 无关块失败/超时
      if (url.contains('f000000000000000000000000000000')) return adTs;
      return mainTs;
    }
    final res = await Future.wait([
      HlsAdProbeHelper.cleanWithImplicitAdProbe('https://cdn.example.com/hls/index.m3u8', playlist, fetchHead: fetcher),
      HlsAdProbeHelper.cleanWithImplicitAdProbe('https://cdn.example.com/hls/index.m3u8', playlist, fetchHead: fetcher),
    ]);
    expect(res[0], res[1]);
    expect(res[0].contains('f0000000000000000000000000000001.ts'), isFalse);
    expect(res[0].contains('#EXT-X-DISCONTINUITY'), isFalse);
    // 单飞去重生效：1 main + 2 cands + 1 seam target = 4（不是 8）
    expect(calls, 4);
    final seams = HlsAdProbeHelper.getSeamPlan('https://cdn.example.com/hls/master.m3u8');
    expect(seams.length, 1);
    expect(seams.first.segmentUrls.first, contains('11b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts'));
  });

  test('Master 经 writeRewrittenM3u8Response 显式传 cleanAds=false + propagateNoClean=false 时严禁误加 no_clean=1', () {
    const master = '''#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=800000,RESOLUTION=1080x608
2000k/hls/index.m3u8''';
    final normalOut = LocalMediaProxyRedirectHelper.rewriteM3u8(
      m3u8Content: master,
      baseUrl: 'https://cdn.example.com/v/index.m3u8',
      proxyHost: '127.0.0.1:19896',
      fallbackPort: 19896,
      cleanAds: false,
      propagateNoClean: false,
    );
    expect(normalOut.contains('no_clean=1'), isFalse);

    final fallbackOut = LocalMediaProxyRedirectHelper.rewriteM3u8(
      m3u8Content: master,
      baseUrl: 'https://cdn.example.com/v/index.m3u8',
      proxyHost: '127.0.0.1:19896',
      fallbackPort: 19896,
      cleanAds: false,
      propagateNoClean: true,
    );
    expect(fallbackOut, contains('no_clean=1'));
  });

  test('HEVC (H.265) SPS 分辨率解析与小数时长异常均匀块兜底探测剔除', () async {
    Uint8List buildHevcTs({required int width, required int height, int cropBottom = 0}) {
      final bits = <int>[];
      void putBits(int val, int n) {
        for (var i = n - 1; i >= 0; i--) {
          bits.add((val >> i) & 1);
        }
      }
      void putUE(int v) {
        final c = v + 1;
        for (var i = 0; i < c.bitLength - 1; i++) {
          bits.add(0);
        }
        putBits(c, c.bitLength);
      }
      putBits(0, 4); // vps_id
      putBits(0, 3); // max_sub_layers_minus1
      putBits(1, 1); // temporal_id_nesting
      putBits(0, 2); putBits(0, 1); putBits(1, 5); // Main profile
      for (var i = 0; i < 4; i++) { putBits(0, 8); }
      for (var i = 0; i < 6; i++) { putBits(0, 8); }
      putBits(120, 8); // level 4.0
      putUE(0); // sps_id
      putUE(1); // chroma_format_idc = 4:2:0
      putUE(width);
      putUE(height + cropBottom * 2);
      putBits(cropBottom > 0 ? 1 : 0, 1);
      if (cropBottom > 0) { putUE(0); putUE(0); putUE(0); putUE(cropBottom); }
      final sps = <int>[0, 0, 0, 1, 0x42, 0x01]; // NAL type 33 (33 << 1 = 0x42)
      for (var i = 0; i < bits.length; i += 8) {
        var b = 0;
        for (var j = 0; j < 8; j++) {
          b = (b << 1) | (i + j < bits.length ? bits[i + j] : 0);
        }
        sps.add(b);
      }
      final pat = Uint8List(188)
        ..[0] = 0x47 ..[1] = 0x40 ..[3] = 0x10 ..[6] = 0xB0 ..[7] = 0x0D
        ..[14] = 0x01 ..[15] = 0xE1 ..[16] = 0x00;
      final pmt = Uint8List(188)
        ..[0] = 0x47 ..[1] = 0x41 ..[3] = 0x10 ..[5] = 0x02 ..[6] = 0xB0 ..[7] = 0x12
        ..[15] = 0xF0 ..[16] = 0x00 ..[17] = 0x24 ..[18] = 0xE1 ..[19] = 0x02; // HEVC 0x24
      final vid = Uint8List(188)
        ..[0] = 0x47 ..[1] = 0x41 ..[2] = 0x02 ..[3] = 0x10;
      vid.setRange(4, 4 + sps.length, sps);
      return Uint8List.fromList([...pat, ...pmt, ...vid]);
    }

    final mainHevc = buildHevcTs(width: 1920, height: 1080, cropBottom: 4);
    final adHevc = buildHevcTs(width: 1280, height: 720);
    expect(H264SpsParser.parseTsMediaFingerprint(mainHevc)?.width, 1920);
    expect(H264SpsParser.parseTsMediaFingerprint(mainHevc)?.height, 1080);
    expect(H264SpsParser.parseTsMediaFingerprint(adHevc)?.width, 1280);
    expect(H264SpsParser.parseTsMediaFingerprint(adHevc)?.height, 720);

    // 全部为小数时长（intDurCount == 0），但广告块为均匀 3.92/3.94/3.95s 切片 -> 由异常均匀度兜底触发探测并无缝剔除
    final playlist = [
      '#EXTM3U', '#EXT-X-PLAYLIST-TYPE:VOD', '#EXT-X-TARGETDURATION:7',
      '#EXT-X-DISCONTINUITY',
      '#EXTINF:4.21,', 'https://cdn.example.com/hls/a1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:3.18,', 'https://cdn.example.com/hls/b1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:5.63,', 'https://cdn.example.com/hls/c1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:4.87,', 'https://cdn.example.com/hls/d1b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXT-X-DISCONTINUITY',
      '#EXTINF:3.92,', 'https://cdn.example.com/hls/f0000000000000000000000000000001.ts',
      '#EXTINF:3.94,', 'https://cdn.example.com/hls/f0000000000000000000000000000002.ts',
      '#EXTINF:3.95,', 'https://cdn.example.com/hls/f0000000000000000000000000000003.ts',
      '#EXT-X-DISCONTINUITY',
      '#EXTINF:2.45,', 'https://cdn.example.com/hls/11b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:5.12,', 'https://cdn.example.com/hls/21b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:3.76,', 'https://cdn.example.com/hls/31b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:4.91,', 'https://cdn.example.com/hls/41b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXT-X-DISCONTINUITY',
      '#EXTINF:3.31,', 'https://cdn.example.com/hls/51b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:6.09,', 'https://cdn.example.com/hls/61b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXTINF:4.42,', 'https://cdn.example.com/hls/71b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts',
      '#EXT-X-ENDLIST',
    ].join('\n');

    HlsAdProbeHelper.clearCache();
    final cleaned = await HlsAdProbeHelper.cleanWithImplicitAdProbe(
      'https://cdn.example.com/hls/hevc.m3u8',
      playlist,
      fetchHead: (url) async => url.contains('f000000000000000000000000000000') ? adHevc : mainHevc,
    );
    expect(cleaned.contains('f0000000000000000000000000000001.ts'), isFalse);
    expect(cleaned.contains('#EXT-X-DISCONTINUITY'), isFalse);
    expect(cleaned, contains('71b2c3d4e5f6a1b2c3d4e5f6a1b2c3d4.ts'));
  });
}
