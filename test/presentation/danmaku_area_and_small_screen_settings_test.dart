import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/player/danmaku_service.dart';
import 'package:deepcloud_mobile/presentation/components/danmaku_view.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_pointer_danmaku_settings.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_tv_danmaku_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DanmakuView 显示区域布局与限制', () {
    test('按显示比例准确限制轨道数与最大底部边界并钳制异常入参', () {
      const canvasHeight = 418.0; // topPad=18, available=400
      const fontSize = 15.0; // trackHeight=25

      final quarter = DanmakuView.computeTrackLayout(
        canvasHeight: canvasHeight,
        fontSize: fontSize,
        displayArea: 0.25,
      );
      final half = DanmakuView.computeTrackLayout(
        canvasHeight: canvasHeight,
        fontSize: fontSize,
        displayArea: 0.50,
      );
      final threeQuarter = DanmakuView.computeTrackLayout(
        canvasHeight: canvasHeight,
        fontSize: fontSize,
        displayArea: 0.75,
      );
      final full = DanmakuView.computeTrackLayout(
        canvasHeight: canvasHeight,
        fontSize: fontSize,
        displayArea: 1.00,
      );

      expect(quarter.topPad, 18.0);
      expect(quarter.maxBottom, 118.0);
      expect(quarter.trackCount, 4);

      expect(half.maxBottom, 218.0);
      expect(half.trackCount, 8);

      expect(threeQuarter.maxBottom, 318.0);
      expect(threeQuarter.trackCount, 12);

      expect(full.maxBottom, 418.0);
      expect(full.trackCount, 16);

      // 非法比例钳制到 [0.25, 1.0]
      final clampedMin = DanmakuView.computeTrackLayout(
        canvasHeight: canvasHeight,
        fontSize: fontSize,
        displayArea: 0.01,
      );
      final clampedMax = DanmakuView.computeTrackLayout(
        canvasHeight: canvasHeight,
        fontSize: fontSize,
        displayArea: 2.5,
      );
      expect(clampedMin, equals(quarter));
      expect(clampedMax, equals(full));

      // 超小画布采用紧凑顶部留白 (8px)
      final compact = DanmakuView.computeTrackLayout(
        canvasHeight: 168.0,
        fontSize: 15.0,
        displayArea: 0.50,
      );
      expect(compact.topPad, 8.0);
      expect(compact.maxBottom, 88.0);
      expect(compact.trackCount, 3);
    });

    testWidgets('DanmakuView 响应 displayArea 切换无异常重绘', (tester) async {
      const items = <DanmakuItem>[
        DanmakuItem(time: 1.0, mode: 1, color: Colors.white, text: '测试弹幕 A'),
        DanmakuItem(time: 1.5, mode: 1, color: Colors.white, text: '测试弹幕 B'),
      ];
      await tester.pumpWidget(const MaterialApp(
        home: SizedBox(
          width: 480,
          height: 270,
          child: DanmakuView(
            danmakuList: items,
            currentPosition: Duration(seconds: 2),
            displayArea: 0.25,
          ),
        ),
      ));
      await tester.pump();

      await tester.pumpWidget(const MaterialApp(
        home: SizedBox(
          width: 480,
          height: 270,
          child: DanmakuView(
            danmakuList: items,
            currentPosition: Duration(seconds: 2),
            displayArea: 0.75,
          ),
        ),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });

  group('小屏与横屏弹幕设置弹窗完整性及滚动适配', () {
    Future<void> pumpSheetAtSize(
      WidgetTester tester, {
      required Size surfaceSize,
      required ValueChanged<double> onAreaChanged,
      VoidCallback? onOpenMatcher,
    }) async {
      await tester.binding.setSurfaceSize(surfaceSize);
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () => showPointerDanmakuSettings(
                  context: context,
                  danmakuEnabled: true,
                  fontSize: 15.0,
                  opacity: 0.85,
                  displayArea: 1.0,
                  onEnabledChanged: (_) {},
                  onFontSizeChanged: (_) {},
                  onOpacityChanged: (_) {},
                  onDisplayAreaChanged: onAreaChanged,
                  onOpenDanmakuMatcher: onOpenMatcher ?? () {},
                ),
                child: const Text('打开弹幕设置'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开弹幕设置'));
      await tester.pumpAndSettle();
    }

    testWidgets('窄竖屏 360x640 下完整展示全部控件且无溢出，支持切换显示区域', (tester) async {
      double? updatedArea;
      await pumpSheetAtSize(
        tester,
        surfaceSize: const Size(360, 640),
        onAreaChanged: (v) => updatedArea = v,
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(SingleChildScrollView), findsOneWidget);
      expect(find.text('弹幕偏好设置'), findsOneWidget);
      expect(find.text('字号大小'), findsOneWidget);
      expect(find.text('不透明度'), findsOneWidget);
      expect(find.text('显示区域'), findsOneWidget);
      expect(find.text('1/4 屏'), findsOneWidget);
      expect(find.text('半屏'), findsOneWidget);
      expect(find.text('3/4 屏'), findsOneWidget);
      expect(find.text('全屏'), findsOneWidget);
      expect(find.text('搜索 / 切换弹幕源或导入本地 XML'), findsOneWidget);

      await tester.tap(find.text('半屏'));
      await tester.pumpAndSettle();
      expect(updatedArea, equals(0.50));

      // 关闭弹幕开关后，区域芯片应禁用交互
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      final quarterChip = tester.widget<ChoiceChip>(
        find.ancestor(of: find.text('1/4 屏'), matching: find.byType(ChoiceChip)),
      );
      expect(quarterChip.onSelected, isNull);
    });

    testWidgets('极矮横屏小屏 640x360 下可滚动访问底部控件且零溢出', (tester) async {
      double? updatedArea;
      var matcherOpened = false;
      await pumpSheetAtSize(
        tester,
        surfaceSize: const Size(640, 360),
        onAreaChanged: (v) => updatedArea = v,
        onOpenMatcher: () => matcherOpened = true,
      );

      expect(tester.takeException(), isNull);
      expect(find.byType(SingleChildScrollView), findsOneWidget);

      await tester.ensureVisible(find.text('1/4 屏'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1/4 屏'));
      await tester.pumpAndSettle();
      expect(updatedArea, equals(0.25));

      final sourceTile = find.text('搜索 / 切换弹幕源或导入本地 XML');
      await tester.ensureVisible(sourceTile);
      await tester.pumpAndSettle();
      await tester.tap(sourceTile);
      await tester.pumpAndSettle();
      expect(matcherOpened, isTrue);
      expect(tester.takeException(), isNull);
    });

    testWidgets('TV 端弹幕设置支持遥控器步进切换显示区域', (tester) async {
      double area = 1.0;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () => showTvDanmakuSettings(
                context: context,
                danmakuEnabled: true,
                fontSize: 15.0,
                opacity: 0.85,
                displayArea: area,
                onEnabledChanged: (_) {},
                onFontSizeChanged: (_) {},
                onOpacityChanged: (_) {},
                onDisplayAreaChanged: (v) => area = v,
              ),
              child: const Text('TV弹幕'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('TV弹幕'));
      await tester.pumpAndSettle();

      expect(find.text('显示区域'), findsOneWidget);
      expect(find.text('全屏'), findsOneWidget);

      // 焦点移至 danmaku-area（第 4 项）并向左步进切换到 3/4 屏
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      for (var i = 0; i < 3; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(area, equals(0.75));
      expect(find.text('3/4 屏'), findsOneWidget);
    });
  });

  group('AppSettings 弹幕显示区域持久化', () {
    test('setDanmakuDisplayArea 正确规范化并写入设置存储', () async {
      final written = <String, String>{};
      final previous = AppSettings.debugVarWriterOverride;
      AppSettings.debugVarWriterOverride = (key, value) async {
        written[key] = value;
      };
      addTearDown(() => AppSettings.debugVarWriterOverride = previous);

      await AppSettings.instance.setDanmakuDisplayArea(0.5);
      expect(AppSettings.instance.danmakuDisplayArea, equals(0.5));
      expect(written[AppSettings.keyDanmakuDisplayArea], equals('0.50'));

      await AppSettings.instance.setDanmakuDisplayArea(0.05);
      expect(AppSettings.instance.danmakuDisplayArea, equals(0.25));
      expect(written[AppSettings.keyDanmakuDisplayArea], equals('0.25'));

      await AppSettings.instance.setDanmakuDisplayArea(1.0);
      expect(AppSettings.instance.danmakuDisplayArea, equals(1.0));
      expect(written[AppSettings.keyDanmakuDisplayArea], equals('1.00'));
    });
  });
}
