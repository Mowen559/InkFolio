import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/player_eof_and_progress_guard.dart';
import 'package:deepcloud_mobile/core/player/player_recovery_coordinator.dart';
import 'package:deepcloud_mobile/core/player/player_stall_watchdog.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_state_views.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  setUp(PlayerStallWatchdog.clearConfirmedLiveUrlsForTesting);

  group('直播流识别与生命周期回归测试', () {
    test('PlayerStallWatchdog 识别通用直播协议与 IPTV 路径特征', () {
      expect(PlayerStallWatchdog.isLikelyLiveUrl('http://120.198.95.220/pltv/88888888/224/3221226470/index.m3u8'), isTrue);
      expect(PlayerStallWatchdog.isLikelyLiveUrl('http://10.0.0.1/tvod/ch1/playlist.m3u8'), isTrue);
      expect(PlayerStallWatchdog.isLikelyLiveUrl('https://cdn.example.com/stream.m3u8#live#'), isTrue);
      expect(PlayerStallWatchdog.isLikelyLiveUrl('https://cdn.example.com/play.m3u8?live=1'), isTrue);
      expect(PlayerStallWatchdog.isLikelyLiveUrl('https://cdn.example.com/play.m3u8?is_live=1'), isTrue);
      expect(PlayerStallWatchdog.isLikelyLiveUrl('mms://stream.example.com/cctv1'), isTrue);
      expect(PlayerStallWatchdog.isLikelyLiveUrl('https://vod.example.com/movies/ep01/index.m3u8'), isFalse);
    });

    test('M3u8QualityService 对无 #EXT-X-ENDLIST 滚动列表标记为已确认直播流', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((req) {
        if (req.uri.path == '/live.m3u8') {
          req.response
            ..headers.contentType = ContentType('application', 'vnd.apple.mpegurl')
            ..write('#EXTM3U\n#EXT-X-VERSION:3\n#EXT-X-TARGETDURATION:6\n#EXT-X-MEDIA-SEQUENCE:100\n#EXTINF:6.0,\nseg100.ts\n');
        } else {
          req.response
            ..headers.contentType = ContentType('application', 'vnd.apple.mpegurl')
            ..write('#EXTM3U\n#EXT-X-VERSION:3\n#EXTINF:10.0,\nvod0.ts\n#EXT-X-ENDLIST\n');
        }
        req.response.close();
      });

      final liveUrl = 'http://127.0.0.1:${server.port}/live.m3u8';
      final vodUrl = 'http://127.0.0.1:${server.port}/vod.m3u8';
      await M3u8QualityService.instance.fetchAndAnalyze(liveUrl);
      await M3u8QualityService.instance.fetchAndAnalyze(vodUrl);

      expect(PlayerStallWatchdog.isLikelyLiveUrl(liveUrl), isTrue);
      expect(PlayerStallWatchdog.isLikelyLiveUrl(vodUrl), isFalse);
    });

    test('PlayerRecoveryCoordinator 对 duration==0 活跃直播流抑制瞬时报错', () {
      final suppressed = PlayerRecoveryCoordinator.shouldSuppressErrorForActivePlayback(
        errorText: 'tcp: timeout while reading segment',
        hasRenderedFirstFrame: true,
        isPlaying: true,
        isBuffering: false,
        duration: Duration.zero,
        lastPositionAdvanceAt: DateTime.now().subtract(const Duration(seconds: 4)),
        isLiveStream: true,
        videoWidth: 1920,
        videoHeight: 1080,
      );
      expect(suppressed, isTrue);

      final fatalNotSuppressedWhenStalled = PlayerRecoveryCoordinator.shouldSuppressErrorForActivePlayback(
        errorText: 'Failed to open http://127.0.0.1/404.m3u8',
        hasRenderedFirstFrame: false,
        isPlaying: false,
        isBuffering: true,
        duration: Duration.zero,
        lastPositionAdvanceAt: null,
        isLiveStream: true,
      );
      expect(fatalNotSuppressedWhenStalled, isFalse);
    });

    test('PlayerEofAndProgressGuard 对直播流永远禁止自动连播切集', () {
      expect(
        PlayerEofAndProgressGuard.isTooEarlyToAutoNext(
          position: const Duration(minutes: 45),
          duration: Duration.zero,
          isLiveStream: true,
        ),
        isTrue,
      );
      expect(
        PlayerEofAndProgressGuard.shouldInterceptPrematureEof(
          isStream: true,
          position: const Duration(seconds: 120),
          duration: Duration.zero,
          isLiveStream: true,
        ),
        isFalse,
      );
    });

    testWidgets('PlayerStateViews 直播报错卡片隐藏“下一集”并展示“换台”', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => PlayerStateViews.buildPlaybackErrorCard(
                context: context,
                errorMessage: 'err',
                onRetry: () {},
                onSwitchTrack: () {},
                hasAlternativeTracks: false,
                onOpenEpisodeDrawer: () {},
                hasEpisodes: true,
                onNextEpisode: () {},
                hasNextEpisode: true,
                onBack: () {},
                isLiveStream: true,
              ),
            ),
          ),
        ),
      );
      expect(find.text('重试'), findsOneWidget);
      expect(find.text('换台'), findsOneWidget);
      expect(find.text('下一集'), findsNothing);
      expect(find.text('选集'), findsNothing);
    });
  });
}
