import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_reveal.dart';

void main() {
  setUp(() => DeviceProfile.overrideMode = FormFactorOverride.tv);
  tearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);
  testWidgets('已可见项目获焦与恢复不应把列表拉到居中', (tester) async {
    final scroll = ScrollController(initialScrollOffset: 200);
    final node = FocusNode();
    addTearDown(() {
      scroll.dispose();
      node.dispose();
    });
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
      height: 400,
      child: SingleChildScrollView(
          controller: scroll,
          child: Column(children: [
            const SizedBox(height: 300),
            TvFocusable(
                focusNode: node, onTap: () {}, child: const SizedBox(height: 50, width: 200, child: Text('可见条目'))),
            const SizedBox(height: 800),
          ])),
    ))));
    final before = scroll.offset;
    node.requestFocus();
    await tester.pumpAndSettle();
    expect(scroll.offset, before);
  });
  testWidgets('离屏跟焦只移动最近的列表，不拉动外层滚动', (tester) async {
    final outer = ScrollController(initialScrollOffset: 200), inner = ScrollController(), node = FocusNode();
    addTearDown(() => {outer.dispose(), inner.dispose(), node.dispose()});
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                height: 400,
                child: SingleChildScrollView(
                    controller: outer,
                    child: Column(children: [
                      const SizedBox(height: 300),
                      SizedBox(
                          height: 220,
                          child: SingleChildScrollView(
                              controller: inner,
                              child: Column(children: [
                                const SizedBox(height: 500),
                                TvFocusable(
                                    focusNode: node,
                                    onTap: () {},
                                    child: const SizedBox(width: 100, height: 50, child: Text('内层目标'))),
                                const SizedBox(height: 500),
                              ]))),
                      const SizedBox(height: 800),
                    ]))))));
    await tester.pumpAndSettle();
    TvFocusReveal.request(node);
    await tester.pumpAndSettle();
    expect(outer.offset, 200);
    expect(inner.offset, closeTo(330, 1));
  });
  testWidgets('连续请求取消过时跟焦，超高目标不反复居中', (tester) async {
    final scroll = ScrollController(), first = FocusNode(), last = FocusNode();
    addTearDown(() => {scroll.dispose(), first.dispose(), last.dispose()});
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
                height: 400,
                child: SingleChildScrollView(
                    controller: scroll,
                    child: Column(children: [
                      const SizedBox(height: 300),
                      TvFocusable(
                          focusNode: first,
                          onTap: () {},
                          child: const SizedBox(height: 800, width: 200, child: Text('超高海报'))),
                      const SizedBox(height: 200),
                      TvFocusable(
                          focusNode: last,
                          onTap: () {},
                          child: const SizedBox(height: 50, width: 100, child: Text('后续动作'))),
                      const SizedBox(height: 500),
                    ]))))));
    await tester.pumpAndSettle();
    TvFocusReveal.request(first);
    await tester.pumpAndSettle();
    expect(scroll.offset, 300);
    TvFocusReveal.request(last);
    await tester.pump();
    TvFocusReveal.request(first);
    await tester.pumpAndSettle();
    expect(scroll.offset, 300);
    expect(first.hasPrimaryFocus, true);
    TvFocusReveal.request(last, intent: TvFocusIntent.restore);
    await tester.pumpAndSettle();
    expect(scroll.offset, 300, reason: '恢复焦点本身不触发跟焦');
  });
}
