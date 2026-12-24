import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/components/sidebar_apps_tabbed_pane.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/rule_repo_settings_tile.dart';
import 'package:deepcloud_mobile/presentation/toolkits/capability_registry_tabbed_pane.dart';

void main() {
  testWidgets('SidebarAppsTabbedPane switches between installed and market tabs', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SidebarAppsTabbedPane(
            installedChild: const Text('installed_apps_view'),
            onRefreshRules: () {},
          ),
        ),
      ),
    );
    expect(find.text('installed_apps_view'), findsOneWidget);
    expect(find.byKey(const ValueKey('apps_mode_tabs')), findsOneWidget);
    expect(find.byKey(const ValueKey('apps_header_import_btn')), findsOneWidget);

    await tester.tap(find.text('获取更多'));
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('installed_apps_view'), findsNothing);
    expect(find.byKey(const ValueKey('market_category_dropdown')), findsOneWidget);
    // 内嵌拆分模式下不重复展示「规则仓库」标题栏
    expect(find.text('规则仓库'), findsNothing);

    // 点击顶部 + 号弹出与侧边栏一致的 UnifiedImportSheet
    await tester.tap(find.byKey(const ValueKey('apps_header_import_btn')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    expect(find.byType(BottomSheet), findsOneWidget);
  });

  testWidgets('CapabilityRegistryTabbedPane switches between installed and repo tabs', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CapabilityRegistryTabbedPane(
            allRawRules: const [],
            onRefreshRules: () {},
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('capabilities_mode_tabs')), findsOneWidget);
    expect(find.text('暂无已注册的能力底座'), findsOneWidget);

    await tester.tap(find.text('仓库获取'));
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.byKey(const ValueKey('market_category_dropdown')), findsOneWidget);
    expect(find.text('规则仓库'), findsNothing);
  });

  testWidgets('RuleRepoSettingsPage renders cleanup policy and check updates controls', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: RuleRepoSettingsPage()));
    await tester.pump(const Duration(milliseconds: 120));
    expect(find.text('规则仓库'), findsOneWidget);
    expect(find.text('替换旧规则清理策略'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);
  });
}
