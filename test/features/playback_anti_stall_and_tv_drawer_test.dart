import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/player/player_stall_watchdog.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_episode_drawer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('弱网抗卡顿看门狗与秒播内联拆轨测试', () {
    test('PlayerStallWatchdog 精准捕捉死卡与频繁抽搐，放行正常推进与拖动，且智能降码率', () {
      final watchdog = PlayerStallWatchdog();
      final t0 = DateTime(2026, 11, 27, 23, 0, 0);
      watchdog.resetForNewEpisode(t0);

      // 起播初期 2 秒内正常缓冲不误报
      expect(
        watchdog.evaluate(
          isBuffering: true, isPlaying: true, isInitialized: true,
          hasRenderedFirstFrame: true, isResolving: false, isRecovering: false, isSeeking: false,
          position: const Duration(seconds: 1), now: t0.add(const Duration(seconds: 1)),
        ),
        StallRecoveryAction.none,
      );

      // 持续 7 秒位置未推进 -> 触发 hardStallFailover
      expect(
        watchdog.evaluate(
          isBuffering: true, isPlaying: true, isInitialized: true,
          hasRenderedFirstFrame: true, isResolving: false, isRecovering: false, isSeeking: false,
          position: const Duration(seconds: 1), now: t0.add(const Duration(seconds: 8)),
        ),
        StallRecoveryAction.hardStallFailover,
      );

      // 冷却后重置测试 25s 内连续抽搐 3 次 -> thrashFailover
      watchdog.markRecoveryTriggered(t0.add(const Duration(seconds: 8)));
      final t1 = t0.add(const Duration(seconds: 20));
      for (var i = 0; i < 3; i++) {
        final act = watchdog.evaluate(
          isBuffering: true, isPlaying: true, isInitialized: true,
          hasRenderedFirstFrame: true, isResolving: false, isRecovering: false, isSeeking: false,
          position: Duration(seconds: 15 + i * 3), now: t1.add(Duration(seconds: i * 4)),
        );
        expect(act, i == 2 ? StallRecoveryAction.thrashFailover : StallRecoveryAction.none);
        watchdog.evaluate(
          isBuffering: false, isPlaying: true, isInitialized: true,
          hasRenderedFirstFrame: true, isResolving: false, isRecovering: false, isSeeking: false,
          position: Duration(seconds: 16 + i * 3), now: t1.add(Duration(seconds: i * 4 + 1)),
        );
      }

      const t4k = M3u8Track(label: '4K', url: 'https://cdn.example/4k.m3u8', bandwidth: 12000000);
      const t1080 = M3u8Track(label: '1080P', url: 'https://cdn.example/1080.m3u8', bandwidth: 4500000);
      const t720 = M3u8Track(label: '720P', url: 'https://cdn.example/720.m3u8', bandwidth: 2000000);
      final lower = PlayerStallWatchdog.pickLowerBitrateTrack(
        tracks: const [t4k, t1080, t720],
        currentTrack: t4k,
      );
      expect(lower?.url, 'https://cdn.example/1080.m3u8');
    });

    test('PlayerStallWatchdog 首帧冷启动期间不落入 6.5s 中途死卡误杀，仅在达到 startupTimeout 后触发', () {
      final watchdog = PlayerStallWatchdog();
      final t0 = DateTime(2026, 11, 29, 23, 0, 0);
      watchdog.resetForNewEpisode(t0);

      // 起播后 isInitialized=true, isPlaying=true, isBuffering=true 但尚未渲染首帧
      for (final sec in [0, 4, 7, 10, 15]) {
        expect(
          watchdog.evaluate(
            isBuffering: true, isPlaying: true, isInitialized: true,
            hasRenderedFirstFrame: false, isResolving: false, isRecovering: false, isSeeking: false,
            position: Duration.zero, now: t0.add(Duration(seconds: sec)),
          ),
          StallRecoveryAction.none,
          reason: '首帧冷启动第 ${sec}s 不应被 6.5s 中途阈值误杀',
        );
      }

      // 超过默认 18s startupTimeout 后准确触发 hardStallFailover
      expect(
        watchdog.evaluate(
          isBuffering: true, isPlaying: true, isInitialized: true,
          hasRenderedFirstFrame: false, isResolving: false, isRecovering: false, isSeeking: false,
          position: Duration.zero, now: t0.add(const Duration(seconds: 19)),
        ),
        StallRecoveryAction.hardStallFailover,
      );
    });

    test('MultiLineRacingEngine 竞速探测命中 Master M3U8 时直接内联拆出高画质变体流，免去二次 reopen 卡顿', () async {
      final engine = MultiLineRacingEngine.instance;
      addTearDown(() {
        engine.debugResolveOverride = null;
        engine.debugHttpProbeOverride = null;
      });
      engine.debugResolveOverride = (url) async => url;
      engine.debugHttpProbeOverride = (url, headers, token) async {
        if (url.contains('720.m3u8')) {
          return (
            statusCode: 200,
            data: utf8.encode('#EXTM3U\n#EXTINF:5.0,\nseg0.ts\n'),
            contentType: 'application/vnd.apple.mpegurl',
          );
        }
        return (
          statusCode: 200,
          data: utf8.encode(
            '#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=14000000,RESOLUTION=3840x2160\n4k/index.m3u8\n#EXT-X-STREAM-INF:BANDWIDTH=2000000,RESOLUTION=1280x720\n720/index.m3u8\n',
          ),
          contentType: 'application/vnd.apple.mpegurl',
        );
      };

      final payload = jsonEncode({
        'names': ['Master主线', '普通备线'],
        'urls': ['https://cdn.example/vod/master.m3u8', 'https://cdn2.example/vod/720.m3u8'],
      });
      final winner = await engine.raceMultiLinePlayback(rawPlayUrl: payload);
      expect(winner.playUrl, 'https://cdn.example/vod/4k/index.m3u8');
    });
  });

  group('PlayerEpisodeDrawer TV 遥控器焦域与 D-Pad 导航闭环测试', () {
    testWidgets('打开选集抽屉自动聚焦当前在播集，方向键可切选其余集数/线路且按 Select 切集、Escape 退出抽屉', (tester) async {
      int? selectedEp;
      String? switchedLine;
      int closeCount = 0;

      final episodes = [
        for (var i = 0; i < 6; i++)
          {
            'title': '第0${i + 1}集',
            'url': 'https://cdn.example/$i.m3u8',
            'primaryUrl': 'https://cdn.example/$i.m3u8',
            'backupSources': jsonEncode([
              {'name': '备用4K专线', 'url': 'https://b.example/$i.m3u8'},
            ]),
          },
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                const Focus(
                  child: Center(child: Text('PlayerBackground')),
                ),
                PlayerEpisodeDrawer(
                  screenWidth: 1280,
                  episodes: episodes,
                  currentEpIndex: 4,
                  episodePageSize: 50,
                  episodeRangeIndex: 0,
                  isEpisodesReversed: false,
                  isBatchDownloadMode: false,
                  selectedDownloadIndices: const {},
                  downloadStatusMap: const {},
                  isEnqueueingBatch: false,
                  currentBackupIndex: 0,
                  onSelectEpisode: (idx) => selectedEp = idx,
                  onRangeIndexChanged: (_) {},
                  onToggleReversed: () {},
                  onEnterBatchDownloadMode: () {},
                  onExitBatchDownloadMode: () {},
                  onToggleSelectAll: () {},
                  onToggleDownloadItem: (_) {},
                  onStartBatchDownload: () {},
                  onSwitchBackupLine: (_, name, __) => switchedLine = name,
                  onClose: () => closeCount++,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 当前在播集 (index 4 = 第05集) 自动拿到主焦点
      final ep4Focus = Focus.of(tester.element(find.byKey(const ValueKey('drawer-ep-4'))), scopeOk: true);
      expect(ep4Focus.hasFocus, isTrue);

      // 2. 向右方向键移动到第06集并按确认键 Select 触发选集切播
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      final ep5Focus = Focus.of(tester.element(find.byKey(const ValueKey('drawer-ep-5'))), scopeOk: true);
      expect(ep5Focus.hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(selectedEp, 5);

      // 3. 按返回/Escape 键准确关闭抽屉
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(closeCount, 1);

      // 4. 切换线路胶囊也可被遥控器 Focus 并激活
      await tester.tap(find.byKey(const ValueKey('drawer-backup-line-1')));
      await tester.pump();
      expect(switchedLine, '备用4K专线');
    });
  });
}
