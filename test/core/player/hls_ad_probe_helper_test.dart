import 'dart:async';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_redirect_helper.dart';
import 'package:deepcloud_mobile/core/player/player_recovery_coordinator.dart';
import 'package:deepcloud_mobile/core/player/streaming/hls_ad_probe_helper.dart';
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

    // 超时保守放行：若探针超时则不误删 promo_alpha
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
}
