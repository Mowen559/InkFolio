import 'package:flutter/material.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/adaptive_scaffold.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_sliver_builder.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_banner_carousel.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focus_navigation.dart';

/// Neutral fixture using the real overlay scaffold and portal scroll hierarchy.
class TvHeroRevealFixture extends StatelessWidget {
  final ScrollController scroll;
  final FocusNode play, content;
  final GlobalKey barKey;
  final double barHeight;
  const TvHeroRevealFixture(
      {super.key,
      required this.scroll,
      required this.play,
      required this.content,
      required this.barKey,
      this.barHeight = 56});
  @override
  Widget build(BuildContext context) {
    final slides =
        List.generate(3, (i) => RuleItem(title: '示例海报 $i', desc: '中立跟焦验证'));
    return TvNavigationScope(
        child: AdaptiveScaffold(
            currentIndex: 0,
            onNavigationChanged: (_) {},
            destinations: const [],
            extendBodyBehindTitleBar: true,
            useTopBarNavigation: true,
            appBar: PreferredSize(
                preferredSize: Size.fromHeight(barHeight),
                child: Container(
                    key: barKey,
                    height: barHeight,
                    color: Theme.of(context).colorScheme.surface,
                    alignment: Alignment.center,
                    child: const Text('固定顶栏遮挡区域'))),
            body: ColTypeSliverBuilder.buildPortalScrollView(
              controller: scroll,
              horizontalPadding: 24,
              verticalPadding: 6,
              maxWidth: 1680,
              mainAxisSpacing: 16,
              crossAxisSpacing: 16,
              items: const [],
              onItemTap: (_) {},
              immersiveHero: HikerBannerCarousel(
                  item: slides.first,
                  customSlides: slides,
                  focusNode: play,
                  height: 640,
                  immersiveMode: true,
                  topSafePadding: barHeight,
                  onItemClick: (_) {}),
              header: TvFocusable(
                  focusNode: content,
                  onTap: () {},
                  child: const SizedBox(
                      width: 240, height: 56, child: Text('海报下方内容'))),
              footer: const SizedBox(height: 1000),
            )));
  }
}
