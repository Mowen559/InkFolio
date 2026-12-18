import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_remote_input_host.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_minus_one_drawer.dart';

void main() {
  setUp(() => DeviceProfile.overrideMode = FormFactorOverride.tv);
  tearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);
  testWidgets('负一屏长列表定位当前规则、背景隔离、移动不切换与关闭原位', (tester) async {
    final animation = AnimationController(vsync: const TestVSync(), duration: const Duration(milliseconds: 220));
    final opener = FocusNode(debugLabel: 'home-menu');
    addTearDown(() => {animation.dispose(), opener.dispose()});
    final rules =
        List.generate(100, (i) => HikerRule(id: '$i', title: '应用 $i', author: '作者', group: '分组', url: 'hiker://empty'));
    var selections = 0;
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => TvRemoteInputHost(child: child!),
        home: Scaffold(
            body: AnimatedBuilder(
                animation: animation,
                builder: (context, _) => Stack(children: [
                      ExcludeFocus(
                          excluding: animation.value > 0 || animation.status == AnimationStatus.forward,
                          child: TvFocusable(
                              focusNode: opener,
                              autoFocus: true,
                              onTap: () => animation.forward(),
                              child: const Text('小程序'))),
                      HomeMinusOneDrawer(
                          animation: animation,
                          controller: animation,
                          panelWidth: 400,
                          rules: rules,
                          currentRule: rules[80],
                          onSelectRule: (_) {
                            selections++;
                            animation.reverse();
                          },
                          onRefreshRules: () {},
                          onOpenImport: () {},
                          onOpenDownloads: () {},
                          onClose: () => animation.reverse()),
                    ])))));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, isNot(opener));
    expect(opener.canRequestFocus, false);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(selections, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(opener.hasPrimaryFocus, true);
    expect(animation.value, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(opener.canRequestFocus, false);
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_apps')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用 0'));
    await tester.pumpAndSettle();
    expect(selections, 1);
    expect(animation.value, 0);
    expect(opener.canRequestFocus, true);
    opener.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_apps')));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(animation.value, 1, reason: '首次返回收起输入法');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(animation.value, 0);
    expect(opener.hasPrimaryFocus, true);
  });
  testWidgets('空规则负一屏边界焦点保持在抽屉内不穿透', (tester) async {
    final animation = AnimationController(vsync: const TestVSync(), value: 1);
    addTearDown(animation.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: HomeMinusOneDrawer(
                animation: animation,
                controller: animation,
                panelWidth: 400,
                rules: const [],
                currentRule: null,
                onSelectRule: (_) {},
                onRefreshRules: () {},
                onOpenImport: () {},
                onOpenDownloads: () {},
                onClose: () {}))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_apps')));
    await tester.pumpAndSettle();
    expect(find.text('未找到符合条件的小程序'), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_nav_manage')), findsNothing);
    expect(find.byKey(const ValueKey('sidebar_apps_manage_btn')), findsOneWidget);
    final initialFocus = FocusManager.instance.primaryFocus;
    expect(initialFocus, isNotNull);
    for (var i = 0; i < 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    expect(FocusManager.instance.primaryFocus, isNotNull);
  });
}
