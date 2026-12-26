import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/auth/cloud_auth_service.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/toolkits/capability_base_registry.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_accordion_sidebar.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_sidebar_panel_host.dart';

DeepAppPackage _buildPanelPkg() => DeepAppPackage.fromJson({
      'app': {
        'id': 'test_sidebar_panel_pkg',
        'name': '合成侧栏插件',
        'version': 1,
        'entryPage': 'panel',
        'dslContract': 'v3',
        'permissions': [],
      },
      'contributes': {
        'slots': [
          {
            'id': 'demo_panel',
            'slot': 'sidebar.panel',
            'label': '动态面板',
            'icon': 'groups',
            'entryPage': 'panel',
            'order': 10,
          },
        ],
      },
      'pages': {
        'panel': {
          'title': '动态面板标题',
          'state': {'greeting': '来自外部DSL规则面板'},
          'root': {
            'id': 'panel_root',
            'type': 'Column',
            'children': [
              {
                'id': 'panel_text',
                'type': 'Text',
                'props': {'text': r'${state.greeting}', 'fontSize': 14},
              },
            ],
          },
        },
      },
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() {
    ContributionRegistry.instance.unregisterPackage('test_sidebar_panel_pkg');
    DslSidebarPanelHost.testAppResolver = null;
  });

  testWidgets('注册 sidebar.panel 后在侧栏动态展示并渲染 DSL 面板，卸载后自动回退', (tester) async {
    CloudAuthService.instance.setSessionForTesting(loggedIn: false);
    final pkg = _buildPanelPkg();
    DslSidebarPanelHost.testAppResolver = (id) async => id == pkg.id ? pkg : null;
    ContributionRegistry.instance.registerDeepApp(pkg);

    await tester.binding.setSurfaceSize(const Size(430, 860));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HikerAccordionSidebar(
            rules: [
              HikerRule(id: 'r1', title: '测试规则', group: '影视', url: 'hiker://empty'),
            ],
            currentRule: null,
            onSelectRule: (_) {},
            onRefreshRules: () {},
            onOpenImport: () {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final dynBtn = find.byKey(const ValueKey('sidebar_dyn_test_sidebar_panel_pkg::demo_panel'));
    expect(dynBtn, findsOneWidget);
    expect(find.text('动态面板'), findsOneWidget);

    await tester.tap(dynBtn);
    await tester.pumpAndSettle();

    expect(find.text('来自外部DSL规则面板'), findsOneWidget);

    // 卸载插件后，动态入口消失且自动回退默认分栏
    ContributionRegistry.instance.unregisterPackage(pkg.id);
    await tester.pumpAndSettle();

    expect(dynBtn, findsNothing);
    expect(find.text('来自外部DSL规则面板'), findsNothing);
  });

  test('声明 sidebar.panel 或 capabilityBase 的规则在能力底座中自动归类并在小程序列表隐藏', () async {
    final mem = <String, String>{};
    CapabilityBaseRegistry.instance.resetForTesting();
    CapabilityBaseRegistry.instance.bindPersistenceForTesting(
      read: (k) async => mem[k],
      write: (k, v) async => mem[k] = v,
    );
    addTearDown(CapabilityBaseRegistry.instance.resetForTesting);
    const rawRuleJson = '''{
      "kind": "DeepApp",
      "schemaVersion": "1.0",
      "engine": "deep-dsl-v1",
      "dslContract": "v3",
      "capabilityBase": true,
      "app": {"id": "together-room", "name": "一起听 · 一起看", "version": 2, "entryPage": "sidebar_room", "hiddenInLauncher": true},
      "contributes": {"slots": [{"id": "s1", "slot": "sidebar.panel", "label": "一起听·看", "entryPage": "sidebar_room"}]},
      "pages": {"sidebar_room": {"title": "一起听", "root": {"id": "r", "type": "Column", "children": []}}}
    }''';
    final hiddenRule = HikerRule(
      id: 'tool:together-room',
      title: '一起听 · 一起看',
      group: '工具',
      url: 'deepapp://together-room',
      sourceJson: rawRuleJson,
    );
    expect(CapabilityBaseRegistry.instance.isHiddenCapabilityRule(hiddenRule), isTrue);

    await CapabilityBaseRegistry.instance.unregisterToMiniApp(hiddenRule);
    expect(CapabilityBaseRegistry.instance.isHiddenCapabilityRule(hiddenRule), isFalse);
  });
}
