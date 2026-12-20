import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/active_media_coordinator.dart';
import 'package:deepcloud_mobile/core/player/local_media_proxy_fast_range_helper.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/pip_restore_guard.dart';
import 'package:deepcloud_mobile/core/player/player_download_url_resolver.dart';
import 'package:deepcloud_mobile/core/player/player_eof_and_progress_guard.dart';
import 'package:deepcloud_mobile/core/player/player_launch_guard.dart';
import 'package:deepcloud_mobile/core/player/player_lock_and_switch_helper.dart';
import 'package:deepcloud_mobile/core/player/video_pip_manager.dart';

class _DirectHttpOverrides extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    PlayerLaunchGuard.resetForTest();
    ActiveMediaCoordinator.instance.resetForTest();
    LocalMediaProxyFastRangeHelper.clearMetadataCacheForTesting();
  });

  tearDown(() {
    PlayerLaunchGuard.resetForTest();
    ActiveMediaCoordinator.instance.resetForTest();
    LocalMediaProxyFastRangeHelper.clearMetadataCacheForTesting();
  });

  group('P0 生命周期与焦点隔离回归测试', () {
    testWidgets('1.1 pushNamedVideoPlayerWithNavigator 拦截重复路由并跟踪计数', (tester) async {
      final navKey = GlobalKey<NavigatorState>();
      var builds = 0;

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          routes: {
            '/player': (_) {
              builds++;
              return const Scaffold(body: Text('player-page'));
            },
          },
          home: const Scaffold(body: Text('home')),
        ),
      );

      final first = PlayerLaunchGuard.pushNamedVideoPlayerWithNavigator(
        navKey.currentState,
        pauseExistingVideo: false,
        arguments: {'videoUrl': 'https://example.com/v1.mp4'},
      );
      final blocked = await PlayerLaunchGuard.pushNamedVideoPlayerWithNavigator(
        navKey.currentState,
        pauseExistingVideo: false,
        arguments: {'videoUrl': 'https://example.com/v2.mp4'},
      );

      await tester.pumpAndSettle();
      expect(blocked, isNull);
      expect(builds, equals(1));
      expect(PlayerLaunchGuard.activeVideoRouteCount, equals(1));

      navKey.currentState!.pop();
      await tester.pumpAndSettle();
      await first;
      expect(PlayerLaunchGuard.activeVideoRouteCount, equals(0));
    });

    test('1.2 claimAudioSlot 仅暂停视频/小窗而不触发 closePip 销毁，恢复时重新暂停音频', () async {
      var videoPaused = 0;
      var audioPaused = 0;
      var pipClosed = 0;

      ActiveMediaCoordinator.instance.registerAudioPauseHandler(() => audioPaused++);
      ActiveMediaCoordinator.instance.registerPipCloseHandler(() => pipClosed++);

      final pipToken = ActiveMediaCoordinator.instance.claimVideoSlot(
        onPause: () => videoPaused++,
        isHandoff: true,
      );
      expect(audioPaused, equals(1));

      // 音频抢占：必须触发 videoPaused（让小窗 pausePip），不得触发 pipClosed
      ActiveMediaCoordinator.instance.claimAudioSlot();
      expect(videoPaused, equals(1));
      expect(pipClosed, equals(0));
      expect(ActiveMediaCoordinator.instance.isSlotActive(pipToken), isFalse);

      // 小窗恢复播放：通知协调器后暂停活跃音频
      expect(ActiveMediaCoordinator.instance.notifyVideoResumed(pipToken), isFalse);
      expect(audioPaused, 1);
      ActiveMediaCoordinator.instance.claimVideoSlot(onPause: () => videoPaused++);
      expect(audioPaused, equals(2));

      // 仅显式 closePip: true 时才执行关闭清理回调
      ActiveMediaCoordinator.instance.pauseActiveVideo(closePip: true);
      expect(videoPaused, equals(2));
      expect(pipClosed, equals(1));
    });

    test('1.2 VideoPipManager.pausePip 对空会话安全返回', () async {
      await expectLater(VideoPipManager.instance.pausePip(), completes);
    });

    test('1.3 prepareSourceSwitch 对同集切线保留安全断点、取消挂起探测并解除守卫抑制', () async {
      final pipGuard = PipRestoreGuard();
      pipGuard.arm(const Duration(seconds: 95), wasPlaying: true);
      final progressGuard = PlayerEofAndProgressGuard()
        ..earlyEofRetryCount = 2
        ..recordPosition(
          const Duration(seconds: 120),
          isRecovering: false,
          isResolving: false,
          isResumePending: false,
        );
      final req = Completer<void>();

      final inherit = PlayerLockAndSwitchHelper.prepareSourceSwitch(
        isNewEpisode: false,
        currentPosition: const Duration(seconds: 88),
        pendingResumePosition: null,
        pipRestoreGuard: pipGuard,
        progressGuard: progressGuard,
        qualityPrepareRequest: req,
      );

      expect(req.isCompleted, isTrue);
      expect(pipGuard.isArmed, isFalse);
      expect(progressGuard.earlyEofRetryCount, equals(0));
      expect(inherit, equals(const Duration(seconds: 120)));

      // 切换新剧集时应彻底清空断点并返回 null
      final freshInherit = PlayerLockAndSwitchHelper.prepareSourceSwitch(
        isNewEpisode: true,
        currentPosition: const Duration(seconds: 120),
        pendingResumePosition: const Duration(seconds: 120),
        pipRestoreGuard: pipGuard,
        progressGuard: progressGuard,
      );
      expect(freshInherit, isNull);
      expect(progressGuard.lastValidPosition, equals(Duration.zero));
    });
  });

  group('P1 锁屏键盘拦截与 FastRange 慢分片重试', () {
    test('2.1 shouldBlockKeyWhenLocked 锁屏态拦截方向/媒体/功能键', () {
      expect(
        PlayerLockAndSwitchHelper.shouldBlockKeyWhenLocked(
          isLocked: true,
          key: LogicalKeyboardKey.arrowRight,
        ),
        isTrue,
      );
      expect(
        PlayerLockAndSwitchHelper.shouldBlockKeyWhenLocked(
          isLocked: true,
          key: LogicalKeyboardKey.escape,
          isBackKey: true,
          isSlackerMiniActive: false,
        ),
        isTrue,
      );
      expect(
        PlayerLockAndSwitchHelper.shouldBlockKeyWhenLocked(
          isLocked: true,
          key: LogicalKeyboardKey.escape,
          isBackKey: true,
          isSlackerMiniActive: true,
        ),
        isFalse,
      );
      expect(
        PlayerLockAndSwitchHelper.shouldBlockKeyWhenLocked(
          isLocked: false,
          key: LogicalKeyboardKey.keyF,
        ),
        isFalse,
      );
    });

    test('3.1 FastRange 并发上限收敛为 6 且单个慢分片触发兜底直拉自愈不断流', () async {
      await HttpOverrides.runWithHttpOverrides(() async {
      expect(LocalMediaProxyFastRangeHelper.maxRuntimeWorkers, equals(6));
      expect(LocalMediaProxyFastRangeHelper.parseFastPlayThreads('#fastPlayMode##threads=12#'), equals(12));

      const totalSize = 1600 * 1024;
      final payload = List<int>.generate(totalSize, (i) => i & 0xFF);
      var chunk1Attempts = 0;

      final upstream = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => upstream.close(force: true));
      upstream.listen((req) async {
        final parsed = LocalMediaProxyFastRangeHelper.parseRangeRequestHeader(
          req.headers.value(HttpHeaders.rangeHeader),
        );
        final start = parsed.start;
        final end = (parsed.end ?? (totalSize - 1)).clamp(start, totalSize - 1);
        // 第 1 片（512KB~1024KB）前两次预读人为慢超时（触发 worker attempt 0/1 失败），第 3 次（兜底单片补拉）立即成功
        if (start == 512 * 1024 && chunk1Attempts < 2) {
          chunk1Attempts++;
          await Future<void>.delayed(const Duration(milliseconds: 220));
          return;
        }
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
          threads: 12,
          waitTickTimeout: const Duration(milliseconds: 40),
          chunkReadTimeout: const Duration(milliseconds: 90),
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
      await for (final chunk in outRes) {
        received.addAll(chunk);
      }

      expect(chunk1Attempts, equals(2));
      expect(received.length, equals(totalSize));
      expect(received.sublist(512 * 1024, 512 * 1024 + 32), equals(payload.sublist(512 * 1024, 512 * 1024 + 32)));
      }, _DirectHttpOverrides());
    });
  });

  group('P2 离线解析、状态匹配与后台探测节流', () {
    test('3.2 PlayerDownloadUrlResolver 过滤懒解析脚本并兼容清洗剧名徽章匹配', () {
      expect(PlayerDownloadUrlResolver.isDirectDownloadableUrl('https://cdn.example.com/ep1.mp4'), isTrue);
      expect(PlayerDownloadUrlResolver.isDirectDownloadableUrl('https://ex.com/ep@lazyRule=.js:1'), isFalse);
      expect(PlayerDownloadUrlResolver.isDirectDownloadableUrl('{"deep-dsl-v1": true}'), isFalse);
      expect(PlayerDownloadUrlResolver.isDirectDownloadableUrl('quark://file/abc'), isFalse);

      final statuses = PlayerDownloadUrlResolver.collectEpisodeStatuses(
        const [
          {'series_title': '狂飙', 'episode_title': '第1集', 'status': 'completed'},
          {'series_title': '狂飙 [4K合集]', 'episode_title': '第2集', 'status': 'downloading'},
          {'series_title': '其他剧集', 'episode_title': '第1集', 'status': 'completed'},
        ],
        normalizedSeriesTitle: '狂飙',
        fallbackRawTitle: '狂飙 [4K合集]',
      );

      expect(statuses, equals({'第1集': 'completed', '第2集': 'downloading'}));
    });

    test('3.2 discoverRemainingTracks 默认单并发串行且限制单集后台探测最多 4 条', () async {
      const active = M3u8Track(label: '1080P', url: 'https://cdn.example/active.m3u8', bandwidth: 4500000);
      final candidates = [
        active,
        for (var i = 1; i <= 6; i++) M3u8Track(label: '线$i', url: 'https://lazy.example/line$i', bandwidth: 0),
      ];

      var activeWorkers = 0;
      var peakWorkers = 0;
      var resolvedCount = 0;

      await PlayerTrackQualityEnricher.discoverRemainingTracks(
        candidateTracks: candidates,
        activeTrack: active,
        resolveTrack: (t) async {
          activeWorkers++;
          if (activeWorkers > peakWorkers) peakWorkers = activeWorkers;
          resolvedCount++;
          await Future<void>.delayed(const Duration(milliseconds: 10));
          activeWorkers--;
          return [M3u8Track(label: '720P', url: '${t.url}/720.mp4', bandwidth: 2000000, resolution: '1280x720')];
        },
        analyzeM3u8: (_, __) async => const [],
        probePlayableStream: (_, __) async => true,
        isSensitiveAuthUrl: (_) => false,
        isCancelled: () => false,
      );

      expect(peakWorkers, equals(1));
      expect(resolvedCount, equals(4));
    });
  });
}
