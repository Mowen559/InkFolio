import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_banner_carousel.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_navigation.dart';

void main() {
  setUp(() => DeviceProfile.overrideMode = FormFactorOverride.tv);
  tearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);

  testWidgets('海报向上到边界不能跳到底部动作', (tester) async {
    final banner = FocusNode();
    final bottom = FocusNode(debugLabel: 'bottom');
    addTearDown(() {
      banner.dispose();
      bottom.dispose();
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      HikerBannerCarousel(item: RuleItem(title: '海报'), focusNode: banner, onItemClick: (_) {}),
      TvFocusable(focusNode: bottom, onTap: () {}, child: const Text('底部')),
    ]))));
    banner.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(banner.hasFocus, isTrue, reason: '向上无相邻节点时必须停留，不能退回 previousFocus');
  });
  testWidgets('行首尾停留、短行夹紧并保留原列意图', (tester) async {
    final nodes = List.generate(7, (i) => FocusNode(debugLabel: 'cell-$i'));
    addTearDown(() {
      for (final node in nodes) {
        node.dispose();
      }
    });
    Widget cell(int i) => SizedBox(
        width: 100,
        height: 60,
        child: TvFocusable(focusNode: nodes[i], onTap: () {}, scaleMultiplier: 1, child: Text('格子 $i')));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: TvNavigationScope(
                child: Column(children: [
      Row(children: [cell(0), cell(1), cell(2)]),
      const SizedBox(height: 20),
      Row(children: [cell(3)]),
      const SizedBox(height: 20),
      Row(children: [cell(4), cell(5), cell(6)]),
    ])))));
    nodes[2].requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(nodes[3].hasPrimaryFocus, true);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(nodes[6].hasPrimaryFocus, true);
    for (var i = 0; i < 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    expect(nodes[6].hasPrimaryFocus, true);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(nodes[2].hasPrimaryFocus, true);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(nodes[2].hasPrimaryFocus, true);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(nodes[2].hasPrimaryFocus, true);
    nodes[0].requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pumpAndSettle();
    expect(nodes[0].hasPrimaryFocus, true);
  });
  testWidgets('装饰容器与禁用控件不抢焦点', (tester) async {
    final first = FocusNode(), disabled = FocusNode(), last = FocusNode();
    addTearDown(() => {first.dispose(), disabled.dispose(), last.dispose()});
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: TvNavigationScope(
                child: Column(children: [
      TvFocusable(focusNode: first, onTap: () {}, child: const SizedBox(height: 50, width: 200, child: Text('首项'))),
      TvFocusable(
          focusNode: disabled,
          canRequestFocus: false,
          child: const SizedBox(height: 50, width: 200, child: Text('禁用项'))),
      const SizedBox(height: 80),
      TvFocusable(focusNode: last, onTap: () {}, child: const SizedBox(height: 50, width: 200, child: Text('末项'))),
    ])))));
    first.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(last.hasPrimaryFocus, true);
    expect(disabled.hasFocus, false);
  });
}
