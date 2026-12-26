import 'package:deepcloud_mobile/core/config/danmaku_preferences.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/presentation/components/danmaku_renderer_helper.dart';
import 'package:deepcloud_mobile/presentation/components/danmaku_view.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_pointer_danmaku_settings.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_tv_danmaku_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    DanmakuPreferences.debugReaderOverride = null;
    DanmakuPreferences.debugWriterOverride = null;
    DanmakuPreferences.instance.resetForTesting();
  });

  tearDown(() {
    DanmakuPreferences.debugReaderOverride = null;
    DanmakuPreferences.debugWriterOverride = null;
    DanmakuPreferences.instance.resetForTesting();
  });

  group('DanmakuPreferences 持久化与范围约束', () {
    test('读写 danmakuSpeed 与 danmakuColorMode 并钳制越界值', () async {
      final store = <String, String>{};
      DanmakuPreferences.debugReaderOverride = (k) async => store[k];
      DanmakuPreferences.debugWriterOverride = (k, v) async => store[k] = v;

      await DanmakuPreferences.instance.load(force: true);
      expect(DanmakuPreferences.instance.danmakuSpeed, 1.0);
      expect(DanmakuPreferences.instance.colorMode, DanmakuColorMode.soft);

      await DanmakuPreferences.instance.setDanmakuSpeed(0.7);
      expect(DanmakuPreferences.instance.danmakuSpeed, 0.7);
      expect(store[DanmakuPreferences.keyDanmakuSpeed], '0.70');

      await DanmakuPreferences.instance.setDanmakuSpeed(9.9);
      expect(DanmakuPreferences.instance.danmakuSpeed, DanmakuPreferences.maxSpeed);

      await DanmakuPreferences.instance.setColorMode(DanmakuColorMode.white);
      expect(DanmakuPreferences.instance.colorMode, DanmakuColorMode.white);
      expect(store[DanmakuPreferences.keyDanmakuColorMode], 'white');

      DanmakuPreferences.instance.resetForTesting();
      await DanmakuPreferences.instance.load(force: true);
      expect(DanmakuPreferences.instance.danmakuSpeed, 1.5);
      expect(DanmakuPreferences.instance.colorMode, DanmakuColorMode.white);
    });
  });

  group('宽屏速度缩放、防重叠调度与护眼柔彩', () {
    test('resolveWindowSeconds 放宽大屏基础周期并响应速度倍率', () {
      final fhdBase = DanmakuView.resolveWindowSeconds(1920, speedMultiplier: 1.0);
      final uhdBase = DanmakuView.resolveWindowSeconds(2560, speedMultiplier: 1.0);
      expect(fhdBase, closeTo(12.8, 0.01));
      expect(uhdBase, 14.0);

      final slow = DanmakuView.resolveWindowSeconds(1920, speedMultiplier: 0.5);
      final fast = DanmakuView.resolveWindowSeconds(1920, speedMultiplier: 1.5);
      expect(slow, closeTo(fhdBase * 2.0, 0.01));
      expect(fast, closeTo(fhdBase / 1.5, 0.01));

      // 窄屏手机采用合理速度周期，不再强制卡在过慢的 7.5s 下限
      final phoneSec = DanmakuView.resolveWindowSeconds(390, speedMultiplier: 1.0);
      expect(phoneSec, greaterThanOrEqualTo(4.5));
      expect(phoneSec, lessThanOrEqualTo(6.5));
    });

    test('selectActiveIndices 支持入场水位线过滤旧滚动弹幕并保留安全区计算', () {
      const items = <DanmakuItem>[
        DanmakuItem(time: 5.0, mode: 1, color: Colors.white, text: '旧滚动弹幕'),
        DanmakuItem(time: 8.5, mode: 5, color: Colors.yellow, text: '顶部静止'),
        DanmakuItem(time: 10.2, mode: 1, color: Colors.white, text: '新滚动弹幕'),
      ];
      final filtered = DanmakuView.selectActiveIndices(
        items,
        10.5,
        windowSec: 6.0,
        minEntryTimeSec: 10.0,
      );
      expect(filtered, equals([1, 2]));

      final insetLayout = DanmakuView.computeTrackLayout(
        canvasHeight: 360,
        fontSize: 15,
        displayArea: 1.0,
        topSafeInset: 56,
        bottomSafeInset: 80,
      );
      expect(insetLayout.topPad, 56);
      expect(insetLayout.maxBottom, 280);
      expect(insetLayout.trackCount, 8);
    });

    test('normalizeMode 归一化未知模式，静止弹幕在窄屏下限制最大占用轨道', () {
      expect(DanmakuItem.normalizeMode(1), 1);
      expect(DanmakuItem.normalizeMode(4), 4);
      expect(DanmakuItem.normalizeMode(5), 5);
      expect(DanmakuItem.normalizeMode(7), 1);
      expect(DanmakuItem.normalizeMode(0), 1);

      final denseTopStatic = List<DanmakuItem>.generate(
        5,
        (i) => DanmakuItem(time: 1.0 + i * 0.1, mode: 5, color: Colors.white, text: '静止$i'),
      );
      final assigned = DanmakuTrackScheduler.computeAssignments(
        sortedItems: denseTopStatic,
        screenWidth: 390,
        windowSec: 4.8,
        trackCount: 6,
        widthOf: (_) => 80,
      );
      // 窄屏（trackCount <= 8）顶部静止最多占用 2 条轨道
      expect(assigned.where((t) => t != null).length, 2);
    });

    test('追尾判定以前一条弹幕尾部离开左边界 (x=0) 为准，禁止较长弹幕提前重叠', () {
      const items = <DanmakuItem>[
        DanmakuItem(time: 0.0, mode: 1, color: Colors.white, text: '短'),
        DanmakuItem(time: 2.0, mode: 1, color: Colors.white, text: '一条非常长的滚动弹幕内容测试'),
      ];
      // screenWidth=400, windowSec=7.5, prevW=50 (speed=60px/s, 完全入场约 1.3s), currW=300 (speed=93.3px/s)
      // 在 t=7.5s prev 离开左边界时，currElapsed=5.5s, currX=400-5.5*93.33=-113.3 < 28，必须分到另一轨
      final assigned = DanmakuTrackScheduler.computeAssignments(
        sortedItems: items,
        screenWidth: 400,
        windowSec: 7.5,
        trackCount: 2,
        widthOf: (it) => it.text.length == 1 ? 50 : 300,
      );
      expect(assigned, equals([0, 1]));

      // 临界边界：prevW=100 (speed=66.7), currW=200 (speed=80), dt=2.4s -> currElapsed=5.1s, currX=400-5.1*80=-8
      // 旧公式 (-100+28=-72) 会错误判定放行并重叠；新公式 (minHorizontalGap=28) 必须拒绝同轨
      final boundaryAssigned = DanmakuTrackScheduler.computeAssignments(
        sortedItems: items,
        screenWidth: 400,
        windowSec: 7.5,
        trackCount: 2,
        widthOf: (it) => it.text.length == 1 ? 100 : 200,
      );
      expect(boundaryAssigned, equals([0, 1]));
    });

    test('DanmakuTrackScheduler 避免同轨碰撞并正确隔离静止弹幕与超载弹幕', () {
      final items = <DanmakuItem>[
        const DanmakuItem(time: 10.0, mode: 1, color: Colors.white, text: '第一条弹幕'),
        const DanmakuItem(time: 10.2, mode: 1, color: Colors.white, text: '第二条弹幕'),
        const DanmakuItem(time: 10.4, mode: 1, color: Colors.white, text: '第三条弹幕'),
        const DanmakuItem(time: 10.5, mode: 1, color: Colors.white, text: '超载第四条'),
        const DanmakuItem(time: 11.0, mode: 5, color: Colors.yellow, text: '顶部静止'),
        const DanmakuItem(time: 11.1, mode: 4, color: Colors.cyan, text: '底部静止'),
      ];

      final tracks = DanmakuTrackScheduler.computeAssignments(
        sortedItems: items,
        screenWidth: 1200,
        windowSec: 8.0,
        trackCount: 3,
        widthOf: (_) => 160,
      );

      // 前三条几乎同时进入，必须分到 0, 1, 2 三条不同轨道，绝不字叠字
      expect(tracks.sublist(0, 3), equals([0, 1, 2]));
      // 3 条轨道全占满时，第 4 条同时入场滚动弹幕被跳过(null)而非强行叠在轨道0
      expect(tracks[3], isNull);
      // 顶部静止占轨道 0，底部静止占最底轨道 2
      expect(tracks[4], 0);
      expect(tracks[5], 2);
    });

    test('resolveEffectiveColor 在护眼柔彩模式下抑制超高饱和荧光色', () {
      const neonRed = Color(0xFFFF0000);
      final softRed =
          DanmakuPainterCache.resolveEffectiveColor(neonRed, DanmakuColorMode.soft);
      final softHsv = HSVColor.fromColor(softRed);
      expect(softHsv.saturation, lessThanOrEqualTo(0.58));
      expect(softHsv.value, lessThanOrEqualTo(0.95));

      expect(
        DanmakuPainterCache.resolveEffectiveColor(neonRed, DanmakuColorMode.original),
        neonRed,
      );
      expect(
        DanmakuPainterCache.resolveEffectiveColor(neonRed, DanmakuColorMode.white),
        const Color(0xFFF5F7FA),
      );
    });
  });

  group('双端弹幕设置面板速度与色彩风格交互', () {
    testWidgets('触屏/桌面端弹窗在 375x812 下展示弹幕速度与色彩风格并可切换', (tester) async {
      await tester.binding.setSurfaceSize(const Size(375, 812));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () => showPointerDanmakuSettings(
                  context: ctx,
                  danmakuEnabled: true,
                  fontSize: 15,
                  opacity: 0.85,
                  onEnabledChanged: (_) {},
                  onFontSizeChanged: (_) {},
                  onOpacityChanged: (_) {},
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(find.text('弹幕速度'), findsOneWidget);
      expect(find.text('1.0x'), findsOneWidget);
      expect(find.text('色彩风格'), findsOneWidget);
      expect(find.text('护眼柔彩'), findsOneWidget);
      expect(find.text('原生色彩'), findsOneWidget);
      expect(find.text('纯净纯白'), findsOneWidget);

      await tester.tap(find.text('纯净纯白'));
      await tester.pumpAndSettle();
      expect(DanmakuPreferences.instance.colorMode, DanmakuColorMode.white);
      expect(tester.takeException(), isNull);
    });

    testWidgets('TV 端弹幕设置支持遥控器左右调整弹幕速度与色彩风格', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () => showTvDanmakuSettings(
                  context: ctx,
                  danmakuEnabled: true,
                  fontSize: 15,
                  opacity: 0.85,
                  onEnabledChanged: (_) {},
                  onFontSizeChanged: (_) {},
                  onOpacityChanged: (_) {},
                ),
                child: const Text('OpenTv'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('OpenTv'));
      await tester.pumpAndSettle();

      expect(find.text('弹幕速度'), findsOneWidget);
      expect(find.text('色彩风格'), findsOneWidget);

      // 先按右方向键从左侧分类栏进入右侧设置项列表，再向下移动到「弹幕速度」并向左调整 -0.1x
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      for (var i = 0; i < 4; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(DanmakuPreferences.instance.danmakuSpeed, 0.9);

      // 再向下移动到色彩风格并向右切换至原生色彩
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(DanmakuPreferences.instance.colorMode, DanmakuColorMode.original);
      expect(tester.takeException(), isNull);
    });
  });
}
