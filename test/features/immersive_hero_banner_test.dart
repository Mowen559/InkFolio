import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/adaptive_scaffold.dart';
import 'package:deepcloud_mobile/presentation/components/deep_cloud_title_bar.dart';
import 'package:deepcloud_mobile/presentation/components/filter_bar.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_banner_carousel.dart';
import 'package:deepcloud_mobile/presentation/components/immersive_hero_layout.dart';

void main() {
  group('ImmersiveHeroExtraction', () {
    test('提取首屏主频道 scroll_button 与 banner_carousel，自动剥离紧邻分割线并保留下方内容', () {
      final items = <RuleItem>[
        RuleItem(title: '首页', colType: ArticleColType.scrollButton, extra: {'selected': true}),
        RuleItem(title: '日漫', colType: ArticleColType.scrollButton),
        RuleItem(title: '国漫', colType: ArticleColType.scrollButton),
        RuleItem(
          title: '青春猪头少年',
          desc: '精彩剧场版简介',
          colType: ArticleColType.bannerCarousel,
          extra: {
            'slides': [
              {'title': '青春猪头少年', 'img': 'https://example.com/1.jpg', 'desc': '简介1'},
              {'title': '无职转生', 'img': 'https://example.com/2.jpg', 'desc': '简介2'},
            ],
          },
        ),
        RuleItem(title: '', colType: ArticleColType.line),
        RuleItem(title: '热门推荐', colType: ArticleColType.header),
        RuleItem(title: '番剧A', colType: ArticleColType.movie3, img: 'https://example.com/a.jpg'),
      ];

      final result = ImmersiveHeroExtraction.extract(items);

      expect(result.hasImmersiveHero, isTrue);
      expect(result.heroSlides.length, 2);
      expect(result.overlayNavItems.map((e) => e.label).toList(), ['首页', '日漫', '国漫']);
      expect(result.overlayNavItems.first.isSelected, isTrue);
      expect(result.remainingItems.length, 2);
      expect(result.remainingItems.first.title, '热门推荐');
    });

    test('连续单列大图自动融合为通顶巨幕轮播，且可回退使用外部 FilterOptions', () {
      final items = <RuleItem>[
        RuleItem(title: '轮播1', colType: ArticleColType.pic1, img: 'https://example.com/1.jpg'),
        RuleItem(title: '轮播2', colType: ArticleColType.pic1Card, img: 'https://example.com/2.jpg'),
        RuleItem(title: '番剧B', colType: ArticleColType.movie3, img: 'https://example.com/b.jpg'),
      ];
      const filters = [
        FilterOption(label: '首页', value: 'home'),
        FilterOption(label: '日漫', value: 'jp'),
      ];

      final result = ImmersiveHeroExtraction.extract(
        items,
        filterOptions: filters,
        selectedFilterValue: 'home',
      );

      expect(result.hasImmersiveHero, isTrue);
      expect(result.heroSlides.length, 2);
      expect(result.usedExternalFilters, isTrue);
      expect(result.overlayNavItems.map((e) => e.label).toList(), ['首页', '日漫']);
      expect(result.remainingItems.length, 1);
    });

    test('无首屏巨幕或遇到验证码时不激活通顶模式', () {
      final normalItems = <RuleItem>[
        RuleItem(title: '热门推荐', colType: ArticleColType.header),
        RuleItem(title: '番剧A', colType: ArticleColType.movie3, img: 'https://example.com/a.jpg'),
      ];
      expect(ImmersiveHeroExtraction.extract(normalItems).hasImmersiveHero, isFalse);

      final captchaItems = <RuleItem>[
        RuleItem(title: '请输入验证码', colType: ArticleColType.pic1, img: 'https://example.com/captcha.png'),
      ];
      expect(ImmersiveHeroExtraction.extract(captchaItems).hasImmersiveHero, isFalse);
    });
  });

  group('Immersive Hero Widget Rendering', () {
    testWidgets('宽屏巨幕渲染左侧悬浮纵排导航、播放正片按钮与右下角缩略图片名', (tester) async {
      ImmersiveNavItem? tappedNav;
      final hero = RuleItem(
        title: '青春猪头少年',
        desc: '剧场版剧情简介',
        colType: ArticleColType.bannerCarousel,
        extra: {
          'slides': [
            {'title': '青春猪头少年', 'img': '', 'desc': '剧场版剧情简介'},
            {'title': '黑色五叶草', 'img': '', 'desc': '魔法世界冒险'},
          ],
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1100,
              height: 680,
              child: HikerBannerCarousel(
                item: hero,
                immersiveMode: true,
                topSafePadding: 42,
                overlayNavItems: const [
                  ImmersiveNavItem(label: '首页', isSelected: true),
                  ImmersiveNavItem(label: '日漫', isSelected: false),
                  ImmersiveNavItem(label: '国漫', isSelected: false),
                ],
                onOverlayNavTap: (nav) => tappedNav = nav,
                onItemClick: (_) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('首页'), findsOneWidget);
      expect(find.text('日漫'), findsOneWidget);
      expect(find.text('播放正片'), findsOneWidget);
      expect(find.text('黑色五叶草'), findsOneWidget);

      await tester.tap(find.text('日漫'));
      await tester.pump();
      expect(tappedNav?.label, '日漫');
    });

    testWidgets('DeepCloudTitleBar 支持沉浸透明态与滚动恢复态平滑渲染', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                DeepCloudTitleBar(
                  showSearch: true,
                  immersiveOverlay: true,
                  isScrolledOverHero: false,
                  searchPlaceholder: '搜索影片、番剧、演员',
                ),
                DeepCloudTitleBar(
                  showSearch: true,
                  immersiveOverlay: true,
                  isScrolledOverHero: true,
                  searchPlaceholder: '搜索影片、番剧、演员',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('搜索影片、番剧、演员'), findsNWidgets(2));
    });

    testWidgets('方案 A：PC 与 TV 启用统一顶栏导航后移除左侧白柱，顶栏承载 主页/收藏/设置', (tester) async {
      addTearDown(() => DeviceProfile.overrideMode = FormFactorOverride.auto);
      int selected = 0;

      const destinations = [
        AdaptiveNavigationItem(icon: Icons.home_outlined, selectedIcon: Icons.home, label: '主页'),
        AdaptiveNavigationItem(icon: Icons.search_outlined, selectedIcon: Icons.search, label: '搜索'),
        AdaptiveNavigationItem(icon: Icons.video_library_outlined, selectedIcon: Icons.video_library, label: '收藏'),
        AdaptiveNavigationItem(icon: Icons.settings_outlined, selectedIcon: Icons.settings, label: '设置'),
      ];

      // 1. PC 桌面端验证 (Windows 主机下 auto 即为桌面形态)
      DeviceProfile.overrideMode = FormFactorOverride.auto;
      tester.view.physicalSize = const Size(1280, 760);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: AdaptiveScaffold(
            currentIndex: selected,
            useTopBarNavigation: true,
            extendBodyBehindTitleBar: true,
            showSearch: true,
            destinations: destinations,
            onNavigationChanged: (idx) => selected = idx,
            body: const Center(child: Text('Hero Body')),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(NavigationRail), findsNothing);
      expect(find.text('主页'), findsOneWidget);
      expect(find.text('收藏'), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);
      expect(find.text('搜索'), findsNothing); // 搜索框已承担搜索入口，避免重复

      await tester.tap(find.text('收藏'));
      await tester.pump();
      expect(selected, 2);

      // 2. TV 大屏验证（无左侧白柱且放行水平 SafeArea 无左右白边）
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: const MediaQueryData(
              size: Size(1280, 760),
              padding: EdgeInsets.symmetric(horizontal: 24, vertical: 16),
            ),
            child: AdaptiveScaffold(
              currentIndex: 0,
              useTopBarNavigation: true,
              extendBodyBehindTitleBar: true,
              showSearch: true,
              destinations: destinations,
              onNavigationChanged: (idx) => selected = idx,
              body: const Center(child: Text('TV Hero Body')),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(NavigationRail), findsNothing);
      expect(find.text('主页'), findsOneWidget);
      expect(find.text('收藏'), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);

      // 3. Pad 平板验证（同步取消左侧白柱，且绝不展示 PC 窗口按钮）
      DeviceProfile.overrideMode = FormFactorOverride.tablet;
      tester.view.physicalSize = const Size(820, 1180);
      await tester.pumpWidget(
        MaterialApp(
          home: AdaptiveScaffold(
            currentIndex: 0,
            useTopBarNavigation: true,
            extendBodyBehindTitleBar: true,
            showSearch: true,
            destinations: destinations,
            onNavigationChanged: (idx) => selected = idx,
            body: const Center(child: Text('Pad Hero Body')),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(NavigationRail), findsNothing);
      expect(find.text('主页'), findsOneWidget);
      expect(find.text('收藏'), findsOneWidget);
      expect(find.text('设置'), findsOneWidget);
      expect(find.byTooltip('最小化'), findsNothing);
      expect(find.byTooltip('关闭'), findsNothing);
    });
  });
}
