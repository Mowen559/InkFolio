import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/deep_cloud_title_bar.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_minus_one_drawer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final mockRules = [
    HikerRule(id: '1', title: '毒舌电影', author: 'xiao', group: '影视', url: 'hiker://empty'),
    HikerRule(id: '2', title: '动漫共和国', author: 'DeepCloud', group: '未分组', url: 'hiker://empty'),
  ];

  testWidgets('验证负一屏抽屉 HomeMinusOneDrawer 层级高于顶栏搜索栏且展开时完整覆盖', (tester) async {
    final controller = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(milliseconds: 240),
    );

    bool closed = false;
    HikerRule? selectedRule;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              // 1. 底层：页面主内容与顶栏搜索条 (模拟 AdaptiveScaffold + DeepCloudTitleBar)
              Column(
                children: [
                  DeepCloudTitleBar(
                    showSearch: true,
                    searchPlaceholder: '在「毒舌电影」或全网搜索...',
                    onSearchTap: () {},
                  ),
                  const Expanded(
                    child: Center(
                      child: Text('主视口内容区'),
                    ),
                  ),
                ],
              ),
              // 2. 顶层：负一屏侧边抽屉 (必须在 Stack 顶层以绝对保证层级高于 TitleBar)
              HomeMinusOneDrawer(
                animation: controller,
                controller: controller,
                panelWidth: 300,
                rules: mockRules,
                currentRule: mockRules.first,
                onSelectRule: (rule) {
                  selectedRule = rule;
                },
                onRefreshRules: () {},
                onOpenImport: () {},
                onOpenDownloads: () {},
                onClose: () {
                  closed = true;
                },
              ),
            ],
          ),
        ),
      ),
    );

    // A. 初始收起态：抽屉未展开，找不到侧边栏内容
    expect(find.text('最近浏览'), findsNothing);
    expect(find.text('搜索小程序、作者或分组'), findsNothing);
    expect(find.text('在「毒舌电影」或全网搜索...'), findsOneWidget);

    // B. 动画推进到完全展开态：默认首位打开「最近浏览」，切换「小程序」后搜索框与列表渲染在最顶层
    controller.value = 1.0;
    await tester.pumpAndSettle();
    expect(find.text('最近浏览'), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('sidebar_nav_apps')));
    await tester.pumpAndSettle();
    expect(find.text('搜索小程序、作者或分组'), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_group_dropdown')), findsOneWidget);
    expect(find.text('毒舌电影'), findsOneWidget);
    expect(find.text('代码编译工作台 (IDE)'), findsNothing);

    // C. 验证抽屉层级优先拦截点击：点击遮罩层触发关闭
    final maskFinder = find.byKey(const ValueKey('home_minus_one_drawer_mask'));
    await tester.tap(maskFinder);
    expect(closed, isTrue);

    // D. 验证单击小程序直接启动选中项
    await tester.tap(find.text('动漫共和国'));
    await tester.pumpAndSettle();
    expect(selectedRule?.title, equals('动漫共和国'));
  });
}
