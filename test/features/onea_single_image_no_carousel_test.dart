import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/core/util/media_url_kind.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_sliver_builder.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_banner_carousel.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_hero_banner_card.dart';

void main() {
  test('isImageUrl 识别图片扩展名与 @image= 解密后缀', () {
    expect(isImageUrl('https://img.example/a.jpeg'), isTrue);
    expect(isImageUrl('https://img.example/a.JPG?x=1'), isTrue);
    expect(
        isImageUrl('https://img.example/a.jpeg@image=.js:(() => {\n return 1; })'),
        isTrue);
    expect(isImageUrl('https://img.example/a.jpg@Referer=https://x'), isTrue);
    expect(isImageUrl('https://cdn.example/index.m3u8'), isFalse);
    expect(isImageUrl('{"urls":["https://cdn.example/index.m3u8"]}'), isFalse);
    expect(isImageUrl('hiker://page/erji1?page=fypage'), isFalse);
    expect(isImageUrl(''), isFalse);
  });

  List<RuleItem> figureItems(int n) => List<RuleItem>.generate(
        n,
        (i) => RuleItem(
          title: '',
          img: 'https://img.example/figure$i.jpg',
          url: 'https://img.example/figure$i.jpg',
          colType: ArticleColType.pic1Full,
        ),
      );

  List<RuleItem> cardItems(int n) => List<RuleItem>.generate(
        n,
        (i) => RuleItem(
          title: '点播$i',
          img: 'https://img.example/card$i.jpg',
          url: 'hiker://page/erji1?page=fypage#noHistory#',
          colType: ArticleColType.pic1Card,
        ),
      );

  testWidgets('连续 pic_1_full 图文图片不再被合并成轮播', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (ctx) {
          final tiles = ColTypeResolver.buildFlowTiles(
            context: ctx,
            items: figureItems(8),
            onItemTap: (_) {},
            availableWidth: 400,
          );
          return SingleChildScrollView(child: StaggeredGrid.count(crossAxisCount: ColTypeResolver.gridCrossAxisCount, children: tiles));
        }),
      ),
    ));
    await tester.pump();
    expect(find.byType(HikerBannerCarousel), findsNothing);
  });

  testWidgets('连续 pic_1_card 点播卡片不再被合并成轮播', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (ctx) {
          final tiles = ColTypeResolver.buildFlowTiles(
            context: ctx,
            items: cardItems(6),
            onItemTap: (_) {},
            availableWidth: 400,
          );
          return SingleChildScrollView(child: StaggeredGrid.count(crossAxisCount: ColTypeResolver.gridCrossAxisCount, children: tiles));
        }),
      ),
    ));
    await tester.pump();
    expect(find.byType(HikerBannerCarousel), findsNothing);
    expect(find.byType(HikerHeroBannerCard), findsNWidgets(6));
  });

  testWidgets('显式 banner_carousel 条目不依赖相邻条目也能正常渲染轮播', (tester) async {
    final banner = RuleItem(
      title: '推荐',
      colType: ArticleColType.bannerCarousel,
      url: 'hiker://empty',
      extra: {
        'slides': [
          {'title': 'A', 'img': 'https://img.example/a.jpg', 'url': 'https://x.example/a'},
          {'title': 'B', 'img': 'https://img.example/b.jpg', 'url': 'https://x.example/b'},
        ],
      },
    );
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (ctx) {
          final tiles = ColTypeResolver.buildFlowTiles(
            context: ctx,
            items: [banner],
            onItemTap: (_) {},
            availableWidth: 400,
          );
          return SingleChildScrollView(child: StaggeredGrid.count(crossAxisCount: ColTypeResolver.gridCrossAxisCount, children: tiles));
        }),
      ),
    ));
    await tester.pump();
    expect(find.byType(HikerBannerCarousel), findsOneWidget);
  });

  testWidgets('Sliver 虚拟化路径同样不合并 pic_1_card 轮播', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(builder: (ctx) {
          return CustomScrollView(
            slivers: [
              ColTypeSliverBuilder.buildSliverList(
                context: ctx,
                items: cardItems(10),
                availableWidth: 400,
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                onItemTap: (_) {},
              ),
            ],
          );
        }),
      ),
    ));
    await tester.pump();
    expect(find.byType(HikerBannerCarousel), findsNothing);
  });
}
