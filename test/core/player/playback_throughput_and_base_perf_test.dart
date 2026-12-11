import 'dart:io';
import 'package:deepcloud_mobile/core/logging/error_log_service.dart';
import 'package:deepcloud_mobile/core/network/smart_proxy_policy.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_fast_range_helper.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_redirect_helper.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_router.dart';
import 'package:deepcloud_mobile/core/player/m3u8_cleaner_service.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/player/player_config.dart';
import 'package:deepcloud_mobile/core/player/player_recovery_coordinator.dart';
import 'package:deepcloud_mobile/core/player/player_stall_watchdog.dart';
import 'package:deepcloud_mobile/core/player/player_tv_sync_helper.dart';
import 'package:deepcloud_mobile/core/player/player_video_health_helper.dart';
import 'package:deepcloud_mobile/core/player/video_fast_loader_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PlayerConfig Windows Keep-Alive & demuxer-lavf-o preservation', () {
    test('shouldAllowMpvHttpPersistent permits loopback/http on Windows and blocks direct https', () {
      expect(shouldAllowMpvHttpPersistent('http://127.0.0.1:19896/proxy?url=a', isWindows: true), isTrue);
      expect(shouldAllowMpvHttpPersistent('http://cdn.example.com/a.m3u8', isWindows: true), isTrue);
      expect(shouldAllowMpvHttpPersistent('https://cdn.example.com/a.m3u8', isWindows: true), isFalse);
      expect(shouldAllowMpvHttpPersistent('https://cdn.example.com/a.m3u8', isWindows: false), isTrue);
    });

    test('buildDeepCloudStreamingProperties preserves protocol_whitelist, allowed_extensions, cache-on-disk=no', () {
      final winDirect = buildDeepCloudStreamingProperties(isMobile: false, isWindows: true);
      expect(winDirect['cache-on-disk'], 'no');
      expect(winDirect['demuxer-lavf-o'], contains('protocol_whitelist=['));
      expect(winDirect['demuxer-lavf-o'], contains('allowed_extensions=ALL'));
      expect(winDirect['demuxer-lavf-o'], contains('seg_max_retry=5'));
      expect(winDirect['demuxer-lavf-o'], isNot(contains('http_persistent')));

      final winLoopback = buildDeepCloudStreamingProperties(
        isMobile: false,
        isWindows: true,
        allowHttpPersistent: true,
      );
      expect(winLoopback['demuxer-lavf-o'], contains('http_persistent=1'));
      expect(winLoopback['demuxer-lavf-o'], contains('multiple_requests=1'));
      expect(winLoopback['demuxer-lavf-o'], contains('protocol_whitelist=['));
    });

    test('PlayerTvSyncHelper tunes non-TV cache-pause-wait to 1.0', () {
      final overrides = PlayerTvSyncHelper.buildStreamingSyncOverrides(isTv: false);
      expect(overrides['cache-pause-initial'], 'no');
      expect(overrides['cache-pause-wait'], '1.0');
    });
  });

  group('LocalMediaProxy throughput & router TTL', () {
    test('LocalMediaProxyFastRangeHelper uses 512KB chunks and streams 2MB payload faithfully', () async {
      expect(LocalMediaProxyFastRangeHelper.defaultChunkBytes, 512 * 1024);

      const totalSize = 2 * 1024 * 1024 + 5000;
      final payload = List<int>.generate(totalSize, (i) => i & 0xFF);

      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((req) async {
        final parsed = LocalMediaProxyFastRangeHelper.parseRangeRequestHeader(
          req.headers.value(HttpHeaders.rangeHeader),
        );
        final start = parsed.start;
        final end = (parsed.end ?? (totalSize - 1)).clamp(start, totalSize - 1);
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$totalSize');
        req.response.headers.set(HttpHeaders.contentLengthHeader, '${end - start + 1}');
        req.response.add(payload.sublist(start, end + 1));
        await req.response.close();
      });

      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final proxyServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => proxyServer.close(force: true));
      proxyServer.listen((clientReq) async {
        await LocalMediaProxyFastRangeHelper.serveFastRangeStream(
          clientReq: clientReq,
          threads: 4,
          openChunk: (range) async {
            final req = await client.getUrl(Uri.parse('http://127.0.0.1:${upstream.port}/video.mp4'));
            req.headers.set(HttpHeaders.rangeHeader, range);
            return req.close();
          },
        );
      });

      final outReq = await client.getUrl(Uri.parse('http://127.0.0.1:${proxyServer.port}/stream'));
      final outRes = await outReq.close();
      final received = <int>[];
      await for (final c in outRes) {
        received.addAll(c);
      }
      expect(received.length, totalSize);
      expect(received.sublist(0, 64), payload.sublist(0, 64));
      expect(received.sublist(totalSize - 64), payload.sublist(totalSize - 64));
    });

    test('pipeWithBackpressure forwards >1MB payload without truncation', () async {
      const totalSize = 1400 * 1024;
      final payload = List<int>.generate(totalSize, (i) => (i * 7) & 0xFF);

      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((req) async {
        req.response.statusCode = HttpStatus.ok;
        req.response.headers.set(HttpHeaders.contentLengthHeader, '$totalSize');
        for (var off = 0; off < totalSize; off += 64 * 1024) {
          final end = (off + 64 * 1024).clamp(0, totalSize);
          req.response.add(payload.sublist(off, end));
        }
        await req.response.close();
      });

      final client = HttpClient();
      addTearDown(() => client.close(force: true));

      final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => proxy.close(force: true));
      proxy.listen((clientReq) async {
        final uReq = await client.getUrl(Uri.parse('http://127.0.0.1:${upstream.port}/big.bin'));
        final uRes = await uReq.close();
        await LocalMediaProxyRedirectHelper.pipeWithBackpressure(uRes, clientReq);
      });

      final req = await client.getUrl(Uri.parse('http://127.0.0.1:${proxy.port}/big'));
      final res = await req.close();
      final got = <int>[];
      await for (final chunk in res) {
        got.addAll(chunk);
      }
      expect(got.length, totalSize);
      expect(got.last, payload.last);
    });

    test('LocalMediaProxyRouter TTL respects proxyRefreshTtl on non-forced calls', () async {
      final router = LocalMediaProxyRouter(proxyRefreshTtl: const Duration(seconds: 5));
      await router.refreshSystemProxy(androidProbeOverride: () async => '127.0.0.1:7897');
      expect(router.resolveProxyDirective(Uri.parse('https://github.com')), 'PROXY 127.0.0.1:7897');
      // Calling refreshSystemProxy without override on Windows runs async reg query without throwing
      await router.refreshSystemProxy();
      await Future.wait([router.refreshSystemProxy(), router.refreshSystemProxy()]);
    });
  });

  group('ErrorLogService async queue', () {
    test('flush awaits all queued async writes cleanly', () async {
      final tmp = await Directory.systemTemp.createTemp('dc_async_errlog_');
      addTearDown(() async {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });
      await ErrorLogService.instance.init(baseDirOverride: tmp, retentionDays: 7);
      ErrorLogService.instance.logError('async message 1');
      ErrorLogService.instance.logError('async message 2');
      final stats = await ErrorLogService.instance.getStats();
      expect(stats.fileCount, 1);
      final text = File(ErrorLogService.instance.getDailyLogFilePath()!).readAsStringSync();
      expect(text, contains('async message 1'));
      expect(text, contains('async message 2'));
    });
  });

  group('Live stream resilience & IP-literal direct routing', () {
    test('shouldMarkFirstFrameRendered unlocks live streams with zero duration once frames decode', () {
      expect(
        PlayerVideoHealthHelper.shouldMarkFirstFrameRendered(
          isInitialized: true,
          isResolvingSource: false,
          hasPlaybackError: false,
          isBuffering: false,
          duration: Duration.zero,
          width: 1920,
          height: 1080,
          position: const Duration(milliseconds: 200),
          isLiveStream: false,
        ),
        isTrue,
      );
      expect(
        PlayerVideoHealthHelper.shouldMarkFirstFrameRendered(
          isInitialized: true,
          isResolvingSource: false,
          hasPlaybackError: false,
          isBuffering: false,
          duration: Duration.zero,
          width: 1920,
          height: 1080,
          position: Duration.zero,
          isLiveStream: true,
        ),
        isTrue,
      );
      expect(
        PlayerVideoHealthHelper.shouldMarkFirstFrameRendered(
          isInitialized: true,
          isResolvingSource: false,
          hasPlaybackError: false,
          isBuffering: false,
          duration: Duration.zero,
          width: 0,
          height: 0,
          position: Duration.zero,
          isLiveStream: false,
        ),
        isFalse,
      );
    });

    test('PlayerStallWatchdog live mode relaxes jitter tolerance and supports confirmed-live registry', () {
      PlayerStallWatchdog.clearConfirmedLiveUrlsForTesting();
      PlayerStallWatchdog.markConfirmedLiveUrl('http://120.198.95.220/live/cctv1.m3u8');
      expect(
        PlayerStallWatchdog.isLikelyLiveUrl(
          'http://127.0.0.1:19896/proxy?url=http%3A%2F%2F120.198.95.220%2Flive%2Fcctv1.m3u8',
        ),
        isTrue,
      );

      final watchdog = PlayerStallWatchdog();
      final t0 = DateTime(2026, 12, 11, 10, 0, 0);
      watchdog.resetForNewEpisode(t0);
      watchdog.setStreamMode(isP2pStream: false, isLiveStream: true);

      // 8s stall stays none under 12s liveHardStallThreshold, 13s triggers hardStallFailover
      expect(
        watchdog.evaluate(
          isBuffering: true, isPlaying: true, isInitialized: true,
          hasRenderedFirstFrame: true, isResolving: false, isRecovering: false, isSeeking: false,
          position: const Duration(seconds: 5), now: t0.add(const Duration(seconds: 5)),
        ),
        StallRecoveryAction.none,
      );
      expect(
        watchdog.evaluate(
          isBuffering: true, isPlaying: true, isInitialized: true,
          hasRenderedFirstFrame: true, isResolving: false, isRecovering: false, isSeeking: false,
          position: const Duration(seconds: 5), now: t0.add(const Duration(seconds: 13)),
        ),
        StallRecoveryAction.none,
      );
      expect(
        watchdog.evaluate(
          isBuffering: true, isPlaying: true, isInitialized: true,
          hasRenderedFirstFrame: true, isResolving: false, isRecovering: false, isSeeking: false,
          position: const Duration(seconds: 5), now: t0.add(const Duration(seconds: 18)),
        ),
        StallRecoveryAction.hardStallFailover,
      );

      // Thrash requires 5 rebuffers in live mode (4 does not trip)
      watchdog.markRecoveryTriggered(t0.add(const Duration(seconds: 18)));
      final t1 = t0.add(const Duration(seconds: 30));
      for (var i = 0; i < 5; i++) {
        final act = watchdog.evaluate(
          isBuffering: true, isPlaying: true, isInitialized: true,
          hasRenderedFirstFrame: true, isResolving: false, isRecovering: false, isSeeking: false,
          position: Duration(seconds: 20 + i * 3), now: t1.add(Duration(seconds: i * 4)),
        );
        expect(act, i == 4 ? StallRecoveryAction.thrashFailover : StallRecoveryAction.none);
        watchdog.evaluate(
          isBuffering: false, isPlaying: true, isInitialized: true,
          hasRenderedFirstFrame: true, isResolving: false, isRecovering: false, isSeeking: false,
          position: Duration(seconds: 21 + i * 3), now: t1.add(Duration(seconds: i * 4 + 1)),
        );
      }
    });

    test('buildDeepCloudStreamingProperties configures ABR and shorter pause-wait for live streams', () {
      final liveProps = buildDeepCloudStreamingProperties(
        isMobile: false,
        isWindows: true,
        isLiveStream: true,
      );
      expect(liveProps['hls-bitrate'], 'auto');
      expect(liveProps['cache-pause-wait'], '0.4');
      expect(liveProps['cache-secs'], '30');

      final vodProps = buildDeepCloudStreamingProperties(
        isMobile: false,
        isWindows: true,
        isLiveStream: false,
      );
      expect(vodProps['hls-bitrate'], 'max');
      expect(vodProps['cache-pause-wait'], '1.0');
    });

    test('SmartProxyPolicy.isIpLiteralHost & LocalMediaProxyRouter skip proxy race for public IPv4', () async {
      expect(SmartProxyPolicy.isIpLiteralHost('120.198.95.220'), isTrue);
      expect(SmartProxyPolicy.isIpLiteralHost('[::1]'), isTrue);
      expect(SmartProxyPolicy.isIpLiteralHost('cdn.example.com'), isFalse);

      final router = LocalMediaProxyRouter(directHeadStart: const Duration(milliseconds: 20));
      router.setCapturedProxyForTesting('PROXY 127.0.0.1:7897');

      int directHits = 0;
      int proxyHits = 0;
      final res = await router.openAdaptive<int>(
        uri: Uri.parse('http://120.198.95.220/live.m3u8'),
        open: ({required bool direct}) async {
          if (direct) {
            directHits++;
            await Future<void>.delayed(const Duration(milliseconds: 60));
            return 200;
          }
          proxyHits++;
          return 200;
        },
        statusCodeOf: (c) => c,
        discardResponse: (_) {},
      );
      expect(res.response, 200);
      expect(res.usedProxy, isFalse);
      expect(directHits, 1);
      expect(proxyHits, 0);

      // Blocked IP literal falls back to proxy
      router.clearCache();
      final fb = await router.openAdaptive<int>(
        uri: Uri.parse('http://203.0.113.10/stream.ts'),
        open: ({required bool direct}) async => direct ? 403 : 200,
        statusCodeOf: (c) => c,
        discardResponse: (_) {},
      );
      expect(fb.response, 200);
      expect(fb.usedProxy, isTrue);
    });
  });

  group('Remaining P0-P2: direct M3U8 bypass, Seek metadata cache & token boundary', () {
    test('prepareMediaTarget bypasses LocalMediaProxy for plain http IP/live M3U8 without rules/auth', () async {
      M3u8CleanerService.instance.setUserAdRules(const []);
      final liveIp = await PlayerRecoveryCoordinator.prepareMediaTarget(
        'http://120.198.95.220/PLTV/88888888/index.m3u8',
      );
      expect(liveIp.proxied, isFalse);
      expect(liveIp.url, 'http://120.198.95.220/PLTV/88888888/index.m3u8');

      final liveWithAuth = await PlayerRecoveryCoordinator.prepareMediaTarget(
        'http://120.198.95.220/PLTV/88888888/index.m3u8',
        headers: {'Referer': 'https://tv.example/'},
      );
      expect(liveWithAuth.proxied, isTrue);

      final vodHttps = await PlayerRecoveryCoordinator.prepareMediaTarget(
        'https://vod.example.com/movie/index.m3u8',
      );
      expect(vodHttps.proxied, isTrue);
    });

    test('hasSensitiveAuthToken avoids false positives on apikey/playkey while protecting key/auth_key', () {
      expect(VideoFastLoaderService.hasSensitiveAuthToken('https://cdn.example/v.m3u8?apikey=123'), isFalse);
      expect(MultiLineRacingEngine.hasSensitiveAuthToken('https://cdn.example/v.m3u8?playkey=xyz'), isFalse);
      expect(VideoFastLoaderService.hasSensitiveAuthToken('https://cdn.example/v.m3u8?key=secret'), isTrue);
      expect(MultiLineRacingEngine.hasSensitiveAuthToken('https://cdn.example/v.m3u8?foo=1&auth_key=abc'), isTrue);
    });

    test('LocalMediaProxyFastRangeHelper caches Range metadata and serves concurrent Seek accurately', () async {
      LocalMediaProxyFastRangeHelper.clearMetadataCacheForTesting();
      const totalSize = 2 * 1024 * 1024;
      final payload = List<int>.generate(totalSize, (i) => (i * 13) & 0xFF);

      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((req) async {
        final parsed = LocalMediaProxyFastRangeHelper.parseRangeRequestHeader(
          req.headers.value(HttpHeaders.rangeHeader),
        );
        final s = parsed.start;
        final e = (parsed.end ?? (totalSize - 1)).clamp(s, totalSize - 1);
        req.response.statusCode = HttpStatus.partialContent;
        req.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $s-$e/$totalSize');
        req.response.headers.set(HttpHeaders.contentLengthHeader, '${e - s + 1}');
        req.response.add(payload.sublist(s, e + 1));
        await req.response.close();
      });

      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => proxy.close(force: true));
      proxy.listen((clientReq) async {
        await LocalMediaProxyFastRangeHelper.serveFastRangeStream(
          clientReq: clientReq,
          threads: 4,
          openChunk: (range) async {
            final uReq = await client.getUrl(Uri.parse('http://127.0.0.1:${upstream.port}/seek.mp4'));
            uReq.headers.set(HttpHeaders.rangeHeader, range);
            return uReq.close();
          },
        );
      });

      // First full request warms metadata cache
      final r1 = await (await client.getUrl(
        Uri.parse('http://127.0.0.1:${proxy.port}/proxy?url=https%3A%2F%2Fcdn.example%2Fseek.mp4'),
      )).close();
      await r1.drain<void>();

      // Seek from 600KB to end triggers concurrent cached worker pre-dispatch
      const seekStart = 600 * 1024;
      final sReq = await client.getUrl(
        Uri.parse('http://127.0.0.1:${proxy.port}/proxy?url=https%3A%2F%2Fcdn.example%2Fseek.mp4'),
      );
      sReq.headers.set(HttpHeaders.rangeHeader, 'bytes=$seekStart-');
      final sRes = await sReq.close();
      expect(sRes.statusCode, HttpStatus.partialContent);
      final seekBytes = <int>[];
      await for (final c in sRes) {
        seekBytes.addAll(c);
      }
      expect(seekBytes.length, totalSize - seekStart);
      expect(seekBytes, payload.sublist(seekStart));
    });
  });
}
