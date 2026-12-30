import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/core/router/hiker_action.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔视界桌面端同构主视口页面转发与栈帧流转测试 (In-Viewport Forwarding Suite)', () {
    test('1. PageFrame 栈帧完整继承与拷贝能力', () {
      final rule = HikerRule(id: '1', title: '鱼安影视', url: 'hiker://empty');
      final frame1 = PageFrame(
        sessionId: 'home_1',
        rule: rule,
        entry: 'home',
        targetUrl: 'https://example.com/home',
        pageTitle: '鱼安影视',
        items: [
          RuleItem(title: '嫁金钗', url: 'https://example.com/detail/1', desc: '全30集', colType: ArticleColType.movie3),
        ],
        selectedCategory: '推荐',
        scrollOffset: 120.5,
      );

      expect(frame1.entry, equals('home'));
      expect(frame1.items.length, equals(1));
      expect(frame1.scrollOffset, equals(120.5));

      // 栈帧前进到详情页
      final frame2 = frame1.copyWith(
        sessionId: 'detail_2',
        entry: 'detail',
        targetUrl: 'https://example.com/detail/1',
        pageTitle: '嫁金钗',
        items: [
          RuleItem(title: '第 1 集', url: 'https://example.com/play/1', colType: ArticleColType.flexButton),
        ],
      );

      expect(frame2.entry, equals('detail'));
      expect(frame2.pageTitle, equals('嫁金钗'));
      expect(frame2.items.first.title, equals('第 1 集'));
    });

    testWidgets('2. HikerActionDispatcher 优先触发宿主主视口原地转发 (onForwardSubpage & onForwardDetail)', (tester) async {
      final rule = HikerRule(
        id: '2',
        title: '鱼安影视',
        url: 'hiker://empty',
        detailFindRule: 'js:setResult([{title:"正片", url:"http://play"}])',
      );

      bool forwardedSubpage = false;
      String forwardedSubpagePath = '';
      bool forwardedDetail = false;
      String forwardedDetailUrl = '';

      final subpageItem = RuleItem(
        title: '动态分类',
        url: 'hiker://page/dtfl?type=movie',
        colType: ArticleColType.scrollButton,
      );

      final movieItem = RuleItem(
        title: '嫁金钗',
        url: 'https://example.com/voddetail/123.html',
        desc: '全30集',
        colType: ArticleColType.movie3,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) {
              return Scaffold(
                body: ElevatedButton(
                  onPressed: () async {
                    // A. 子页面转发拦截
                    await HikerActionDispatcher.dispatchClick(
                      context: ctx,
                      item: subpageItem,
                      rule: rule,
                      onVarChanged: (_, __) {},
                      onRefresh: () {},
                      onPlayVideo: (_, __) {},
                      onForwardSubpage: (it, path, targetUrl, {inlineRule}) async {
                        forwardedSubpage = true;
                        forwardedSubpagePath = path;
                      },
                    );

                    // B. 影视详情页原地转发拦截
                    await HikerActionDispatcher.dispatchClick(
                      context: ctx,
                      item: movieItem,
                      rule: rule,
                      onVarChanged: (_, __) {},
                      onRefresh: () {},
                      onPlayVideo: (_, __) {},
                      onForwardDetail: (it, targetUrl, {inlineRule}) async {
                        forwardedDetail = true;
                        forwardedDetailUrl = targetUrl;
                      },
                    );
                  },
                  child: const Text('触发测试'),
                ),
              );
            },
          ),
        ),
      );

      await tester.tap(find.text('触发测试'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(forwardedSubpage, isTrue);
      expect(forwardedSubpagePath, equals('dtfl'));
      expect(forwardedDetail, isTrue);
      expect(forwardedDetailUrl, contains('voddetail/123.html'));
    });
  });

  group('手风琴折叠规则侧边栏与渲染组件视觉对齐测试 (Accordion Sidebar & Visual Alignment)', () {
    testWidgets('3. HikerAccordionSidebar 自动根据 group 聚类，且展示单字彩色头像与计数', (tester) async {
      final testRules = [
        HikerRule(id: '1', title: '聚合影站', group: '#', type: 'deep_app', author: '0°CAI', url: 'hiker://empty'),
        HikerRule(id: '2', title: '桃子影院', group: '#', type: 'deep_app', author: '桃子', url: 'hiker://empty'),
        HikerRule(id: '3', title: '奇妙工具箱', group: '推荐', type: 'deep_app', author: '小糯米', url: 'hiker://empty'),
        HikerRule(id: '4', title: '声阅APP', group: '音频', type: 'deep_app', author: '菜大神', url: 'hiker://empty'),
        HikerRule(id: '5', title: '北斗影视', group: '影视', type: 'deep_app', author: '0°CAI', url: 'hiker://empty'),
        HikerRule(id: '6', title: '鱼安影视', group: '未分组', type: 'deep_app', author: '鱼安', url: 'hiker://empty'),
      ];

      HikerRule? selectedRule;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 560,
              height: 640,
              child: HikerAccordionSidebar(
                rules: testRules,
                currentRule: testRules.last,
                onSelectRule: (r) => selectedRule = r,
                onRefreshRules: () {},
                onOpenImport: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // 验证极简双栏第一栏核心功能入口与规则计数
      expect(find.text('最近'), findsWidgets);
      expect(find.text('应用'), findsOneWidget);
      expect(find.text('6'), findsOneWidget);
      expect(find.text('缓存'), findsOneWidget);

      // 切换至「应用」页签，验证第二栏展示全部规则及单字头像/标题
      await tester.tap(find.text('应用'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('全部'), findsWidgets);
      expect(find.text('聚合影站'), findsOneWidget);
      expect(find.text('鱼安影视'), findsOneWidget);

      // 点击切换规则
      await tester.tap(find.text('聚合影站'));
      expect(selectedRule?.title, equals('聚合影站'));
    });

    testWidgets('4. ColTypeResolver 海报卡片渐变蒙层角标 (全30集) 与翡翠绿 Accent Bar (▌推荐) 渲染断言', (tester) async {
      final items = [
        RuleItem(
          title: '▌推荐',
          url: 'hiker://empty',
          colType: ArticleColType.text1,
        ),
        RuleItem(
          title: '✓ 推荐',
          url: 'hiker://page/fypage?c=hot',
          colType: ArticleColType.scrollButton,
        ),
        RuleItem(
          title: '电影',
          url: 'hiker://page/fypage?c=movie',
          colType: ArticleColType.scrollButton,
        ),
        RuleItem(
          title: '嫁金钗',
          desc: '全30集',
          img: 'https://images.unsplash.com/photo-1536440136628-849c177e76a1',
          url: 'https://example.com/detail/1',
          colType: ArticleColType.movie3,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF10B981)), // 翡翠绿主题色
          ),
          home: Builder(
            builder: (ctx) {
              return Scaffold(
                body: SingleChildScrollView(
                  child: StaggeredGrid.count(
                    crossAxisCount: 60,
                    children: ColTypeResolver.buildFlowTiles(
                      context: ctx,
                      items: items,
                      onItemTap: (_) {},
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      );

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 1. 断言分栏小标题去除了生硬的 ▌ 符号并以精致主标题呈现
      expect(find.text('推荐'), findsWidgets);

      // 2. 断言分类胶囊栏渲染了带对勾的激活胶囊
      expect(find.byIcon(Icons.check_rounded), findsOneWidget);

      // 3. 断言海报卡片上正确渲染了居中的更新集数角标 (全30集) 与正下方的居中标题 (嫁金钗)
      expect(find.text('全30集'), findsOneWidget);
      expect(find.text('嫁金钗'), findsOneWidget);
    });
  });
}
