import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/audio_service.dart';
import 'package:deepcloud_mobile/core/player/player_launch_guard.dart';

void main() {
  setUp(() {
    PlayerLaunchGuard.resetForTest();
    AudioService.instance.isStageOpen = false;
  });

  tearDown(() {
    PlayerLaunchGuard.resetForTest();
    AudioService.instance.isStageOpen = false;
  });

  group('PlayerLaunchGuard 异步防连点门禁', () {
    test('异步解析尚未完成时拦截并发重复点击，完成后恢复；同一调用链递归调用不自锁', () async {
      final gate = Completer<void>();
      var topRuns = 0;
      var innerRuns = 0;

      final first = PlayerLaunchGuard.runGuardedAction(
        dedupeKey: 'ep_1',
        () async {
          topRuns++;
          await gate.future;
          // 模拟 ActionScriptHandler 内部递归触发同一套分发门禁
          await PlayerLaunchGuard.runGuardedAction(
            dedupeKey: 'inner_redirect',
            () async {
              innerRuns++;
            },
          );
          return 'ok_1';
        },
      );

      final second = await PlayerLaunchGuard.runGuardedAction(
        dedupeKey: 'ep_2',
        () async {
          topRuns++;
          return 'ok_2';
        },
      );
      expect(second, isNull);
      expect(topRuns, equals(1));

      gate.complete();
      expect(await first, equals('ok_1'));
      expect(innerRuns, equals(1));
      expect(PlayerLaunchGuard.activeActionCount, equals(0));

      // 同一个 dedupeKey 在 450ms 冷却期内依然拦截连点，不同 key 则立即放行
      final rapidSame = await PlayerLaunchGuard.runGuardedAction(
        dedupeKey: 'ep_1',
        () async => 'dup',
      );
      expect(rapidSame, isNull);

      final diffKey = await PlayerLaunchGuard.runGuardedAction(
        dedupeKey: 'ep_next',
        () async => 'ok_next',
      );
      expect(diffKey, equals('ok_next'));
    });
  });

  group('PlayerLaunchGuard 全屏视频与音频舞台单实例路由守卫', () {
    testWidgets('全屏视频播放器激活或动画期间仅允许压入一个实例，退出后可再次打开', (tester) async {
      var videoBuildCount = 0;
      final navKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          routes: {
            '/player': (_) {
              videoBuildCount++;
              return const Scaffold(body: Text('player'));
            },
          },
          home: const Scaffold(body: Text('home')),
        ),
      );

      final ctx = navKey.currentContext!;
      final firstFuture = PlayerLaunchGuard.pushNamedVideoPlayer(
        ctx,
        arguments: {'videoUrl': 'https://example.com/1.m3u8', 'title': '第1集'},
      );
      final secondFuture = PlayerLaunchGuard.pushNamedVideoPlayer(
        ctx,
        arguments: {'videoUrl': 'https://example.com/1.m3u8', 'title': '第1集'},
      );

      await tester.pumpAndSettle();
      expect(await secondFuture, isNull);
      expect(videoBuildCount, equals(1));
      expect(PlayerLaunchGuard.activeVideoRouteCount, equals(1));

      navKey.currentState!.pop();
      await tester.pumpAndSettle();
      await firstFuture;
      expect(PlayerLaunchGuard.activeVideoRouteCount, equals(0));

      await tester.pump(const Duration(milliseconds: 550));
      final thirdFuture = PlayerLaunchGuard.pushNamedVideoPlayer(
        ctx,
        arguments: {'videoUrl': 'https://example.com/2.m3u8', 'title': '第2集'},
      );
      await tester.pumpAndSettle();
      expect(videoBuildCount, equals(2));
      navKey.currentState!.pop();
      await tester.pumpAndSettle();
      await thirdFuture;
    });

    testWidgets('音频舞台全局仅允许压入一个实例，并在同曲短时窗口内去重', (tester) async {
      var stageBuildCount = 0;
      final navKey = GlobalKey<NavigatorState>();

      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          home: const Scaffold(body: Text('home')),
        ),
      );

      final nav = navKey.currentState!;
      expect(PlayerLaunchGuard.shouldSkipDuplicateAudioTrack('https://a.mp3', '第1回'), isFalse);

      final f1 = PlayerLaunchGuard.pushAudioStageIfClosed(
        nav,
        () => MaterialPageRoute(
          builder: (_) {
            stageBuildCount++;
            return const Scaffold(body: Text('audio_stage'));
          },
        ),
      );
      final f2 = PlayerLaunchGuard.pushAudioStageIfClosed(
        nav,
        () => MaterialPageRoute(
          builder: (_) {
            stageBuildCount++;
            return const Scaffold(body: Text('audio_stage_dup'));
          },
        ),
      );

      await tester.pumpAndSettle();
      expect(await f2, isNull);
      expect(stageBuildCount, equals(1));
      expect(PlayerLaunchGuard.activeAudioStageCount, equals(1));
      expect(AudioService.instance.isStageOpen, isTrue);

      // 舞台已打开期间，同曲 1.2s 内去重，切播不同曲目放行
      expect(PlayerLaunchGuard.shouldSkipDuplicateAudioTrack('https://a.mp3', '第1回'), isTrue);
      expect(PlayerLaunchGuard.shouldSkipDuplicateAudioTrack('https://b.mp3', '第2回'), isFalse);

      nav.pop();
      await tester.pumpAndSettle();
      await f1;
      expect(PlayerLaunchGuard.activeAudioStageCount, equals(0));
      expect(AudioService.instance.isStageOpen, isFalse);
    });
  });
}
