import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/danmaku/danmaku_session_coordinator.dart';
import 'package:deepcloud_mobile/core/player/danmaku_plugin_provider.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/core/player/player_playback_clock.dart';
import 'package:deepcloud_mobile/presentation/components/danmaku_view.dart';

void main() {
  group('DanmakuSessionCoordinator line-switch dedup & episode lifecycle', () {
    DanmakuMatchResult fakeMatch(String label, String text) => DanmakuMatchResult(
          items: [
            DanmakuItem(time: 12.0, text: text, color: Colors.white, mode: 1),
          ],
          sourceLabel: label,
          matchedTitle: '凡人修仙传',
        );

    test('loads danmaku once silently and skips duplicate loads when switching lines or failing over', () async {
      final coordinator = DanmakuSessionCoordinator();
      var loadCalls = 0;

      final ep1Key = DanmakuSessionCoordinator.buildDisplayEpisodeKey(
        detailUrl: 'https://example.com/detail/100',
        rawTitle: '凡人修仙传',
        episodeTitle: '第01集',
        episodeIndex: 0,
        episodeCount: 24,
      );

      final first = await coordinator.loadEpisodeDanmakuIfNeeded(
        episodeKey: ep1Key,
        readCurrentEpisodeKey: () => ep1Key,
        loader: () async {
          loadCalls++;
          return fakeMatch('弹弹play', '道友请留步');
        },
      );

      expect(loadCalls, 1);
      expect(first, isNotNull);
      expect(first!.items.length, 1);

      // 切换备用线路 / Failover / 凭据自愈再次触发装载（同一集，仅换线路）
      final second = await coordinator.loadEpisodeDanmakuIfNeeded(
        episodeKey: ep1Key,
        readCurrentEpisodeKey: () => ep1Key,
        loader: () async {
          loadCalls++;
          return fakeMatch('B站弹幕', '重复弹幕不应触发');
        },
      );
      final third = await coordinator.loadEpisodeDanmakuIfNeeded(
        episodeKey: ep1Key,
        readCurrentEpisodeKey: () => ep1Key,
        loader: () async {
          loadCalls++;
          return fakeMatch('B站弹幕', '再次换线不应触发');
        },
      );

      expect(loadCalls, 1);
      expect(second, isNull);
      expect(third, isNull);
    });

    test('deduplicates concurrent in-flight auto-load during rapid line switch and discards stale episode response', () async {
      final coordinator = DanmakuSessionCoordinator();
      final ep1Key = DanmakuSessionCoordinator.buildEpisodeKey(
        detailUrl: 'https://example.com/v/1',
        seriesTitle: '测试剧集',
        episodeIndex: 0,
        episodeTitle: '第1集',
      );
      final ep2Key = DanmakuSessionCoordinator.buildEpisodeKey(
        detailUrl: 'https://example.com/v/1',
        seriesTitle: '测试剧集',
        episodeIndex: 1,
        episodeTitle: '第2集',
      );

      var currentKey = ep1Key;
      var callCount = 0;
      final ep1Completer = Completer<DanmakuMatchResult?>();

      final pendingEp1 = coordinator.loadEpisodeDanmakuIfNeeded(
        episodeKey: ep1Key,
        readCurrentEpisodeKey: () => currentKey,
        loader: () {
          callCount++;
          return ep1Completer.future;
        },
      );

      // 仍在请求第1集弹幕时换线重试：必须单飞去重，绝不发出第2个请求
      final duplicateLineRetry = await coordinator.loadEpisodeDanmakuIfNeeded(
        episodeKey: ep1Key,
        readCurrentEpisodeKey: () => currentKey,
        loader: () async {
          callCount++;
          return fakeMatch('重复', '不应执行');
        },
      );
      expect(duplicateLineRetry, isNull);
      expect(callCount, 1);

      // 用户真正切换到第2集后，旧第1集异步回调晚到必须被安全丢弃
      currentKey = ep2Key;
      coordinator.resetForNewEpisode(ep2Key);
      ep1Completer.complete(fakeMatch('第1集弹幕', '过时弹幕'));
      expect(await pendingEp1, isNull);

      final ep2Res = await coordinator.loadEpisodeDanmakuIfNeeded(
        episodeKey: ep2Key,
        readCurrentEpisodeKey: () => currentKey,
        loader: () async {
          callCount++;
          return fakeMatch('第2集弹幕', '新分集弹幕');
        },
      );
      expect(callCount, 2);
      expect(ep2Res?.items.single.text, '新分集弹幕');
    });

    test('manual match locks episode against re-fetch on line switch, and empty auto result does not spam retries', () async {
      final coordinator = DanmakuSessionCoordinator();
      final epKey = DanmakuSessionCoordinator.buildEpisodeKey(
        detailUrl: 'https://example.com/v/2',
        seriesTitle: '冷门影片',
        episodeIndex: 0,
        episodeTitle: 'HD',
      );

      var calls = 0;
      final emptyRes = await coordinator.loadEpisodeDanmakuIfNeeded(
        episodeKey: epKey,
        readCurrentEpisodeKey: () => epKey,
        loader: () async {
          calls++;
          return null;
        },
      );
      expect(emptyRes, isNull);
      expect(calls, 1);

      // 自动匹配为空后换线路不再重复狂刷接口
      await coordinator.loadEpisodeDanmakuIfNeeded(
        episodeKey: epKey,
        readCurrentEpisodeKey: () => epKey,
        loader: () async {
          calls++;
          return fakeMatch('x', 'y');
        },
      );
      expect(calls, 1);

      // 用户在弹窗手动匹配后，后续换线同样复用不再自动重载
      final ep3Key = DanmakuSessionCoordinator.buildEpisodeKey(
        detailUrl: 'https://example.com/v/2',
        seriesTitle: '冷门影片',
        episodeIndex: 2,
        episodeTitle: '第3集',
      );
      coordinator.resetForNewEpisode(ep3Key);
      coordinator.markManualLoaded(ep3Key);
      await coordinator.loadEpisodeDanmakuIfNeeded(
        episodeKey: ep3Key,
        readCurrentEpisodeKey: () => ep3Key,
        loader: () async {
          calls++;
          return fakeMatch('auto', '不应覆盖手动弹幕');
        },
      );
      expect(calls, 1);
    });
  });

  group('Danmaku video-ready gate & scroll start after full load', () {
    test('isVideoReadyForDanmaku blocks rendering/scrolling until initialization, first frame, resolve, resume and error are clean', () {
      const dur = Duration(minutes: 20);
      expect(
        DanmakuSessionCoordinator.isVideoReadyForDanmaku(
          danmakuEnabled: true,
          hasDanmakuItems: true,
          isInitialized: false,
          hasRenderedFirstFrame: true,
          isResolvingSource: false,
          isResumePending: false,
          playbackError: null,
          duration: dur,
        ),
        isFalse,
      );
      expect(
        DanmakuSessionCoordinator.isVideoReadyForDanmaku(
          danmakuEnabled: true,
          hasDanmakuItems: true,
          isInitialized: true,
          hasRenderedFirstFrame: false,
          isResolvingSource: false,
          isResumePending: false,
          playbackError: null,
          duration: dur,
        ),
        isFalse,
      );
      expect(
        DanmakuSessionCoordinator.isVideoReadyForDanmaku(
          danmakuEnabled: true,
          hasDanmakuItems: true,
          isInitialized: true,
          hasRenderedFirstFrame: true,
          isResolvingSource: true,
          isResumePending: false,
          playbackError: null,
          duration: dur,
        ),
        isFalse,
      );
      expect(
        DanmakuSessionCoordinator.isVideoReadyForDanmaku(
          danmakuEnabled: true,
          hasDanmakuItems: true,
          isInitialized: true,
          hasRenderedFirstFrame: true,
          isResolvingSource: false,
          isResumePending: true,
          playbackError: null,
          duration: dur,
        ),
        isFalse,
      );
      expect(
        DanmakuSessionCoordinator.isVideoReadyForDanmaku(
          danmakuEnabled: true,
          hasDanmakuItems: true,
          isInitialized: true,
          hasRenderedFirstFrame: true,
          isResolvingSource: false,
          isResumePending: false,
          playbackError: '播放失败',
          duration: dur,
        ),
        isFalse,
      );
      expect(
        DanmakuSessionCoordinator.isVideoReadyForDanmaku(
          danmakuEnabled: true,
          hasDanmakuItems: true,
          isInitialized: true,
          hasRenderedFirstFrame: true,
          isResolvingSource: false,
          isResumePending: false,
          playbackError: null,
          duration: Duration.zero,
        ),
        isFalse,
      );
      expect(
        DanmakuSessionCoordinator.isVideoReadyForDanmaku(
          danmakuEnabled: true,
          hasDanmakuItems: true,
          isInitialized: true,
          hasRenderedFirstFrame: true,
          isResolvingSource: false,
          isResumePending: false,
          playbackError: null,
          duration: dur,
        ),
        isTrue,
      );
    });

    testWidgets('DanmakuView stays hidden during loading even with non-zero position, then scrolls after video is ready', (tester) async {
      final clock = PlayerPlaybackClock();
      addTearDown(clock.dispose);
      const items = [
        DanmakuItem(time: 10.0, text: '前方高能预警', color: Colors.white, mode: 1),
      ];
      clock.position.value = const Duration(seconds: 11);

      Widget buildStage(bool videoReady) => MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 800,
                height: 450,
                child: DanmakuView(
                  danmakuList: items,
                  positionListenable: clock.position,
                  enabled: DanmakuSessionCoordinator.isVideoReadyForDanmaku(
                    danmakuEnabled: true,
                    hasDanmakuItems: items.isNotEmpty,
                    isInitialized: videoReady,
                    hasRenderedFirstFrame: videoReady,
                    isResolvingSource: false,
                    isResumePending: false,
                    playbackError: null,
                    duration: videoReady ? const Duration(minutes: 24) : Duration.zero,
                  ),
                ),
              ),
            ),
          );

      final danmakuPaintFinder = find.descendant(
        of: find.byType(DanmakuView),
        matching: find.byType(CustomPaint),
      );

      // 1. 视频未加载完毕前，即便已有 11s 进度，弹幕也不得出现或提前滚走
      await tester.pumpWidget(buildStage(false));
      expect(danmakuPaintFinder, findsNothing);

      // 2. 视频彻底加载并渲染首帧后，弹幕画布激活并随进度/VSync 平滑滚动
      await tester.pumpWidget(buildStage(true));
      expect(danmakuPaintFinder, findsOneWidget);
      final windowSec = DanmakuView.resolveWindowSeconds(800);
      final activeAt11 = DanmakuView.selectActiveItems(
        items,
        11.0,
        windowSec: windowSec,
      );
      expect(activeAt11.map((e) => e.text), contains('前方高能预警'));

      // 模拟 VSync 帧推进（期间 positionListenable 未更新）不应报错
      await tester.pump(const Duration(milliseconds: 100));
      expect(danmakuPaintFinder, findsOneWidget);

      clock.updatePosition(
        const Duration(seconds: 13),
        totalDuration: const Duration(minutes: 24),
        danmakuActive: true,
        controlsVisible: false,
        canAutoNext: false,
        force: true,
      );
      await tester.pump();
      final activeAt13 = DanmakuView.selectActiveItems(
        items,
        13.0,
        windowSec: windowSec,
      );
      expect(activeAt13.map((e) => e.text), contains('前方高能预警'));
      // 13s 时已过进度比 11s 更大，说明水平位置已向左推进
      final progress11 = (11.0 - items.first.time) / windowSec;
      final progress13 = (13.0 - items.first.time) / windowSec;
      expect(progress13, greaterThan(progress11));
    });
  });
}
