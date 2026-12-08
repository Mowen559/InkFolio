import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_banner_carousel.dart';
import 'package:deepcloud_mobile/presentation/components/immersive_hero_layout.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_navigation.dart';

FocusNode actionable(WidgetTester tester, String text) {
  var node = Focus.of(tester.element(find.text(text).last));
  while (!node.canRequestFocus && node.parent != null) {
    node = node.parent!;
  }
  return node;
}

void main() {
  late FocusNode play, top, below;
  late List<RuleItem> slides;
  var activated = <String>[];
  setUp(() {
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    play = FocusNode(debugLabel: 'desktop-play');
    top = FocusNode(debugLabel: 'toolbar');
    below = FocusNode(debugLabel: 'content');
    slides = List.generate(3, (i) => RuleItem(title: '海报 $i'));
    activated = [];
  });
  tearDown(() {
    play.dispose();
    top.dispose();
    below.dispose();
    DeviceProfile.overrideMode = FormFactorOverride.auto;
  });
  Future<void> mount(WidgetTester tester,
      {List<RuleItem>? items,
      Size viewport = const Size(1280, 720),
      double textScale = 1}) async {
    await tester.binding.setSurfaceSize(viewport);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final list = items ?? slides;
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
                textScaler: TextScaler.linear(textScale),
                disableAnimations: textScale > 1),
            child: child!),
        home: Scaffold(
            body: TvNavigationScope(
                child: Stack(children: [
          Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 640,
              child: HikerBannerCarousel(
                  item: list.first,
                  customSlides: list,
                  focusNode: play,
                  height: 640,
                  immersiveMode: true,
                  topSafePadding: 50,
                  overlayNavItems: const [
                    ImmersiveNavItem(label: '首页', isSelected: true),
                    ImmersiveNavItem(label: '日漫', isSelected: false)
                  ],
                  onOverlayNavTap: (_) {},
                  onItemClick: (s) => activated.add(s.title))),
          Positioned(
              top: 0,
              right: 0,
              width: 200,
              height: 50,
              child: TvFocusable(
                  focusNode: top, onTap: () {}, child: const Text('顶部工具栏'))),
          Positioned(
              top: 665,
              left: 0,
              right: 0,
              height: 50,
              child: TvFocusable(
                  focusNode: below, onTap: () {}, child: const Text('下方内容'))),
        ])))));
    await tester.pumpAndSettle();
  }

  Future<void> key(WidgetTester t, LogicalKeyboardKey k) async {
    await t.sendKeyEvent(k);
    await t.pumpAndSettle();
  }

  Future<void> close(WidgetTester t) async {
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
  }

  testWidgets('桌面播放按钮与缩略图各有实际动作大小的独立焦点', (t) async {
    await mount(t);
    final a = actionable(t, '播放正片'), b = actionable(t, '海报 1');
    expect(identical(a, b), false);
    expect(a.rect.width, lessThan(300));
    expect(b.rect.width, lessThan(180));
    await close(t);
  });
  testWidgets('桌面遥控获焦暂停，方向只移动缩略图，确认去重', (t) async {
    await mount(t);
    play.requestFocus();
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
    await key(t, LogicalKeyboardKey.enter);
    expect(activated, ['海报 0']);
    activated.clear();
    await key(t, LogicalKeyboardKey.arrowDown);
    await key(t, LogicalKeyboardKey.arrowRight);
    expect(actionable(t, '海报 1').hasPrimaryFocus, true);
    expect(activated, isEmpty);
    await key(t, LogicalKeyboardKey.enter);
    expect(activated, isEmpty);
    await key(t, LogicalKeyboardKey.arrowUp);
    expect(play.hasPrimaryFocus, true);
    await t.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await t.sendKeyRepeatEvent(LogicalKeyboardKey.enter);
    await t.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await t.pumpAndSettle();
    expect(activated, ['海报 1']);
    await close(t);
  });
  testWidgets('覆盖顶栏进入主动作，侧栏缩略图与下行双向连通且到顶停留', (t) async {
    await mount(t);
    top.requestFocus();
    await t.pumpAndSettle();
    await key(t, LogicalKeyboardKey.arrowDown);
    expect(play.hasPrimaryFocus, true);
    await key(t, LogicalKeyboardKey.arrowLeft);
    expect(actionable(t, '首页').hasPrimaryFocus, true);
    await key(t, LogicalKeyboardKey.arrowDown);
    expect(actionable(t, '日漫').hasPrimaryFocus, true);
    await key(t, LogicalKeyboardKey.arrowRight);
    expect(play.hasPrimaryFocus, true);
    await key(t, LogicalKeyboardKey.arrowDown);
    expect(actionable(t, '海报 0').hasPrimaryFocus, true);
    await key(t, LogicalKeyboardKey.arrowDown);
    expect(below.hasPrimaryFocus, true);
    await key(t, LogicalKeyboardKey.arrowUp);
    expect(actionable(t, '海报 0').hasPrimaryFocus, true);
    await key(t, LogicalKeyboardKey.arrowUp);
    expect(play.hasPrimaryFocus, true);
    await key(t, LogicalKeyboardKey.arrowUp);
    expect(top.hasPrimaryFocus, true);
    await key(t, LogicalKeyboardKey.arrowUp);
    expect(top.hasPrimaryFocus, true);
    await close(t);
  });
  testWidgets('长缩略图列表首尾停留，仅局部滚动且删除焦点项可恢复', (t) async {
    final items = List.generate(16, (i) => RuleItem(title: '长列表 $i'));
    await mount(t, items: items);
    play.requestFocus();
    await t.pumpAndSettle();
    await key(t, LogicalKeyboardKey.arrowDown);
    await key(t, LogicalKeyboardKey.arrowLeft);
    expect(actionable(t, '长列表 0').hasPrimaryFocus, true);
    for (var i = 0; i < 15; i++) {
      await key(t, LogicalKeyboardKey.arrowRight);
    }
    expect(actionable(t, '长列表 15').hasPrimaryFocus, true);
    await key(t, LogicalKeyboardKey.arrowRight);
    expect(actionable(t, '长列表 15').hasPrimaryFocus, true);
    final x = t.getRect(find.text('长列表 15')).left;
    expect(x, lessThan(1280));
    expect(activated, isEmpty);
    await mount(t, items: items.take(2).toList());
    expect(t.takeException(), isNull);
    expect(play.hasPrimaryFocus, true);
    await close(t);
  });
  testWidgets('弹层覆盖期间不轮播，鼠标点击保留原动作', (t) async {
    await mount(t);
    final before = actionable(t, '播放正片');
    final context = before.context!;
    showDialog<void>(
        context: context,
        builder: (_) => const AlertDialog(title: Text('覆盖层')));
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 6));
    await t.pumpAndSettle();
    await key(t, LogicalKeyboardKey.escape);
    await t.tap(find.text('播放正片'));
    await t.pumpAndSettle();
    expect(activated, ['海报 0']);
    await close(t);
  });
  for (final viewport in [
    const Size(1280, 720),
    const Size(1920, 1080),
    const Size(3840, 2160)
  ]) {
    testWidgets('大屏与200%文字及减少动画可用 $viewport', (t) async {
      await mount(t, viewport: viewport, textScale: 2);
      play.requestFocus();
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(play.rect.width, lessThan(400));
      await key(t, LogicalKeyboardKey.arrowDown);
      await key(t, LogicalKeyboardKey.arrowRight);
      expect(actionable(t, '海报 1').hasPrimaryFocus, true);
      expect(t.takeException(), isNull);
      await close(t);
    });
  }
  testWidgets('桌面窄窗口横排分类与圆点仍可遥控', (t) async {
    await mount(t, viewport: const Size(600, 720));
    play.requestFocus();
    await t.pumpAndSettle();
    await key(t, LogicalKeyboardKey.arrowLeft);
    expect(actionable(t, '首页').hasPrimaryFocus, true);
    await key(t, LogicalKeyboardKey.arrowRight);
    expect(actionable(t, '日漫').hasPrimaryFocus, true);
    await key(t, LogicalKeyboardKey.arrowDown);
    expect(play.hasPrimaryFocus, true);
    await key(t, LogicalKeyboardKey.arrowDown);
    await key(t, LogicalKeyboardKey.arrowRight);
    expect(
        FocusManager.instance.primaryFocus?.debugLabel, 'desktop-hero-thumb-1');
    await key(t, LogicalKeyboardKey.enter);
    expect(activated, isEmpty);
    await key(t, LogicalKeyboardKey.arrowUp);
    await key(t, LogicalKeyboardKey.enter);
    expect(activated, ['海报 1']);
    await close(t);
  });
}
