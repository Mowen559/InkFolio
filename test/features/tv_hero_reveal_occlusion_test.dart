import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/components/adaptive_scaffold.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_navigation.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_reveal.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_hero_showcase.dart';
import '../support/tv_hero_reveal_fixture.dart';

void main() {
  for (final tv in [true, false]) {
    for (final cfg in [
      (size: const Size(1280, 720), scale: 1.0, label: '720p'),
      (size: const Size(1920, 1080), scale: 2.0, label: '1080p-2x'),
      (size: const Size(3840, 2160), scale: 1.5, label: '4k-1.5x'),
    ]) {
      testWidgets('从内容经缩略图向上返回主动作必须避开实际顶栏 tv=$tv ${cfg.label}', (t) async {
        DeviceProfile.overrideMode =
            tv ? FormFactorOverride.tv : FormFactorOverride.auto;
        await t.binding.setSurfaceSize(cfg.size);
        final scroll = ScrollController(initialScrollOffset: 450),
            play = FocusNode(debugLabel: 'probe-play'),
            content = FocusNode();
        final bar = GlobalKey();
        await t.pumpWidget(MaterialApp(
            home: MediaQuery(
                data: MediaQueryData(
                    size: cfg.size, textScaler: TextScaler.linear(cfg.scale)),
                child: TvHeroRevealFixture(
                    scroll: scroll, play: play, content: content, barKey: bar))));
        await t.pumpAndSettle();
        // 先模拟一次点击（TvFocusIntent.pointer）再按方向键返回，验证 D-Pad 仍强制跟焦避让顶栏
        await t.tap(find.text('海报下方内容'));
        await t.pumpAndSettle();
        content.requestFocus();
        await t.pumpAndSettle();
        await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await t.pumpAndSettle();
        final thumbnail = FocusManager.instance.primaryFocus!;
        expect(thumbnail, isNot(play));
        await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
        await t.pumpAndSettle();
        expect(play.hasPrimaryFocus, true);
        final bottom = t.getRect(find.byKey(bar)).bottom;
        expect(play.rect.top, greaterThanOrEqualTo(bottom + 4),
            reason: '主动作已经获焦，但被固定顶栏遮住');
        expect(play.rect.bottom, lessThanOrEqualTo(cfg.size.height));
        final offset = scroll.offset;
        TvFocusReveal.request(play);
        await t.pumpAndSettle();
        expect(scroll.offset, offset, reason: '已经安全可见时不重复滚动');
        await t.pumpWidget(const SizedBox());
        await t.pumpAndSettle();
        scroll.dispose();
        play.dispose();
        content.dispose();
        DeviceProfile.overrideMode = FormFactorOverride.auto;
        await t.binding.setSurfaceSize(null);
      });
    }
  }

  testWidgets('DslHeroShowcase 从内容经横向海报坞向上返回播放按钮必须避开固定顶栏', (t) async {
    DeviceProfile.overrideMode = FormFactorOverride.tv;
    await t.binding.setSurfaceSize(const Size(1280, 720));
    final scroll = ScrollController(initialScrollOffset: 240);
    final play = FocusNode(debugLabel: 'dsl-hero-play');
    final content = FocusNode(debugLabel: 'dsl-below-content');
    final bar = GlobalKey();
    final slides = List.generate(
        4, (i) => {'title': '剧目 $i', 'subtitle': '副标 $i', 'cover': ''});

    await t.pumpWidget(MaterialApp(
      home: TvNavigationScope(
        child: AdaptiveScaffold(
          currentIndex: 0,
          onNavigationChanged: (_) {},
          destinations: const [],
          extendBodyBehindTitleBar: true,
          useTopBarNavigation: true,
          appBar: PreferredSize(
            preferredSize: const Size.fromHeight(56),
            child: Container(
              key: bar,
              height: 56,
              color: Colors.black87,
              child: const Text('固定顶栏'),
            ),
          ),
          body: CustomScrollView(
            controller: scroll,
            slivers: [
              SliverToBoxAdapter(
                child: DslHeroShowcase(
                  node: const DeepNodeDefinition(id: 'hero', type: 'HeroShowcase'),
                  slides: slides,
                  variant: 'cinema',
                  fullBleed: true,
                  loading: false,
                  stageFocusNode: play,
                  onTrigger: (_, {item, index, event}) {},
                ),
              ),
              SliverToBoxAdapter(
                child: TvFocusable(
                  focusNode: content,
                  onTap: () {},
                  child: const SizedBox(
                      height: 80, child: Text('下方片单入口')),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 900)),
            ],
          ),
        ),
      ),
    ));
    await t.pumpAndSettle();
    await t.tap(find.text('下方片单入口'));
    await t.pumpAndSettle();
    content.requestFocus();
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await t.pumpAndSettle();
    expect(play.hasPrimaryFocus, isTrue);
    final bottom = t.getRect(find.byKey(bar)).bottom;
    expect(play.rect.top, greaterThanOrEqualTo(bottom + 4),
        reason: 'DslHeroShowcase 播放按钮向上返回后不得被固定顶栏遮挡');
    await t.pumpWidget(const SizedBox());
    await t.pumpAndSettle();
    scroll.dispose();
    play.dispose();
    content.dispose();
    DeviceProfile.overrideMode = FormFactorOverride.auto;
    await t.binding.setSurfaceSize(null);
  });
}
