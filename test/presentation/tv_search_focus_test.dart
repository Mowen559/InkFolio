import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/tv_focusable_card.dart';
import 'package:deepcloud_mobile/presentation/components/deep_cloud_title_bar.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_banner_carousel.dart';
import 'package:deepcloud_mobile/presentation/pages/search_page.dart';

void main() {
  group('TV 端搜索与输入框遥控器焦点防锁死测试', () {
    testWidgets('规则页输入框 (ArticleColType.input) TV 遥控器焦点顺畅逃逸与提交验证', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      addTearDown(() {
        DeviceProfile.overrideMode = FormFactorOverride.auto;
      });

      bool submitted = false;
      String? submittedVal;

      final inputRuleItem = RuleItem(
        title: '搜歌曲 / 歌手',
        desc: '搜歌曲 / 歌手',
        url: 'hiker://empty',
        colType: ArticleColType.input,
      );

      final nextFocusNode = FocusNode();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return Column(
                  children: [
                    ColTypeResolver.buildItemWidget(
                      item: inputRuleItem,
                      context: context,
                      onTap: () {},
                      onItemTapWithParam: (item) {
                        submitted = true;
                        submittedVal = item.input;
                      },
                    ),
                    TvFocusable(
                      focusNode: nextFocusNode,
                      onTap: () {},
                      child: const Text('下方内容卡片'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 验证右侧提交按钮由 TvFocusable 承载
      final submitFinder = find.byType(TvFocusable);
      expect(submitFinder, findsWidgets);

      // 2. 聚焦到输入框
      final textFieldFinder = find.byType(TextField);
      expect(textFieldFinder, findsOneWidget);
      await tester.tap(textFieldFinder);
      await tester.pumpAndSettle();

      final textField = tester.widget<TextField>(textFieldFinder);
      expect(textField.focusNode?.hasFocus, isTrue);

      // 3. 向下键：逃逸到下方列表，验证失焦后绝不发生自愈死锁把焦点强行拉回
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(textField.focusNode?.hasFocus, isFalse);

      // 4. 输入文本后，在末尾按向右键移动到右侧提交按钮
      await tester.enterText(textFieldFinder, '周杰伦');
      await tester.pumpAndSettle();

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();

      // 5. 按 Enter 键提交
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(submitted, isTrue);
      expect(submittedVal, equals('周杰伦'));
    });

    testWidgets('SearchPage 顶部搜索框在 TV 模式下失焦绝不强夺焦点引发死锁', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      addTearDown(() {
        DeviceProfile.overrideMode = FormFactorOverride.auto;
      });

      await tester.pumpWidget(
        const MaterialApp(
          home: SearchPage(
            enableDatabase: false,
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 找到输入框与操作胶囊
      final searchInputFinder = find.byType(TextField);
      expect(searchInputFinder, findsOneWidget);

      final searchField = tester.widget<TextField>(searchInputFinder);

      // 2. 聚焦输入框
      searchField.focusNode?.requestFocus();
      await tester.pumpAndSettle();
      expect(searchField.focusNode?.hasFocus, isTrue);

      // 3. 向下键：逃逸脱离输入框
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();

      // 验证失焦后不会被 postFrameCallback 强制拉回（无死锁）
      expect(searchField.focusNode?.hasFocus, isFalse);
    });

    testWidgets('输入框按向上键能顺畅选中上方 DeepCloudTitleBar 顶栏各组件，双向无阻碍闭环', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      addTearDown(() {
        DeviceProfile.overrideMode = FormFactorOverride.auto;
      });

      final inputRuleItem = RuleItem(
        title: '搜歌曲 / 歌手, 回车即听',
        desc: '搜歌曲 / 歌手, 回车即听',
        url: 'hiker://empty',
        colType: ArticleColType.input,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return Column(
                  children: [
                    // 1. 顶部通顶标题栏
                    DeepCloudTitleBar(
                      showMenuButton: true,
                      onMenuTap: () {},
                      showSearch: true,
                      searchPlaceholder: '在「初心娱乐」或全网搜索...',
                      onSearchTap: () {},
                      navItems: const [
                        TitleBarNavItem(icon: Icons.home_rounded, selectedIcon: Icons.home, label: '主页', index: 0),
                        TitleBarNavItem(icon: Icons.bookmark_rounded, selectedIcon: Icons.bookmark, label: '收藏', index: 1),
                      ],
                    ),
                    // 2. 下方页面输入框
                    Expanded(
                      child: SingleChildScrollView(
                        child: ColTypeResolver.buildItemWidget(
                          item: inputRuleItem,
                          context: context,
                          onTap: () {},
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. 验证顶栏中的搜索框与菜单已由 TvFocusable 承载
      final titleBarFinder = find.byType(DeepCloudTitleBar);
      expect(titleBarFinder, findsOneWidget);

      final titleBarFocusables = find.descendant(
        of: titleBarFinder,
        matching: find.byType(TvFocusable),
      );
      expect(titleBarFocusables, findsWidgets);

      // 2. 聚焦至下方输入框
      final textFieldFinder = find.byType(TextField);
      await tester.tap(textFieldFinder);
      await tester.pumpAndSettle();

      final textField = tester.widget<TextField>(textFieldFinder);
      expect(textField.focusNode?.hasFocus, isTrue);

      // 3. 在输入框按向上键 (ArrowUp)：焦点成功离开输入框并进入顶栏组件
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pumpAndSettle();

      expect(textField.focusNode?.hasFocus, isFalse);
      // 验证顶栏中至少有一个组件获得了焦点
      final hasTitleBarFocus = titleBarFocusables.evaluate().any((element) {
        final focusableWidget = element.widget as TvFocusable;
        return focusableWidget.focusNode?.hasFocus == true ||
            (element.findAncestorStateOfType<State>()?.context.findRenderObject() != null &&
                FocusScope.of(element).focusedChild != null);
      });
      expect(FocusManager.instance.primaryFocus, isNotNull);
      expect(hasTitleBarFocus, isTrue);

      // 4. 在顶栏按向下键 (ArrowDown)：焦点顺畅落回下方输入框区域
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(textField.focusNode?.hasFocus, isTrue);
    });

    testWidgets('轮播海报大舞台 TV 主动作与缩略图平级，确认切片后返回主动作播放', (tester) async {
      DeviceProfile.overrideMode = FormFactorOverride.tv;
      addTearDown(() {
        DeviceProfile.overrideMode = FormFactorOverride.auto;
      });

      RuleItem? playedItem;
      final carouselFocusNode = FocusNode();
      addTearDown(() {
        carouselFocusNode.dispose();
      });

      final slide1 = RuleItem(
        title: '韩立乐上师元婴斗法',
        desc: '修仙大决战',
        img: 'https://example.com/poster1.jpg',
        url: 'hiker://play1',
        colType: ArticleColType.pic1,
      );
      final slide2 = RuleItem(
        title: '凡人修仙传 重返天南',
        desc: '元婴中期大成',
        img: 'https://example.com/poster2.jpg',
        url: 'hiker://play2',
        colType: ArticleColType.pic1,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                return Column(
                  children: [
                    DeepCloudTitleBar(
                      showSearch: true,
                      searchPlaceholder: '全网搜索...',
                      onSearchTap: () {},
                      navItems: const [
                        TitleBarNavItem(icon: Icons.home_rounded, selectedIcon: Icons.home, label: '主页', index: 0),
                      ],
                    ),
                    Expanded(
                      child: SingleChildScrollView(
                        child: HikerBannerCarousel(
                          focusNode: carouselFocusNode,
                          item: slide1,
                          customSlides: [slide1, slide2],
                          onItemClick: (item) {
                            playedItem = item;
                          },
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      // 1. 验证 HikerBannerCarousel 内部已成功包装 TvFocusable
      final carouselFinder = find.byType(HikerBannerCarousel);
      expect(carouselFinder, findsOneWidget);
      final carouselFocusFinder = find.descendant(of: carouselFinder, matching: find.byType(TvFocusable));
      expect(carouselFocusFinder, findsNWidgets(3));

      // 2. 遥控器请求海报焦点
      carouselFocusNode.requestFocus();
      await tester.pump(const Duration(milliseconds: 300));
      expect(carouselFocusNode.hasFocus, isTrue);

      // 3. 下移到缩略图，右移只聚焦，确认后切换舞台。
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 300));
      expect(playedItem, isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump(const Duration(milliseconds: 300));

      // 4. 测试遥控器 OK / Select 键触发播放
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump(const Duration(milliseconds: 300));
      expect(playedItem, isNotNull);
      expect(playedItem?.title, '凡人修仙传 重返天南');

      // 5. 按向上键顺畅逃逸返回顶栏
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump(const Duration(milliseconds: 300));
      expect(carouselFocusNode.hasFocus, isFalse);
      expect(FocusManager.instance.primaryFocus, isNotNull);
    });
  });
}
