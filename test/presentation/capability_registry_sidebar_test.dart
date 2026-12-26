import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/hiker_adapter.dart';
import 'package:deepcloud_mobile/core/market/market_rule_item.dart';
import 'package:deepcloud_mobile/core/toolkits/capability_base_registry.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/components/market_onboarding_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/market/market_capability_tags.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    CapabilityBaseRegistry.instance.resetForTesting();
    ContributionRegistry.instance.resetAllForTest();
  });

  test('MarketRuleItem 正确识别 capability 分类并纳入引导顺序', () {
    final item = MarketRuleItem.fromJson({
      'id': 'tool:toolkit-netdisk-resolver',
      'title': '网盘挂载与直链解析',
      'author': 'DeepCloud',
      'version': '3',
      'category': 'capability',
      'capabilityBase': true,
      'roles': ['stream-resolver', 'metadata-provider'],
      'ruleUrl': 'https://example.com/rule.json',
    });

    expect(item.category, '能力底座');
    expect(item.isCapabilityBase, isTrue);

    final steps = MarketOnboardingDialog.buildCategorySteps([item]);
    expect(steps.map((s) => s.label), contains('能力底座'));
  });

  testWidgets('MarketCapabilityTags 展示中文能力标签与能力底座标记', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: MarketCapabilityTags(
            roles: ['stream-resolver', 'metadata-provider'],
            isCapabilityBase: true,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('能力底座'), findsOneWidget);
    expect(find.text('网盘与直链解析服务'), findsOneWidget);
    expect(find.text('影视元数据刮削'), findsOneWidget);
  });

  testWidgets('侧边栏「能力底座」支持查看提供能力、动态纳管本地规则、启停开关、编辑角色与移回小程序', (tester) async {
    final memStore = <String, String>{};
    CapabilityBaseRegistry.instance.bindPersistenceForTesting(
      read: (k) async => memStore[k],
      write: (k, v) async => memStore[k] = v,
    );
    await tester.binding.setSurfaceSize(const Size(360, 812));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final declaredBaseJson = jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {
        'id': 'cap-env-probe',
        'name': '运行环境底座',
        'version': 2,
        'entryPage': 'home',
        'capabilityBase': true,
        'description': '提供环境检测能力',
      },
      'roles': ['system-utility'],
      'exports': {
        'pipelines': {
          'probeAll': {'description': '检测 Python/Node 运行环境'},
        },
      },
      'pages': {
        'home': {
          'title': '环境检测',
          'root': {'id': 'r', 'type': 'Section', 'children': []},
        },
      },
    });
    ContributionRegistry.instance.registerDeepApp(
      DeepAppPackage.fromJson(jsonDecode(declaredBaseJson) as Map<String, dynamic>),
    );

    final declaredBaseRule = HikerRule(
      id: 'tool:cap-env-probe',
      title: '运行环境底座',
      group: '工具',
      type: 'deep_app',
      url: 'deepapp://cap-env-probe',
      sourceJson: declaredBaseJson,
    );
    final normalMiniApp = HikerRule(
      id: 'app_cinema',
      title: '普通影视小程序',
      group: '影视',
      type: 'deep_app',
      url: 'https://example.com',
    );
    final toRegisterRule = HikerRule(
      id: 'tool_local_helper',
      title: '本地工具插件',
      group: '工具',
      type: 'deep_app',
      url: 'https://example.com/helper',
    );

    var refreshCount = 0;
    HikerRule? openedRule;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HikerAccordionSidebar(
            rules: [declaredBaseRule, normalMiniApp, toRegisterRule],
            currentRule: null,
            onSelectRule: (r) => openedRule = r,
            onRefreshRules: () => refreshCount++,
            onOpenImport: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('sidebar_nav_apps')));
    await tester.pumpAndSettle();

    // 声明为 capabilityBase 的底座自动从「小程序」隐藏（3 个中仅剩 2 个前台小程序）
    expect(find.text('普通影视小程序'), findsOneWidget);
    expect(find.text('本地工具插件'), findsOneWidget);
    expect(find.text('运行环境底座'), findsNothing);

    // 切换至侧边栏「能力底座」
    final capNav = find.byKey(const ValueKey('sidebar_nav_capabilities'));
    expect(capNav, findsOneWidget);
    await tester.tap(capNav);
    await tester.pumpAndSettle();

    expect(find.text('能力底座 (1)'), findsOneWidget);
    expect(find.byKey(const ValueKey('cap_register_import_btn')), findsNothing);
    expect(find.text('口令/文件'), findsNothing);
    expect(find.text('运行环境底座'), findsOneWidget);
    expect(find.text('系统环境与画面工具'), findsOneWidget);
    expect(find.textContaining('检测 Python/Node 运行环境'), findsOneWidget);

    // 验证两字操作按钮（进入/编辑/移回/卸载）全部排布在同一行
    final yEnter = tester.getCenter(find.text('进入').first).dy;
    final yEdit = tester.getCenter(find.text('编辑').first).dy;
    final yMove = tester.getCenter(find.text('移回').first).dy;
    final yUninstall = tester.getCenter(find.text('卸载').first).dy;
    expect((yEnter - yEdit).abs(), lessThan(2.0));
    expect((yEnter - yMove).abs(), lessThan(2.0));
    expect((yEnter - yUninstall).abs(), lessThan(2.0));

    // 打开内置页面回调与整卡点击均透传正常
    await tester.tap(find.text('进入'));
    await tester.pump();
    expect(openedRule?.id, 'tool:cap-env-probe');

    openedRule = null;
    await tester.tap(find.text('运行环境底座'));
    await tester.pump();
    expect(openedRule?.id, 'tool:cap-env-probe');

    // 启停开关同步 ContributionRegistry
    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    expect(ContributionRegistry.instance.isPackageEnabled('cap-env-probe'), isFalse);

    // 纳管本地规则「本地工具插件」成为能力底座
    await tester.tap(find.byKey(const ValueKey('cap_register_local_btn')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('本地工具插件'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移入底座 (1)'));
    await tester.pumpAndSettle();

    expect(find.text('能力底座 (2)'), findsOneWidget);
    expect(find.text('本地工具插件'), findsOneWidget);
    expect(find.text('未声明对外角色（可作独立入口使用，点「编辑」标记）'), findsOneWidget);
    expect(refreshCount, greaterThanOrEqualTo(1));

    // 编辑能力弹窗仅展示已识别/声明的能力，不内置多余预设列表，但支持展开标准角色并手工补充自定义能力
    await tester.tap(find.text('编辑').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('磁力解析与选集服务'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('cap_toggle_standard_roles_btn')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('内置浏览器服务'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('内置浏览器服务'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'custom-ocr');
    await tester.tap(find.text('添加'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保存能力配置'));
    await tester.pumpAndSettle();
    expect(find.text('内置浏览器服务'), findsOneWidget);
    expect(find.text('custom-ocr'), findsOneWidget);

    // 移回小程序后立刻退出能力底座并恢复前台「小程序」列表
    await tester.tap(find.text('移回').first);
    await tester.pumpAndSettle();
    expect(find.text('能力底座 (1)'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('sidebar_nav_apps')));
    await tester.pumpAndSettle();
    expect(find.text('本地工具插件'), findsOneWidget);
  });

  test('传统海阔规则自动识别对外提供能力（搜源/网盘/直链/弹幕/目录）且元数据态 DeepApp 保留进入页面能力', () async {
    final memStore = <String, String>{};
    CapabilityBaseRegistry.instance.bindPersistenceForTesting(
      read: (k) async => memStore[k],
      write: (k, v) async => memStore[k] = v,
    );

    final hikerDiskRule = HikerRule(
      id: 'hiker_disk_1',
      title: '夸克网盘聚合解析',
      group: '网盘',
      url: 'https://pan.example.com',
      searchUrl: 'https://pan.example.com/search?wd=**',
      findRule: 'js:setResult([])',
    );
    final hikerDanmakuRule = HikerRule(
      id: 'hiker_dm_1',
      title: 'dm盒子弹幕源',
      group: '工具',
      url: 'https://dm.example.com',
      findRule: 'js:setResult([])',
    );

    ContributionRegistry.instance.registerBundle(HikerAdapter.projectRule(hikerDiskRule));
    ContributionRegistry.instance.registerBundle(HikerAdapter.projectRule(hikerDanmakuRule));
    await CapabilityBaseRegistry.instance.registerRule(hikerDiskRule);
    await CapabilityBaseRegistry.instance.registerRule(hikerDanmakuRule);

    // 模拟轻量元数据列表（sourceJson / findRule / searchUrl 均为空）下依然能从 ContributionRegistry 还原全部能力与页面标记
    final metadataOnlyDisk = HikerRule(
      id: 'hiker_disk_1',
      title: '夸克网盘聚合解析',
      group: '网盘',
      url: 'https://pan.example.com',
    );
    final metadataOnlyDeepApp = HikerRule(
      id: 'tool:cap_ui_meta',
      title: '元数据网盘服务',
      group: '工具',
      type: 'deep_app',
      url: 'deepapp://cap_ui_meta',
    );
    ContributionRegistry.instance.registerBundle(const ContributionBundle(
      providerId: 'cap_ui_meta',
      packageVersion: '3',
      hasUiPages: true,
    ));
    await CapabilityBaseRegistry.instance.registerRule(metadataOnlyDeepApp);

    final snapshots = CapabilityBaseRegistry.instance.buildSnapshots([metadataOnlyDisk, hikerDanmakuRule, metadataOnlyDeepApp]);
    final diskSnap = snapshots.firstWhere((s) => s.ruleId == 'hiker_disk_1');
    final dmSnap = snapshots.firstWhere((s) => s.ruleId == 'hiker_dm_1');
    final metaSnap = snapshots.firstWhere((s) => s.appId == 'cap_ui_meta');

    expect(diskSnap.roles, containsAll(['searchable-source', 'netdisk-provider', 'stream-resolver', 'catalog-provider']));
    expect(diskSnap.exportedPipelines.map((e) => e.name), contains('hiker:search'));
    expect(diskSnap.hasUiPages, isTrue);
    expect(dmSnap.roles, contains('danmaku-provider'));
    expect(metaSnap.hasUiPages, isTrue);
  });

  test('清空全部角色后保留空覆写且从微内核移除旧 dynamic-role 描述符', () async {
    final memStore = <String, String>{};
    CapabilityBaseRegistry.instance.bindPersistenceForTesting(
      read: (k) async => memStore[k],
      write: (k, v) async => memStore[k] = v,
    );
    final rule = HikerRule(
      id: 'tool:cap_clear_test',
      title: '清空测试底座',
      group: '工具',
      type: 'deep_app',
      url: 'deepapp://cap_clear_test',
    );
    await CapabilityBaseRegistry.instance.registerRule(rule, extraRoles: const ['system-utility']);
    final snap1 = CapabilityBaseRegistry.instance.buildSnapshots([rule]).single;
    await CapabilityBaseRegistry.instance.updateCustomRoles(snap1, const ['browser-provider']);
    expect(ContributionRegistry.instance.providers.listByRole('browser-provider'), hasLength(1));

    await CapabilityBaseRegistry.instance.updateCustomRoles(snap1, const []);
    final snap2 = CapabilityBaseRegistry.instance.buildSnapshots([rule]).single;
    expect(snap2.roles, isEmpty);
    expect(ContributionRegistry.instance.providers.listByRole('browser-provider'), isEmpty);
  });
}
