import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_sliver_builder.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_memory.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_navigation.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';

void main() {
  setUp(() => DeviceProfile.overrideMode = FormFactorOverride.tv);
  tearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);
  final items =
      List.generate(120, (i) => RuleItem(title: '项目 $i', url: 'hiker://empty#$i', colType: ArticleColType.text4));
  testWidgets('懒加载内容按相邻行推进，规则/页面分别恢复稳定条目与滚动位置', (tester) async {
    final memory = TvFocusMemoryController(), scroll = ScrollController(), page = ValueNotifier('rule-a');
    addTearDown(() => {scroll.dispose(), page.dispose()});
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: TvNavigationScope(
                child: ValueListenableBuilder(
                    valueListenable: page,
                    builder: (context, id, _) => TvFocusMemoryScope(
                        contextId: id,
                        controller: memory,
                        scrollController: scroll,
                        items: items,
                        ready: true,
                        child: ColTypeSliverBuilder.buildPortalScrollView(
                            controller: scroll,
                            horizontalPadding: 20,
                            verticalPadding: 8,
                            maxWidth: 1000,
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                            items: items,
                            onItemTap: (_) {},
                            scrollKey: ValueKey(id))))))));
    await tester.pumpAndSettle();
    for (var i = 0; i < 18; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    memory.capture();
    final original = memory.snapshots['rule-a']!;
    expect(original.order, greaterThan(20));
    expect(scroll.offset, greaterThan(0));
    page.value = 'rule-b';
    await tester.pumpAndSettle();
    memory.capture();
    expect(memory.snapshots['rule-b']!.order, 0);
    page.value = 'rule-a';
    await tester.pumpAndSettle();
    memory.capture();
    expect(memory.snapshots['rule-a']!.id, original.id);
    expect(scroll.offset, closeTo(original.offset, 1));
    for (var i = 0; i < 80; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
    }
    memory.capture();
    final end = memory.snapshots['rule-a']!;
    expect(end.order, 114);
    final offset = scroll.offset;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    memory.capture();
    expect(memory.snapshots['rule-a']!.id, end.id);
    expect(scroll.offset, offset);
  });
  testWidgets('条目重排按标识恢复，删除后回退附近有效条目', (tester) async {
    final memory = TvFocusMemoryController(), scroll = ScrollController();
    final state = ValueNotifier((id: 'a', data: items.take(12).toList()));
    addTearDown(() => {scroll.dispose(), state.dispose()});
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ValueListenableBuilder(
                valueListenable: state,
                builder: (context, value, _) => TvFocusMemoryScope(
                    contextId: value.id,
                    controller: memory,
                    scrollController: scroll,
                    items: value.data,
                    ready: true,
                    child: ColTypeSliverBuilder.buildPortalScrollView(
                        controller: scroll,
                        horizontalPadding: 10,
                        verticalPadding: 8,
                        maxWidth: 1000,
                        mainAxisSpacing: 10,
                        crossAxisSpacing: 10,
                        items: value.data,
                        onItemTap: (_) {},
                        scrollKey: ValueKey(value.id)))))));
    await tester.pumpAndSettle();
    for (var i = 0; i < 5; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    memory.capture();
    expect(memory.snapshots['a']!.order, 5);
    final selected = memory.snapshots['a']!.id;
    state.value = (id: 'b', data: items.take(4).toList());
    await tester.pumpAndSettle();
    state.value = (id: 'a', data: items.take(12).toList().reversed.toList());
    await tester.pumpAndSettle();
    memory.capture();
    expect(memory.snapshots['a']!.id, selected);
    state.value = (id: 'a', data: items.take(12).where((it) => it.title != '项目 5').toList());
    await tester.pumpAndSettle();
    memory.capture();
    expect(memory.snapshots['a']!.id, isNot(selected));
  });
  testWidgets('等待数据时用户已经导航，延迟恢复不能抢回焦点', (tester) async {
    final memory = TvFocusMemoryController(),
        scroll = ScrollController(),
        ready = ValueNotifier(false),
        menu = FocusNode();
    addTearDown(() => {scroll.dispose(), ready.dispose(), menu.dispose()});
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      TvFocusable(focusNode: menu, autoFocus: true, onTap: () {}, child: const Text('菜单')),
      Expanded(
          child: ValueListenableBuilder(
              valueListenable: ready,
              builder: (context, loaded, _) => TvFocusMemoryScope(
                  contextId: 'delayed',
                  controller: memory,
                  scrollController: scroll,
                  items: loaded ? items.take(8).toList() : const [],
                  ready: loaded,
                  child: loaded
                      ? ColTypeSliverBuilder.buildPortalScrollView(
                          controller: scroll,
                          horizontalPadding: 10,
                          verticalPadding: 8,
                          maxWidth: 1000,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 10,
                          items: items.take(8).toList(),
                          onItemTap: (_) {})
                      : const Text('加载中')))),
    ]))));
    await tester.pumpAndSettle();
    expect(menu.hasPrimaryFocus, true);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    ready.value = true;
    await tester.pumpAndSettle();
    expect(menu.hasPrimaryFocus, true);
  });
}
