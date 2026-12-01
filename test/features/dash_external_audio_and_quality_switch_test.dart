import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_service.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';
import 'package:deepcloud_mobile/core/player/player_recovery_coordinator.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';

void main() {
  group('DASH 外挂音轨(audioUrls)、海阔全角分号 Header 还原与多画质切换回归测试', () {
    final sampleDashPayload = jsonEncode({
      'urls': [
        'https://cdn.example.com/v_4k.m4s?deadline=1899999999&upsig=abc#isVideo=true#',
        'https://cdn.example.com/v_1080p60.m4s?deadline=1899999999&upsig=def#isVideo=true#',
        'https://cdn.example.com/v_1080p.m4s?deadline=1899999999&upsig=ghi#isVideo=true#',
        'https://cdn.example.com/v_720p.m4s?deadline=1899999999&upsig=jkl#isVideo=true#',
      ],
      'audioUrls': [
        'https://cdn.example.com/a_hi.m4s?deadline=1899999999&upsig=a1',
        'https://cdn.example.com/a_mid.m4s?deadline=1899999999&upsig=a2',
      ],
      'names': ['4K超清', '1080P60高帧率', '1080P高清', '720P高清'],
      'headers': [
        {
          'Referer': 'https://www.bilibili.com',
          'User-Agent': 'Mozilla/5.0 (Windows NT 10.0；； Win64；； x64) Chrome/124.0',
        },
      ],
    });

    test('1. PlaybackPayloadParser 正确提取 audioUrls 并还原全角分号 ；； 为标准 ASCII ;', () {
      final entries = HikerActionParser.parsePlaybackPayload(sampleDashPayload);
      expect(entries.length, equals(4));

      // audioUrls 长度短于 urls 时，末尾档位回退复用最后一条音轨
      expect(entries[0].audioUrl, equals('https://cdn.example.com/a_hi.m4s?deadline=1899999999&upsig=a1'));
      expect(entries[1].audioUrl, equals('https://cdn.example.com/a_mid.m4s?deadline=1899999999&upsig=a2'));
      expect(entries[2].audioUrl, equals('https://cdn.example.com/a_mid.m4s?deadline=1899999999&upsig=a2'));
      expect(entries[3].audioUrl, equals('https://cdn.example.com/a_mid.m4s?deadline=1899999999&upsig=a2'));

      // headers 全角分号还原为标准分号，且长度短于 urls 时回退最后一组 header
      for (final e in entries) {
        expect(e.headers['Referer'], equals('https://www.bilibili.com'));
        expect(e.headers['User-Agent'], equals('Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/124.0'));
        expect(isSafeHttpHeaderValue(e.headers['User-Agent']!), isTrue);
      }
    });

    test('2. MultiLineRacingEngine 保留多画质 DASH 全量候选轨与 audioUrl 且不误删', () async {
      final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
        rawPlayUrl: sampleDashPayload,
      );
      expect(winner.isMultiLine, isTrue);
      expect(winner.lineName, equals('4K超清'));
      expect(winner.audioUrl, equals('https://cdn.example.com/a_hi.m4s?deadline=1899999999&upsig=a1'));
      expect(winner.candidateTracks.length, equals(4));
      expect(winner.candidateTracks.every((t) => (t.audioUrl ?? '').isNotEmpty), isTrue);
      expect(winner.failedUrls, isEmpty);

      final built = PlayerTrackQualityEnricher.buildTracksFromRaceWinner(winner);
      expect(built.winnerTrack.label, equals('4K超清'));
      expect(built.winnerTrack.audioUrl, equals(winner.audioUrl));
      expect(built.tracks.length, equals(4));
    });

    test('3. 画质菜单保留精细档位名称，后台探测跳过 DASH 轨，切换画质保留 audioUrl', () async {
      final tracks = [
        const M3u8Track(label: '4K超清', url: 'https://cdn.example.com/v_4k.m4s', bandwidth: 0, audioUrl: 'https://cdn.example.com/a1.m4s'),
        const M3u8Track(label: '1080P60高帧率', url: 'https://cdn.example.com/v_1080p60.m4s', bandwidth: 0, audioUrl: 'https://cdn.example.com/a2.m4s'),
        const M3u8Track(label: '1080P高清', url: 'https://cdn.example.com/v_1080p.m4s', bandwidth: 0, audioUrl: 'https://cdn.example.com/a2.m4s'),
        const M3u8Track(label: '720P高清', url: 'https://cdn.example.com/v_720p.m4s', bandwidth: 0, audioUrl: 'https://cdn.example.com/a2.m4s'),
      ];

      final labels = PlayerTrackQualityEnricher.formatMenuLabels(tracks);
      expect(labels, equals(['4K', '1080P60高帧率', '1080P高清', '720P']));

      // 后台探测不应触碰或剔除已有 audioUrl 的 DASH 轨道
      var probeCalls = 0;
      final disc = await PlayerTrackQualityEnricher.discoverRemainingTracks(
        candidateTracks: tracks,
        activeTrack: tracks.first,
        resolveTrack: (t) async {
          probeCalls++;
          return [t];
        },
        analyzeM3u8: (_, __) async => const [],
        isSensitiveAuthUrl: (_) => false,
        isCancelled: () => false,
      );
      expect(probeCalls, equals(0));
      expect(disc.failedUrls, isEmpty);

      // 手动切换到 1080P60高帧率 后仍保留全部 4 档画质及对应 audioUrl
      final switched = PlayerTrackQualityEnricher.mergePreservedTracksAfterSwitch(
        preservedTracks: tracks,
        switchedFrom: tracks[1],
        resolvedBatch: [tracks[1]],
      );
      expect(switched.tracks.length, equals(4));
      expect(switched.currentTrack?.url, equals(tracks[1].url));
      expect(switched.currentTrack?.audioUrl, equals('https://cdn.example.com/a2.m4s'));

      // 解码宽高回写保留精细名称与 audioUrl
      final synced = PlayerTrackQualityEnricher.applyDecodedDimensionsToTracks(
        tracks: switched.tracks,
        currentTrack: switched.currentTrack,
        width: 1920,
        height: 1080,
      );
      expect(synced.currentTrack?.label, equals('1080P60高帧率'));
      expect(synced.currentTrack?.audioUrl, equals('https://cdn.example.com/a2.m4s'));
    });

    test('4. prepareExternalAudioTarget 经本地代理透传还原后的防盗链 Referer 与 User-Agent', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = null;
      String? seenReferer;
      String? seenUa;
      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      upstream.listen((req) async {
        seenReferer = req.headers.value('referer');
        seenUa = req.headers.value('user-agent');
        if (seenReferer != 'https://www.bilibili.com') {
          req.response.statusCode = HttpStatus.forbidden;
          await req.response.close();
          return;
        }
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set('content-type', 'audio/mp4');
        req.response.add(const [0, 0, 0, 24, 102, 116, 121, 112]);
        await req.response.close();
      });

      try {
        final proxyAudioUrl = await PlayerRecoveryCoordinator.prepareExternalAudioTarget(
          'http://127.0.0.1:${upstream.port}/audio.m4s',
          headers: const {
            'Referer': 'https://www.bilibili.com',
            'User-Agent': 'Mozilla/5.0 (Windows NT 10.0；； Win64；； x64) Chrome/124.0',
          },
        );
        expect(proxyAudioUrl, isNotNull);
        expect(proxyAudioUrl!, startsWith('http://127.0.0.1:'));

        final client = HttpClient();
        try {
          final req = await client.getUrl(Uri.parse(proxyAudioUrl));
          final res = await req.close();
          await res.drain<void>();
          expect(res.statusCode, equals(HttpStatus.ok));
          expect(seenReferer, equals('https://www.bilibili.com'));
          expect(seenUa, equals('Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/124.0'));
        } finally {
          client.close(force: true);
        }
      } finally {
        await LocalMediaProxyService.instance.stop();
        await upstream.close(force: true);
        HttpOverrides.global = prevOverrides;
      }
    });

    test('5. buildExternalAudioMpvCommands 采用 clr + append 避免 Unix : 分割 URL', () {
      const proxyAudio = 'http://127.0.0.1:19896/proxy?url=https%3A%2F%2Fcdn.example.com%2Fa.m4s';
      expect(
        buildExternalAudioMpvCommands(proxyAudio),
        equals([
          ['change-list', 'audio-files', 'clr', ''],
          ['change-list', 'audio-files', 'append', proxyAudio],
        ]),
      );
      expect(
        buildExternalAudioMpvCommands(null),
        equals([
          ['change-list', 'audio-files', 'clr', ''],
        ]),
      );
    });

    test('6. 外挂音轨错误与活跃推进期非致命错误不触发降级与假失败弹窗', () {
      final now = DateTime(2026, 12, 1, 14, 45, 0);
      expect(
        PlayerRecoveryCoordinator.isExternalAudioLoadError("Cannot open file 'http': No such file or directory"),
        isTrue,
      );
      expect(
        PlayerRecoveryCoordinator.shouldSuppressErrorForActivePlayback(
          errorText: "Cannot open file 'http': No such file or directory",
          hasRenderedFirstFrame: true,
          isPlaying: true,
          isBuffering: false,
          duration: const Duration(minutes: 3),
          lastPositionAdvanceAt: now.subtract(const Duration(milliseconds: 500)),
          now: now,
        ),
        isTrue,
      );
      // 尚未出首帧且无进度推进的真实硬失败不应被抑制
      expect(
        PlayerRecoveryCoordinator.shouldSuppressErrorForActivePlayback(
          errorText: 'HTTP error 403 Forbidden',
          hasRenderedFirstFrame: false,
          isPlaying: false,
          isBuffering: true,
          duration: Duration.zero,
          lastPositionAdvanceAt: null,
          now: now,
        ),
        isFalse,
      );
    });
  });
}
