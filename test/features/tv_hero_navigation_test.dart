import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_hero_showcase.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_banner_carousel.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_navigation.dart';

void main() {
  setUp(() => DeviceProfile.overrideMode = FormFactorOverride.tv);
  tearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);
  testWidgets('TV Hero 真实动作、缩略图确认、上下连通、暂停及边界', (tester) async {
    final play = FocusNode(), after = FocusNode();
    addTearDown(() => {play.dispose(), after.dispose()});
    final slides = List.generate(3, (i) => RuleItem(title: '海报 $i'));
    var activated = -1;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: TvNavigationScope(
                child: Column(children: [
      HikerBannerCarousel(
          item: slides.first,
          customSlides: slides,
          focusNode: play,
          height: 400,
          onItemClick: (item) => activated = slides.indexOf(item)),
      TvFocusable(focusNode: after, onTap: () {}, child: const SizedBox(height: 50, width: 100, child: Text('下一行'))),
    ])))));
    play.requestFocus();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 12));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(activated, 0, reason: '聚焦期间不得自动轮播');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'hero-thumb-0');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(activated, 0, reason: '移动缩略图不能提交');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(activated, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    for (var i = 0; i < 20; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'hero-thumb-2');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(after.hasPrimaryFocus, true);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'hero-thumb-2');
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('DSL 大舞台缩略图获焦不切换，确认后切换且组内暂停轮播', (tester) async {
    final play = FocusNode();
    addTearDown(play.dispose);
    var activated = -1;
    final slides = List.generate(3, (i) => <String, dynamic>{'title': 'DSL 海报 $i', 'cover': '', 'description': '示例内容'});
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: TvNavigationScope(
                child: SingleChildScrollView(
                    child: DslHeroShowcase(
                        node: const DeepNodeDefinition(id: 'hero', type: 'Hero'),
                        slides: slides,
                        variant: 'default',
                        stageFocusNode: play,
                        onTrigger: (_, {item, index, event}) => activated = index ?? -1))))));
    await tester.pumpAndSettle();
    play.requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(activated, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(activated, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
