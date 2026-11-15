import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';

void main() {
  group('海阔视界 ColType 全量对齐与别名解析测试', () {
    test('1. 核心缺失 ColType 枚举及标准别名 100% 正确映射', () {
      expect(ArticleColType.fromString('movie_1'), ArticleColType.movie1);
      expect(ArticleColType.fromString('movie_3_marquee'), ArticleColType.movie3Marquee);
      expect(ArticleColType.fromString('pic_1_full'), ArticleColType.pic1Full);
      expect(ArticleColType.fromString('pic_2_card'), ArticleColType.pic2Card);
      expect(ArticleColType.fromString('pic_3_square'), ArticleColType.pic3Square);
      expect(ArticleColType.fromString('card_pic_1'), ArticleColType.cardPic1);
      expect(ArticleColType.fromString('banner'), ArticleColType.bannerCarousel);
      expect(ArticleColType.fromString('card_pic_2'), ArticleColType.cardPic2);
      expect(ArticleColType.fromString('card_pic_3'), ArticleColType.cardPic3);
      expect(ArticleColType.fromString('card_pic_2_2'), ArticleColType.cardPic22);
      expect(ArticleColType.fromString('card_pic_2_2_left'), ArticleColType.cardPic22Left);
      expect(ArticleColType.fromString('icon_1_search'), ArticleColType.icon1Search);
      expect(ArticleColType.fromString('icon_2_round'), ArticleColType.icon2Round);
      expect(ArticleColType.fromString('icon_3_small'), ArticleColType.icon3Small);
      expect(ArticleColType.fromString('icon_small_3'), ArticleColType.icon3Small);
      expect(ArticleColType.fromString('icon_4_card'), ArticleColType.icon4Card);
      expect(ArticleColType.fromString('avatar'), ArticleColType.avatar);
      expect(ArticleColType.fromString('text_icon'), ArticleColType.textIcon);
      expect(ArticleColType.fromString('big_blank_block'), ArticleColType.bigBlankBlock);
      expect(ArticleColType.fromString('big_big_blank_block'), ArticleColType.bigBigBlankBlock);
      expect(ArticleColType.fromString('header'), ArticleColType.header);
      expect(ArticleColType.fromString('footer'), ArticleColType.footer);
    });

    test('2. 栅格跨度 (spanCount) 严格对齐 Android ArticleColTypeEnum 规范', () {
      expect(ArticleColType.movie1.spanCount, 60);
      expect(ArticleColType.movie2.spanCount, 30);
      expect(ArticleColType.movie3.spanCount, 20);
      expect(ArticleColType.cardPic2.spanCount, 30);
      expect(ArticleColType.cardPic3.spanCount, 20);
      expect(ArticleColType.icon4.spanCount, 15);
      expect(ArticleColType.icon5.spanCount, 12);
      expect(ArticleColType.text1.spanCount, 60);
      expect(ArticleColType.text2.spanCount, 30);
      expect(ArticleColType.text3.spanCount, 20);
      expect(ArticleColType.text4.spanCount, 15);
      expect(ArticleColType.text5.spanCount, 12);
    });
  });

  group('ColTypeResolver 渲染与长按菜单触发测试', () {
    testWidgets('3. movie_1 全宽单行海报卡片正确渲染', (tester) async {
      final item = RuleItem(
        title: '流浪地球 2 巨幕大卡',
        desc: '4K 杜比全景声',
        img: 'https://test.com/poster.jpg',
        url: 'hiker://empty',
        colType: ArticleColType.movie1,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Builder(
                builder: (context) => ColTypeResolver.buildItemWidget(
                  context: context,
                  item: item,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('流浪地球 2 巨幕大卡'), findsOneWidget);
      expect(find.text('4K 杜比全景声'), findsOneWidget);
    });

    testWidgets('4. card_pic_2 与 card_pic_3 方块图片卡片正确渲染', (tester) async {
      final item2 = RuleItem(
        title: '双列方卡 A',
        desc: '子标题说明',
        img: 'https://test.com/sq2.jpg',
        url: 'hiker://empty',
        colType: ArticleColType.cardPic2,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 180,
                child: Builder(
                  builder: (context) => ColTypeResolver.buildItemWidget(
                    context: context,
                    item: item2,
                    onTap: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('双列方卡 A'), findsOneWidget);
      expect(find.text('子标题说明'), findsOneWidget);
    });

    testWidgets('5. avatar 头像卡片正确渲染', (tester) async {
      final avatarItem = RuleItem(
        title: '官方运营者',
        desc: '认证开发者',
        img: 'https://test.com/avatar.jpg',
        url: 'hiker://empty',
        colType: ArticleColType.avatar,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 120,
                child: Builder(
                  builder: (context) => ColTypeResolver.buildItemWidget(
                    context: context,
                    item: avatarItem,
                    onTap: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.text('官方运营者'), findsOneWidget);
      expect(find.text('认证开发者'), findsOneWidget);
    });

    testWidgets('6. 条目长按 (onLongPress) 能够被正确侦听与回调', (tester) async {
      bool longPressed = false;
      final movieItem = RuleItem(
        title: '长按电影条目',
        url: 'https://test.com/play.m3u8',
        img: 'https://test.com/poster.jpg',
        colType: ArticleColType.movie3,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 140,
                child: Builder(
                  builder: (context) => ColTypeResolver.buildItemWidget(
                    context: context,
                    item: movieItem,
                    onTap: () {},
                    onLongPress: (it) {
                      longPressed = true;
                    },
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.longPress(find.text('长按电影条目'));
      await tester.pump(const Duration(milliseconds: 600));

      expect(longPressed, isTrue);
    });
  });
}
