import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_curved_rule_picker.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_sidebar_secondary_pane.dart';
import 'package:deepcloud_mobile/presentation/components/sidebar_rule_actions_menu.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  HikerRule makeRule(String id, String title, {String group = '影视'}) => HikerRule(
        id: id,
        title: title,
        author: '作者',
        version: '1.0',
        group: group,
        url: 'https://example.com',
        type: 'home',
      );

  testWidgets('顶栏竖三点按钮原地弹出管理分组菜单且不跳转独立页', (tester) async {
    var refreshCount = 0;
    final rules = [makeRule('r1', '测试影视')];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 340,
            height: 600,
            child: HikerSidebarSecondaryPane(
              section: SidebarNavSection.apps,
              allRules: rules,
              filteredRules: rules,
              groupOptions: const [(id: '全部', label: '全部', count: 1)],
              selectedGroup: '全部',
              onSelectGroup: (_) {},
              groupName: (r) => r.group ?? '默认',
              currentRule: rules.first,
              onLaunchRule: (_) {},
              searchController: TextEditingController(),
              searchFocusNode: FocusNode(),
              pickerFocusNode: FocusNode(),
              searchQuery: '',
              onSearchChanged: (_) {},
              onClearSearch: () {},
              autofocus: false,
              onRefreshRules: () => refreshCount++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('sidebar_apps_manage_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('sidebar_apps_menu_manage_groups')), findsOneWidget);
    expect(find.text('管理分组'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sidebar_apps_menu_manage_groups')));
    await tester.pumpAndSettle();

    expect(find.text('管理小程序分组'), findsOneWidget);
    expect(refreshCount, 0);
  });

  testWidgets('卡片右侧竖三点菜单隔离启动事件并展示编辑/分享/功能/删除与功能二级面板', (tester) async {
    HikerRule? activated;
    final rule = makeRule('r1', '毒舌影院');
    final rules = [rule];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => SizedBox(
              width: 300,
              height: 400,
              child: HikerCurvedRulePicker(
                rules: rules,
                groupName: (r) => r.group ?? '默认',
                currentRule: rule,
                showHeader: false,
                onActivate: (r) => activated = r,
                onMoreAction: (r) => SidebarRuleActionsMenu.showCardActions(
                  context,
                  rule: r,
                  allRules: rules,
                  onRefreshRules: () {},
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 点击卡片右侧竖三点不应误触启动小程序
    await tester.tap(find.byKey(const ValueKey('sidebar_rule_more_r1')));
    await tester.pumpAndSettle();
    expect(activated, isNull);
    expect(find.byKey(const ValueKey('sidebar_rule_action_edit')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_rule_action_share')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_rule_action_features')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_rule_action_delete')), findsOneWidget);

    // 点击「功能」弹出包含规则引擎切换、秘密空间、分组调整的二级面板
    await tester.tap(find.byKey(const ValueKey('sidebar_rule_action_features')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sidebar_rule_feature_engine')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_rule_feature_secret')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_rule_feature_group')), findsOneWidget);
    expect(find.text('规则引擎切换'), findsOneWidget);
    expect(find.text('分组调整'), findsOneWidget);
  });

  testWidgets('顶栏竖三点进入批量管理支持单选、全选、取消全选且不误触启动', (tester) async {
    HikerRule? launched;
    final rules = [makeRule('r1', '毒舌影院'), makeRule('r2', '大米影院')];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 600,
            child: HikerSidebarSecondaryPane(
              section: SidebarNavSection.apps,
              allRules: rules,
              filteredRules: rules,
              groupOptions: const [(id: '全部', label: '全部', count: 2)],
              selectedGroup: '全部',
              onSelectGroup: (_) {},
              groupName: (r) => r.group ?? '默认',
              currentRule: rules.first,
              onLaunchRule: (r) => launched = r,
              searchController: TextEditingController(),
              searchFocusNode: FocusNode(),
              pickerFocusNode: FocusNode(),
              searchQuery: '',
              onSearchChanged: (_) {},
              onClearSearch: () {},
              autofocus: false,
              onRefreshRules: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('sidebar_apps_manage_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sidebar_apps_menu_batch_manage')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('sidebar_apps_menu_batch_manage')));
    await tester.pumpAndSettle();

    expect(find.text('已选 0 项'), findsOneWidget);
    expect(find.text('删除 (0)'), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_rule_more_r1')), findsNothing);

    await tester.tap(find.text('毒舌影院'));
    await tester.pumpAndSettle();
    expect(launched, isNull);
    expect(find.text('已选 1 项'), findsOneWidget);
    expect(find.text('删除 (1)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sidebar_batch_select_all_btn')));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 项'), findsOneWidget);
    expect(find.text('取消全选'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sidebar_batch_cancel_btn')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('sidebar_apps_manage_btn')), findsOneWidget);
    expect(find.byKey(const ValueKey('sidebar_rule_more_r1')), findsOneWidget);
  });
}
