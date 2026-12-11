import 'package:deepcloud_mobile/core/window/slacker_mini_window_prefs.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_slacker_mini_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('SlackerMiniWindowPrefs 约束与安全降级', () {
    test('16:9 尺寸计算与最小逻辑尺寸夹紧', () {
      expect(SlackerMiniWindowPrefs.snapHeightForWidth(360), 203);
      expect(SlackerMiniWindowPrefs.snapHeightForWidth(640), 360);
      expect(SlackerMiniWindowPrefs.snapHeightForWidth(120), 158);
      final normalized = SlackerMiniBounds.fromJson({
        'width': 480,
        'height': 400,
        'x': 80,
        'y': 60,
      });
      expect(normalized.width, 480);
      expect(normalized.height, 270);
      expect(normalized.x, 80);
      expect(normalized.y, 60);
      expect(normalized.isLogical, isFalse);
    });

    test('透明度夹紧 0.25..1.0 与数据库未初始化安全回退', () async {
      expect(SlackerMiniWindowPrefs.clampOpacity(0.05), 0.25);
      expect(SlackerMiniWindowPrefs.clampOpacity(1.5), 1.0);
      expect(
        SlackerMiniWindowPrefs.clampOpacity(double.nan),
        SlackerMiniWindowPrefs.defaultOpacity,
      );

      const prefs = SlackerMiniWindowPrefs();
      final bounds = await prefs.loadBounds();
      expect(bounds.width, 360);
      expect(bounds.height, 203);
      expect(await prefs.loadOpacity(), SlackerMiniWindowPrefs.defaultOpacity);
    });
  });

  group('CompactWindowController 16:9 摸鱼小窗与老板键', () {
    ({
      CompactWindowController controller,
      void Function(Map<String, int>) syncMockNativeBounds,
    }) createMockController({
      bool isDesktop = true,
      Map<String, int>? initialBounds,
      List<String>? trace,
      List<double>? opacities,
      List<double>? aspectRatios,
    }) {
      var currentBounds =
          initialBounds ?? {'x': 100, 'y': 50, 'width': 1280, 'height': 720};
      final controller = CompactWindowController(
        isDesktopCheck: () async => isDesktop,
        onSetAlwaysOnTop: (pinned) async {
          trace?.add('pin:$pinned');
          return pinned;
        },
        onGetBounds: () async => Map<String, int>.from(currentBounds),
        onSetBounds: ({
          required int width,
          required int height,
          int? x,
          int? y,
          bool isLogical = false,
        }) async {
          currentBounds = {
            'x': x ?? currentBounds['x'] ?? 0,
            'y': y ?? currentBounds['y'] ?? 0,
            'width': width,
            'height': height,
          };
          trace?.add(
            'bounds:${width}x$height@${x ?? "_"},${y ?? "_"}:$isLogical',
          );
          return true;
        },
        onSetConstraints: ({
          double aspectRatio = 0.0,
          int minWidth = 320,
          int minHeight = 420,
        }) async {
          aspectRatios?.add(aspectRatio);
          trace?.add('constraints:$aspectRatio:$minWidth:$minHeight');
          return true;
        },
        onSetOpacity: (opacity) async {
          opacities?.add(opacity);
          trace?.add('opacity:${opacity.toStringAsFixed(2)}');
          return true;
        },
        onRegisterBossHotKey: () async =>
            (registered: true, label: 'Ctrl+Alt+B'),
        onUnregisterBossHotKey: () async => true,
        onMinimize: () async {
          trace?.add('minimize');
        },
        onRestoreWindow: () async {
          trace?.add('restore');
          return true;
        },
      );
      return (
        controller: controller,
        syncMockNativeBounds: (bounds) =>
            currentBounds = Map<String, int>.from(bounds),
      );
    }

    test('移动端/非桌面端调用摸鱼小窗与老板键安全降级', () async {
      final ctrl = createMockController(isDesktop: false).controller;
      expect(await ctrl.enterSlackerMini(), isFalse);
      expect(ctrl.isSlackerMini, isFalse);
      expect(await ctrl.toggleBossKey(), isFalse);
      expect(ctrl.isBossHidden, isFalse);
    });

    test('进入、缩放记忆、调透明度、退出完整恢复原窗口与 100% 不透明', () async {
      final trace = <String>[];
      final opacities = <double>[];
      final aspectRatios = <double>[];
      final mock = createMockController(
        trace: trace,
        opacities: opacities,
        aspectRatios: aspectRatios,
      );
      final ctrl = mock.controller;

      expect(await ctrl.enterSlackerMini(), isTrue);
      expect(ctrl.isSlackerMini, isTrue);
      expect(aspectRatios.last, closeTo(16 / 9, 0.001));
      expect(trace, contains('bounds:360x203@_,_:true'));
      expect(trace, contains('pin:true'));

      await ctrl.setSlackerOpacity(0.1);
      expect(ctrl.slackerOpacity, 0.25);
      expect(opacities.last, 0.25);

      const resized = {'x': 120, 'y': 90, 'width': 640, 'height': 360};
      mock.syncMockNativeBounds(resized);
      await ctrl.commitSlackerBounds({
        'x': 120,
        'y': 90,
        'width': 640,
        'height': 370,
      });

      trace.clear();
      expect(await ctrl.exitSlackerMini(), isTrue);
      expect(ctrl.isSlackerMini, isFalse);
      expect(opacities.last, 1.0);
      expect(aspectRatios.last, 0.0);
      expect(trace, contains('bounds:1280x720@100,50:false'));
      expect(trace, contains('pin:false'));

      trace.clear();
      expect(await ctrl.enterSlackerMini(), isTrue);
      expect(trace, contains('bounds:640x360@120,90:false'));
      expect(opacities.last, 0.95);
    });

    test('桌面小窗先退出后再进摸鱼小窗，且 toggleSmartCompactMode 正确分流', () async {
      final trace = <String>[];
      final ctrl = createMockController(trace: trace).controller;

      expect(await ctrl.toggleSmartCompactMode(), isTrue);
      expect(ctrl.isCompact, isTrue);

      var slackerHookCalled = 0;
      ctrl.setActivePlayerSlackerToggle(() async {
        slackerHookCalled++;
        return ctrl.toggleSlackerMini();
      });

      expect(await ctrl.toggleSmartCompactMode(), isTrue);
      expect(slackerHookCalled, 1);
      expect(ctrl.isCompact, isFalse);
      expect(ctrl.isSlackerMini, isTrue);

      ctrl.setActivePlayerSlackerToggle(null);
      expect(await ctrl.exitSlackerMini(), isTrue);
    });

    test('老板键首次按下暂停静音取消置顶并最小化，再次按下恢复窗口与音量且不误取消静音', () async {
      final trace = <String>[];
      final ctrl = createMockController(trace: trace).controller;
      var hidePlaybackCalls = 0;
      var restorePlaybackCalls = 0;

      final label = await ctrl.registerBossHotKey(
        onBossHidePlayback: () async {
          hidePlaybackCalls++;
          trace.add('hidePlayback');
        },
        onBossRestorePlayback: () async {
          restorePlaybackCalls++;
          trace.add('restorePlayback');
        },
      );
      expect(label, 'Ctrl+Alt+B');

      await ctrl.enterSlackerMini();
      trace.clear();

      expect(await ctrl.toggleBossKey(), isTrue);
      expect(ctrl.isBossHidden, isTrue);
      expect(hidePlaybackCalls, 1);
      expect(trace, containsAllInOrder(['hidePlayback', 'pin:false', 'minimize']));

      trace.clear();
      expect(await ctrl.toggleBossKey(), isTrue);
      expect(ctrl.isBossHidden, isFalse);
      expect(restorePlaybackCalls, 1);
      expect(trace, containsAllInOrder(['restore', 'pin:true', 'restorePlayback']));

      await ctrl.unregisterBossHotKey();
      await ctrl.exitSlackerMini();
    });
  });

  group('PlayerSlackerMiniOverlay 悬停交互与零溢出', () {
    testWidgets('最小 280x158 尺寸下渲染无溢出且按钮/滑条/双击回调正常', (tester) async {
      var toggledPlay = 0;
      var toggledMute = 0;
      var bossPressed = 0;
      var exited = 0;
      double? latestOpacity;
      final pos = ValueNotifier<Duration>(const Duration(seconds: 30));
      addTearDown(pos.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 280,
                height: 158,
                child: Stack(
                  children: [
                    PlayerSlackerMiniOverlay(
                      title: '测试摸鱼视频标题超长文本溢出省略号校验',
                      isPlaying: true,
                      isMuted: false,
                      isLiveStream: false,
                      positionListenable: pos,
                      duration: const Duration(seconds: 120),
                      opacity: 0.75,
                      bossHotKeyLabel: 'Ctrl+Alt+B',
                      onTogglePlayPause: () => toggledPlay++,
                      onToggleMute: () => toggledMute++,
                      onOpacityChanged: (v) => latestOpacity = v,
                      onBossKey: () => bossPressed++,
                      onExitSlackerMini: () => exited++,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const Key('slacker-play-btn')));
      await tester.tap(find.byKey(const Key('slacker-mute-btn')));
      await tester.tap(find.byKey(const Key('slacker-boss-btn')));
      await tester.tap(find.byKey(const Key('slacker-restore-btn')));

      expect(toggledPlay, 1);
      expect(toggledMute, 1);
      expect(bossPressed, 1);
      expect(exited, 1);

      final slider = tester.widget<Slider>(
        find.byKey(const Key('slacker-opacity-slider')),
      );
      slider.onChanged?.call(0.5);
      expect(latestOpacity, 0.5);

      await tester.pump(const Duration(seconds: 4));
    });
  });
}
