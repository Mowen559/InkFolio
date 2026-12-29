import 'package:deepcloud_mobile/core/market/community_plaza_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_minus_one_drawer.dart';
import 'package:deepcloud_mobile/presentation/pages/market/plaza_rule_detail_sheet.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_import_post_prompt.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const mockCard = PlazaRuleCard(
    id: 2001,
    ownerUserId: 77,
    ownerUsername: 'alice',
    visibility: 'PUBLIC',
    fileType: 'SHORT_TOKEN',
    category: 'video',
    title: '测试广场小程序',
    summary: '验证反馈不被遮挡',
    activeShareCode: 'TEST2001',
    shareUri: 'dccloud://TEST2001',
    authorPrice: 0,
    totalInkCost: 1,
    downloadCount: 3,
    likeCount: 2,
    commentCount: 0,
    followerCount: 5,
    likedByMe: false,
    followedByMe: false,
    unlockedByMe: false,
    staleWarning: false,
    staleDays: 0,
  );

  final mockRule = HikerRule(
    id: 'plaza_rule_1',
    title: '测试广场小程序',
    author: 'alice',
    group: '影视',
    url: 'hiker://empty',
  );

  testWidgets('HomeMinusOneDrawer 内嵌独立 ScaffoldMessenger，移动端 SnackBar 不再渲染到底层被遮挡', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final controller = AnimationController(
      vsync: const TestVSync(),
      duration: const Duration(milliseconds: 120),
    )..value = 1.0;
    addTearDown(controller.dispose);

    final rootMessengerKey = GlobalKey<ScaffoldMessengerState>();
    ScaffoldMessengerState? drawerMessenger;

    await tester.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: rootMessengerKey,
        home: Scaffold(
          body: Stack(
            fit: StackFit.expand,
            children: [
              const Center(child: Text('底层页面')),
              HomeMinusOneDrawer(
                animation: controller,
                controller: controller,
                panelWidth: HomeMinusOneDrawer.panelWidthFor(360),
                rules: [mockRule],
                currentRule: mockRule,
                onSelectRule: (_) {},
                onRefreshRules: () {},
                onOpenImport: () {},
                onClose: () {},
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 确认抽屉内部存在独立 ScaffoldMessenger，且与根 ScaffoldMessenger 不同
    final sidebarFinder = find.byKey(const ValueKey('sidebar_nav_history'));
    expect(sidebarFinder, findsOneWidget);
    final sidebarCtx = tester.element(sidebarFinder);
    drawerMessenger = ScaffoldMessenger.of(sidebarCtx);
    expect(drawerMessenger, isNot(same(rootMessengerKey.currentState)));

    // 在抽屉内调用导入成功提示弹窗（验证「立即打开」按钮存在且「不打开」后 SnackBar 落在抽屉层）
    final promptFuture = RuleImportPostPrompt.showAndMaybeOpen(
      context: sidebarCtx,
      importedRules: [mockRule],
      message: '导入成功「${mockRule.title}」',
      onOpenRule: (_) {},
    );
    await tester.pumpAndSettle();

    expect(find.text('小程序导入成功'), findsOneWidget);
    expect(find.text('立即打开'), findsOneWidget);
    expect(find.text('不打开'), findsOneWidget);

    await tester.tap(find.text('不打开'));
    await tester.pumpAndSettle();
    await promptFuture;

    // 回落 SnackBar 必须渲染在抽屉自身的 Scaffold 之上，而非底层根 Scaffold
    final snackFinder = find.byType(SnackBar);
    expect(snackFinder, findsOneWidget);
    expect(find.text('打开'), findsOneWidget);
    final snackMessenger = tester.state<ScaffoldMessengerState>(
      find.ancestor(of: snackFinder, matching: find.byType(ScaffoldMessenger)).first,
    );
    expect(snackMessenger, same(drawerMessenger));
    expect(snackMessenger, isNot(same(rootMessengerKey.currentState)));
  });

  testWidgets('PlazaRuleDetailSheet.show 内嵌独立 ScaffoldMessenger，提示不被底部抽屉遮挡', (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final rootMessengerKey = GlobalKey<ScaffoldMessengerState>();
    await tester.pumpWidget(
      MaterialApp(
        scaffoldMessengerKey: rootMessengerKey,
        home: Scaffold(
          body: Builder(
            builder: (ctx) => Center(
              child: FilledButton(
                onPressed: () => PlazaRuleDetailSheet.show(ctx, mockCard, () {}),
                child: const Text('打开详情'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开详情'));
    await tester.pumpAndSettle();

    final sheetCtx = tester.element(find.byType(PlazaRuleDetailSheet));
    final sheetMessenger = ScaffoldMessenger.of(sheetCtx);
    expect(sheetMessenger, isNot(same(rootMessengerKey.currentState)));

    sheetMessenger.showSnackBar(
      const SnackBar(content: Text('抽屉内可见提示')),
    );
    await tester.pumpAndSettle();

    final snackFinder = find.text('抽屉内可见提示');
    expect(snackFinder, findsOneWidget);
    final ownerMessenger = tester.state<ScaffoldMessengerState>(
      find.ancestor(of: snackFinder, matching: find.byType(ScaffoldMessenger)).first,
    );
    expect(ownerMessenger, same(sheetMessenger));
  });
}
