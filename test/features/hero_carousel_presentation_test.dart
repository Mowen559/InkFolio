import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_banner_carousel.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_hero_banner_card.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔规则 Hero 轮播与卡片展示组件增强套件 (移动端)', () {
    test('1. ArticleColType 规范：banner_carousel 与 banner 正确归一化为 ArticleColType.bannerCarousel', () {
      expect(ArticleColType.fromString('banner_carousel'), ArticleColType.bannerCarousel);
      expect(ArticleColType.fromString('banner'), ArticleColType.bannerCarousel);
      expect(ArticleColType.bannerCarousel.code, 'banner_carousel');
      expect(ArticleColType.bannerCarousel.spanCount, 60);
    });

    test('2. HikerImageUrl.promoteToUltraHd 超清母版提纯算法校验', () {
      // 豆瓣电影海报
      expect(
        HikerImageUrl.promoteToUltraHd('https://img1.doubanio.com/view/photo/s_ratio_poster/public/p123.jpg'),
        'https://img1.doubanio.com/view/photo/l_ratio_poster/public/p123.jpg',
      );
      // 哔哩哔哩封面剥离缩略图裁剪参数
      expect(
        HikerImageUrl.promoteToUltraHd('https://i0.hdslb.com/bfs/archive/abc.jpg@320w_200h.webp'),
        'https://i0.hdslb.com/bfs/archive/abc.jpg',
      );
      // 微博图床
      expect(
        HikerImageUrl.promoteToUltraHd('https://wx1.sinaimg.cn/thumb150/abc.jpg'),
        'https://wx1.sinaimg.cn/large/abc.jpg',
      );
      // 影视 CMS 缩略图提纯
      expect(
        HikerImageUrl.promoteToUltraHd('https://example.com/vod/2026/cover_thumb.jpg'),
        'https://example.com/vod/2026/cover.jpg',
      );
    });

    testWidgets('3. HikerBannerCarousel 电影级大舞台排版与主副标题拆分渲染', (tester) async {
      final bannerItem = RuleItem(
        title: '走马上任 / Officer On Duty',
        desc: '民国传奇悬疑巨作，全员演技在线，剧情扣人心弦。',
        img: 'https://images.unsplash.com/photo-1536440136628-849c177e76a1',
        colType: ArticleColType.bannerCarousel,
        extra: {
          'slides': [
            {
              'title': '走马上任 / Officer On Duty',
              'desc': '民国传奇悬疑巨作',
              'img': 'https://images.unsplash.com/photo-1536440136628-849c177e76a1',
            },
            {
              'title': '折月亮',
              'desc': '古装唯美爱恨情仇',
              'img': 'https://images.unsplash.com/photo-1518709268805-4e9042af9f23',
            },
          ],
        },
      );

      RuleItem? clickedItem;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HikerBannerCarousel(
              item: bannerItem,
              onItemClick: (it) => clickedItem = it,
            ),
          ),
        ),
      );

      // 验证大标题与副标渲染
      expect(find.textContaining('走马上任'), findsWidgets);
      expect(find.textContaining('Officer On Duty'), findsOneWidget);
      expect(find.textContaining('民国传奇悬疑巨作'), findsOneWidget);
      expect(find.text('立即播放'), findsOneWidget);

      // 点击播放按钮触发点击回调
      await tester.tap(find.text('立即播放'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(clickedItem, isNotNull);
      expect(clickedItem!.title, contains('走马上任'));
    });

    testWidgets('4. HikerHeroBannerCard 单列焦点海报大舞台渲染', (tester) async {
      final heroItem = RuleItem(
        title: '诛仙第四季 / Jade Dynasty S4',
        desc: '张小凡入魔归来，天地风云变幻',
        img: 'https://images.unsplash.com/photo-1579546929518-9e396f3cc809',
        colType: ArticleColType.pic1Card,
        extra: {
          'remarks': '1080P 臻彩',
        },
      );

      bool tapped = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: HikerHeroBannerCard(
              item: heroItem,
              onTap: () => tapped = true,
            ),
          ),
        ),
      );

      expect(find.textContaining('诛仙第四季'), findsWidgets);
      expect(find.text('1080P 臻彩'), findsOneWidget);
      expect(find.text('查看详情'), findsOneWidget);

      await tester.tap(find.text('查看详情'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tapped, isTrue);
    });

    testWidgets('5. ColTypeResolver 智能海报流体融合 (Multi-Poster Carousel Fusion)', (tester) async {
      // 模拟首页连续返回 3 个单列 pic_1_card 大图推荐位
      final rawItems = [
        RuleItem(
          title: '推荐 1',
          img: 'https://images.unsplash.com/photo-1',
          colType: ArticleColType.pic1Card,
        ),
        RuleItem(
          title: '推荐 2',
          img: 'https://images.unsplash.com/photo-2',
          colType: ArticleColType.pic1Card,
        ),
        RuleItem(
          title: '推荐 3',
          img: 'https://images.unsplash.com/photo-3',
          colType: ArticleColType.pic1Card,
        ),
        RuleItem(
          title: '普通影视卡片 1',
          img: 'https://images.unsplash.com/photo-4',
          colType: ArticleColType.movie3,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                final tiles = ColTypeResolver.buildFlowTiles(
                  context: context,
                  items: rawItems,
                  onItemTap: (_) {},
                  availableWidth: 1000,
                );
                return StaggeredGrid.count(
                  crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                  children: tiles,
                );
              },
            ),
          ),
        ),
      );

      // pic_1_card 是卡片型条目，不再被自动聚合成轮播（一个A 点播列表曾被误合成 1 个轮播）
      expect(find.byType(HikerBannerCarousel), findsNothing);
      expect(find.byType(HikerHeroBannerCard), findsNWidgets(3));
    });
  });
}
