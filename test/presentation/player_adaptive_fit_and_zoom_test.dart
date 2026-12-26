import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_settings_sheets.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_top_bar.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_video_fit_helper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PlayerVideoFitHelper 画面比例与缩放数学', () {
    test('5 种画面比例顺序循环且语义清晰', () {
      expect(PlayerVideoFitHelper.options, hasLength(5));
      expect(PlayerVideoFitHelper.options.map((e) => e.fit).toList(), [
        BoxFit.contain,
        BoxFit.cover,
        BoxFit.fitWidth,
        BoxFit.fitHeight,
        BoxFit.fill,
      ]);
      expect(PlayerVideoFitHelper.labelOf(BoxFit.contain), '自适应');
      expect(PlayerVideoFitHelper.labelOf(BoxFit.cover), '铺满裁剪');
      expect(PlayerVideoFitHelper.labelOf(BoxFit.fitWidth), '宽度充满');
      expect(PlayerVideoFitHelper.labelOf(BoxFit.fitHeight), '高度充满');
      expect(PlayerVideoFitHelper.labelOf(BoxFit.fill), '强制拉伸');

      var cur = BoxFit.contain;
      final visited = <BoxFit>[];
      for (var i = 0; i < 5; i++) {
        cur = PlayerVideoFitHelper.nextMode(cur);
        visited.add(cur);
      }
      expect(visited, [
        BoxFit.cover,
        BoxFit.fitWidth,
        BoxFit.fitHeight,
        BoxFit.fill,
        BoxFit.contain,
      ]);
    });

    test('自适应 BoxFit.contain 保证宽或高至少一边充满视口且零裁切', () {
      const viewport = Size(1280, 720);
      for (final videoSize in const [
        Size(2560, 1080), // 21:9 超宽
        Size(1920, 1080), // 16:9 标准
        Size(1440, 1080), // 4:3 老片
        Size(720, 1280), // 9:16 竖屏
      ]) {
        final fitted = applyBoxFit(BoxFit.contain, videoSize, viewport);
        final wRatio = (fitted.destination.width - viewport.width).abs();
        final hRatio = (fitted.destination.height - viewport.height).abs();
        expect(wRatio < 0.01 || hRatio < 0.01, isTrue);
        expect(fitted.destination.width <= viewport.width + 0.01, isTrue);
        expect(fitted.destination.height <= viewport.height + 0.01, isTrue);
        expect(fitted.source, videoSize); // 零裁切
      }
    });

    test('缩放限幅、磁吸复位与平移边界钳制', () {
      expect(PlayerVideoFitHelper.clampInteractiveScale(0.3), 0.85);
      expect(PlayerVideoFitHelper.clampInteractiveScale(4.5), 3.2);
      expect(PlayerVideoFitHelper.clampInteractiveScale(double.nan), 1.0);

      expect(PlayerVideoFitHelper.settleScale(0.9), 1.0);
      expect(PlayerVideoFitHelper.settleScale(1.04), 1.0);
      expect(PlayerVideoFitHelper.settleScale(1.2), 1.2);
      expect(PlayerVideoFitHelper.settleScale(3.2), 3.0);

      const vp = Size(400, 200);
      expect(PlayerVideoFitHelper.clampPanOffset(const Offset(50, 50), 1.0, vp), Offset.zero);
      // scale=2.0 -> maxX=(2-1)*400/2=200, maxY=(2-1)*200/2=100
      expect(
        PlayerVideoFitHelper.clampPanOffset(const Offset(500, -300), 2.0, vp),
        const Offset(200, -100),
      );
      expect(PlayerVideoFitHelper.formatZoomOsd(1.0), '自适应 1.0x');
      expect(PlayerVideoFitHelper.formatZoomOsd(1.64), '缩放 1.6x');
    });

    test('锚点缩放与矩阵变换保持双指中心稳定', () {
      const vp = Size(400, 200);
      final pan = PlayerVideoFitHelper.computeFocalPan(
        startPan: Offset.zero,
        startFocal: const Offset(300, 100), // center=(200,100), fc0=(100,0)
        currentFocal: const Offset(300, 100),
        startScale: 1.0,
        nextScale: 2.0,
        viewport: vp,
      );
      // fc=100, pan = 100 - 100*2 = -100
      expect(pan, const Offset(-100, 0));

      final matrix = PlayerVideoFitHelper.buildTransformMatrix(2.0, pan);
      expect(matrix.storage[0], 2.0);
      expect(matrix.storage[5], 2.0);
      expect(matrix.storage[12], -100.0);
      expect(PlayerVideoFitHelper.buildTransformMatrix(1.0, Offset.zero), Matrix4.identity());
    });

    test('PlayerPinchZoomController 支持双指缩放、平移、吸附与一键重置', () {
      const vp = Size(400, 200);
      final ctrl = PlayerPinchZoomController();
      ctrl.beginPinch(const Offset(200, 100), 1.0);
      ctrl.updatePinch(currentFocal: const Offset(200, 100), rawScale: 2.0, viewport: vp);
      expect(ctrl.scale, 2.0);
      expect(ctrl.isZoomed, isTrue);

      ctrl.panBy(const Offset(999, -999), vp);
      expect(ctrl.pan, const Offset(200, -100));

      expect(ctrl.endPinch(vp), 2.0);
      expect(ctrl.reset(), isTrue);
      expect(ctrl.scale, 1.0);
      expect(ctrl.pan, Offset.zero);
      expect(ctrl.reset(), isFalse);
    });
  });

  group('播放器适配与缩放组件回归测试', () {
    setUp(() => DeviceProfile.overrideMode = FormFactorOverride.phone);
    tearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);

    testWidgets('PlayerZoomResetPill 展示倍率并响应点击重置', (tester) async {
      var resetCount = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: PlayerZoomResetPill(scale: 1.8, onReset: () => resetCount++),
            ),
          ),
        ),
      );
      expect(find.text('缩放 1.8x · 重置'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('player-zoom-reset-pill')));
      expect(resetCount, 1);
    });

    testWidgets('窄屏更多设置面板展示全部 5 种画面比例且无溢出', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      BoxFit? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => PlayerSettingsSheets.showPlayerMoreSettings(
                  context: context,
                  m3u8Tracks: const [],
                  currentTrack: null,
                  playbackRate: 1.0,
                  fitMode: BoxFit.contain,
                  systemPipSupported: false,
                  onOpenDownload: () {},
                  onSelectTrack: (_) {},
                  onSelectPlaybackRate: (_) {},
                  onSelectFitMode: (fit) => selected = fit,
                  onOpenDanmakuSettings: () {},
                  onEnterInAppPip: () {},
                  onEnterSystemPip: () {},
                ),
                child: const Text('打开设置'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开设置'));
      await tester.pumpAndSettle();

      for (final opt in PlayerVideoFitHelper.options) {
        expect(find.text(opt.label), findsOneWidget);
      }
      await tester.tap(find.text('宽度充满'));
      await tester.pumpAndSettle();
      expect(selected, BoxFit.fitWidth);

      await tester.tap(find.text('高度充满'));
      await tester.pumpAndSettle();
      expect(selected, BoxFit.fitHeight);
      expect(tester.takeException(), isNull);
    });

    testWidgets('PlayerTopBar 比例菜单展示全部 5 种模式', (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      BoxFit? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                PlayerTopBar(
                  title: '测试影片',
                  subtitle: '第 1 集',
                  resolvedPlayUrl: 'https://example.com/v.m3u8',
                  isSmallScreen: false,
                  danmakuEnabled: true,
                  systemPipSupported: false,
                  m3u8Tracks: const [],
                  currentTrack: null,
                  playbackRate: 1.0,
                  onBack: () {},
                  onToggleDanmaku: () {},
                  onOpenDanmakuSettings: () {},
                  onOpenMoreSettings: () {},
                  onSelectTrack: (_) {},
                  onSelectFitMode: (fit) => selected = fit,
                  onSelectPlaybackRate: (_) {},
                  onEnterInAppPip: () {},
                  onEnterSystemPip: () {},
                  onPausePlayer: () {},
                  onInteractionStart: () {},
                  onInteractionEnd: () {},
                ),
              ],
            ),
          ),
        ),
      );
      await tester.tap(find.byTooltip('画面比例'));
      await tester.pumpAndSettle();
      for (final opt in PlayerVideoFitHelper.options) {
        expect(find.text(opt.osdText), findsOneWidget);
      }
      await tester.tap(find.text('宽度充满'));
      await tester.pumpAndSettle();
      expect(selected, BoxFit.fitWidth);
    });

    testWidgets('双指捏合手势无断言冲突并正确缩放/锁屏忽略', (tester) async {
      final ctrl = PlayerPinchZoomController();
      var locked = false;
      const vp = Size(400, 300);

      await tester.pumpWidget(
        MaterialApp(
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Center(
                child: SizedBox(
                  width: vp.width,
                  height: vp.height,
                  child: Listener(
                    onPointerDown: (e) => ctrl.activePointers.add(e.pointer),
                    onPointerUp: (e) => ctrl.activePointers.remove(e.pointer),
                    onPointerCancel: (e) => ctrl.activePointers.remove(e.pointer),
                    child: GestureDetector(
                      key: const ValueKey('pinch-stage'),
                      behavior: HitTestBehavior.opaque,
                      onScaleStart: (d) {
                        if (locked) return;
                        if (ctrl.hasMultiTouch || d.pointerCount >= 2) {
                          ctrl.beginPinch(d.localFocalPoint, 1.0);
                        }
                      },
                      onScaleUpdate: (d) {
                        if (locked) return;
                        if (ctrl.hasMultiTouch || d.pointerCount >= 2) {
                          ctrl.updatePinch(
                            currentFocal: d.localFocalPoint,
                            rawScale: d.scale,
                            viewport: vp,
                          );
                          setState(() {});
                        }
                      },
                      onScaleEnd: (_) {
                        if (locked) return;
                        ctrl.endPinch(vp);
                        setState(() {});
                      },
                      child: ClipRect(
                        child: Transform(
                          alignment: Alignment.center,
                          transform: PlayerVideoFitHelper.buildTransformMatrix(ctrl.scale, ctrl.pan),
                          child: const ColoredBox(color: Colors.blue),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      final center = tester.getCenter(find.byKey(const ValueKey('pinch-stage')));
      final g1 = await tester.startGesture(center - const Offset(30, 0), pointer: 1);
      final g2 = await tester.startGesture(center + const Offset(30, 0), pointer: 2);
      await tester.pump();
      await g1.moveBy(const Offset(-40, 0));
      await g2.moveBy(const Offset(40, 0));
      await tester.pump();
      await g1.up();
      await g2.up();
      await tester.pumpAndSettle();

      expect(ctrl.scale, greaterThan(1.5));
      expect(tester.takeException(), isNull);

      final lockedScale = ctrl.scale;
      locked = true;
      final g3 = await tester.startGesture(center - const Offset(20, 0), pointer: 3);
      final g4 = await tester.startGesture(center + const Offset(20, 0), pointer: 4);
      await tester.pump();
      await g3.moveBy(const Offset(-50, 0));
      await g4.moveBy(const Offset(50, 0));
      await tester.pump();
      await g3.up();
      await g4.up();
      await tester.pumpAndSettle();

      expect(ctrl.scale, lockedScale);
    });
  });
}
