import 'dart:convert';
import 'package:deepcloud_mobile/core/market/market_rule_item.dart';
import 'package:deepcloud_mobile/core/toolkits/capability_base_registry.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/components/sidebar_apps_tabbed_pane.dart';
import 'package:deepcloud_mobile/presentation/toolkits/capability_base_source_badge.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    CapabilityBaseRegistry.instance.resetForTesting();
    CapabilityBaseRegistry.instance.bindPersistenceForTesting(
      read: (_) async => null,
      write: (_, __) async {},
    );
  });
  tearDown(() => CapabilityBaseRegistry.instance.resetForTesting());

  test('仅声明 sidebar.panel 的 deep_app 不再被自动判定为隐藏能力底座', () {
    final rule = HikerRule(
      id: 'tool:demo-sidebar-app',
      title: '演示侧栏应用',
      url: 'deepapp://demo-sidebar-app',
      type: 'deep_app',
      sourceJson: jsonEncode({
        'dslVersion': 2,
        'app': {'id': 'demo-sidebar-app', 'name': '演示侧栏应用'},
        'contributes': {
          'slots': [
            {'slot': 'sidebar.panel', 'entryPage': 'home', 'label': '演示'},
          ],
        },
      }),
    );
    expect(CapabilityBaseRegistry.instance.isHiddenCapabilityRule(rule), isFalse);
  });

  testWidgets('未开开发者模式下：纯能力底座严格隔离隐藏，双重身份应用(hiddenInLauncher:false)保留可见', (tester) async {
    final pureBase = HikerRule(
      id: 'deepapp_toolkit-tmdb-scraper',
      title: 'TMDB 刮削底座',
      url: 'deepapp://toolkit-tmdb-scraper',
      type: 'deep_app',
      sourceJson: jsonEncode({
        'dslVersion': 2,
        'capabilityBase': true,
        'app': {'id': 'toolkit-tmdb-scraper', 'name': 'TMDB 刮削底座'},
      }),
    );
    final dualRoleBrowser = HikerRule(
      id: 'deepapp_browser-workbench-v3',
      title: '墨海浏览器',
      url: 'deepapp://browser-workbench-v3',
      type: 'deep_app',
      sourceJson: jsonEncode({
        'dslVersion': 2,
        'capabilityBase': true,
        'app': {
          'id': 'browser-workbench-v3',
          'name': '墨海浏览器',
          'hiddenInLauncher': false,
        },
      }),
    );

    await CapabilityBaseRegistry.instance.registerRule(
      pureBase,
      extraRoles: const ['metadata-provider'],
      source: 'market',
    );
    await CapabilityBaseRegistry.instance.registerRule(
      dualRoleBrowser,
      extraRoles: const ['browser-provider'],
      source: 'market',
    );

    expect(CapabilityBaseRegistry.instance.isHiddenCapabilityRule(pureBase), isTrue);
    expect(CapabilityBaseRegistry.instance.isHiddenCapabilityRule(dualRoleBrowser), isFalse);

    // 能力底座管理快照仍保留双重身份应用供开发者启停与角色管理
    final snaps = CapabilityBaseRegistry.instance.buildSnapshots([pureBase, dualRoleBrowser]);
    expect(snaps.map((s) => s.title), containsAll(['TMDB 刮削底座', '墨海浏览器']));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 560,
            height: 760,
            child: HikerAccordionSidebar(
              rules: [pureBase, dualRoleBrowser],
              currentRule: null,
              onSelectRule: (_) {},
              onRefreshRules: () {},
              onOpenImport: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 非开发者模式下「能力底座」入口继续隐藏
    expect(find.byKey(const ValueKey('sidebar_nav_capabilities')), findsNothing);

    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(find.text('TMDB 刮削底座'), findsNothing);
    expect(find.text('墨海浏览器'), findsOneWidget);

    final tabbed = tester.widget<SidebarAppsTabbedPane>(find.byType(SidebarAppsTabbedPane));
    expect(tabbed.showAllMarketRules, isFalse);
  });

  test('MarketRuleItem.isVisibleInAppsMarket 隔离纯底座并保留双重身份应用', () {
    final pureItem = MarketRuleItem.fromJson({
      'id': 'tool:toolkit-tmdb-scraper',
      'title': 'TMDB',
      'category': 'capability',
      'capabilityBase': true,
    });
    final dualItem = MarketRuleItem.fromJson({
      'id': 'tool:browser-workbench-v3',
      'title': '墨海浏览器',
      'category': 'capability',
      'capabilityBase': true,
      'hiddenInLauncher': false,
    });
    expect(pureItem.isVisibleInAppsMarket, isFalse);
    expect(dualItem.isVisibleInAppsMarket, isTrue);
  });

  test('非声明应用移回后写入墓碑，跨端同步不得复活', () async {
    final regularApp = HikerRule(
      id: 'video:dmghk',
      title: '动漫共和国',
      url: 'hiker://empty',
    );
    final reg = CapabilityBaseRegistry.instance;
    await reg.registerRule(regularApp, source: 'manual');
    expect(reg.isHiddenCapabilityRule(regularApp), isTrue);

    await reg.unregisterToMiniApp(regularApp);
    expect(reg.isHiddenCapabilityRule(regularApp), isFalse);
    expect(reg.unhiddenKeys, contains('dmghk'));

    await reg.upsertEntryFromSync(const CapabilityBaseEntry(
      key: 'dmghk',
      ruleId: 'video:dmghk',
      appId: 'hiker:video:dmghk',
      title: '动漫共和国',
      source: 'sync',
      registeredAtMs: 9999999999,
    ));
    expect(reg.isHiddenCapabilityRule(regularApp), isFalse);
    expect(reg.buildSnapshots([regularApp]), isEmpty);
  });

  testWidgets('CapabilityBaseSourceBadge 清晰标记非声明底座来源', (tester) async {
    final regularApp = HikerRule(id: 'video:dmghk', title: '动漫共和国', url: 'hiker://empty');
    final snap = CapabilityBaseSnapshot(
      key: 'dmghk',
      ruleId: 'video:dmghk',
      appId: 'hiker:video:dmghk',
      title: '动漫共和国',
      version: '10',
      description: '',
      roles: const ['searchable-source'],
      exportedPipelines: const [],
      enabled: true,
      hasUiPages: true,
      source: 'manual',
      rule: regularApp,
    );
    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: CapabilityBaseSourceBadge(snap: snap))),
    );
    expect(find.text('手动·非声明'), findsOneWidget);
  });
}
