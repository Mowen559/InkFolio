import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_models.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/mcp_rule_dev_resources.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_block_ref_resolver.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/mcp_contribution_bridge.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/editor/deep_app_studio_guide_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/editor/rule_dev_guide_sheet.dart';

Map<String, dynamic> _readUiKitJson() {
  final candidates = [
    p.join('..', 'deepcloud-rules', 'rules', 'tool', 'toolkit-ui-kit', 'rule.json'),
    p.join('deepcloud-rules', 'rules', 'tool', 'toolkit-ui-kit', 'rule.json'),
  ];
  final f = candidates.map(File.new).firstWhere((e) => e.existsSync());
  return jsonDecode(f.readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('通用组件库 (toolkit-ui-kit) 与 MCP 能力字典暴露', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('dc_uikit_mcp_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
      ContributionRegistry.instance.resetAllForTest();
    });

    tearDown(() async {
      ContributionRegistry.instance.resetAllForTest();
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('安装 toolkit-ui-kit 后暴露 widget-provider 与 MCP 工具，并可执行积木管道', () async {
      final raw = _readUiKitJson();
      await DslAppRepository.saveRawPackageJson(raw);
      await DslAppRepository.syncContributions();

      final pkg = DeepAppPackage.fromJson(raw);
      expect(pkg.name, '通用组件库');
      expect(
        ContributionRegistry.instance.providers.listByRole('widget-provider').map((e) => e.providerId),
        contains('toolkit-ui-kit'),
      );

      final mcpTools = McpContributionBridge.instance.resolveTools();
      expect(mcpTools.map((t) => t.exposedName), containsAll(['ui_kit_list_blocks', 'ui_kit_get_block']));

      final mcpRes = await McpContributionBridge.instance.invokeTool('ui_kit_get_block', {'id': 'category-filter'});
      expect(mcpRes['ok'], isTrue);
      expect((mcpRes['data'] as Map)['id'], 'category-filter');

      final exec = DslIsolateExecutor(appResolver: DslAppRepository.resolveAppById);
      final listRes = await exec.execute(pkg, 'listBlocks', const {});
      expect((listRes.data as List).length, 9);

      final staggeredRef = resolveDslBlockRefNode(
        DeepNodeDefinition.fromJson({
          'id': 'my_staggered',
          'type': 'BlockRef',
          'props': {'block': 'staggered-grid', 'title': '开源瀑布流'},
        }),
      );
      expect(staggeredRef, isNotNull);
      expect(staggeredRef!.children.first.variant, 'staggered');

      final refNode = DeepNodeDefinition.fromJson({
        'id': 'my_grid',
        'type': 'BlockRef',
        'props': {
          'block': 'poster-grid',
          'title': '精选电影',
          'columns': {'desktop': 6, 'mobile': 3},
          'navigatePage': 'vodDetail',
        },
        'bind': '\${state.vods}',
      });
      final expanded = resolveDslBlockRefNode(refNode);
      expect(expanded, isNotNull);
      expect(expanded!.type, 'Section');
      expect(expanded.id, 'my_grid__blk_poster_sec');
      expect(expanded.props['title'], '精选电影');
      final grid = expanded.children.first;
      expect(grid.type, 'Grid');
      expect(grid.bind, '\${state.vods}');
      expect((grid.props['columns'] as Map)['desktop'], 6);
      expect(grid.itemTemplate!.onClick.first['page'], 'vodDetail');
    });

    test('McpRuleDevResources 与 list_host_capabilities 完整暴露能力字典与已装服务', () async {
      await DslAppRepository.saveRawPackageJson(_readUiKitJson());
      await DslAppRepository.syncContributions();

      final uris = McpRuleDevResources.descriptors.map((d) => d['uri']).toList();
      expect(uris, containsAll(['deepcloud://docs/ui-components-kit', 'deepcloud://docs/host-capabilities']));
      expect(McpRuleDevResources.readMarkdown('deepcloud://docs/ui-components-kit'), contains('poster-grid'));
      final capDoc = McpRuleDevResources.readMarkdown('deepcloud://docs/host-capabilities')!;
      expect(capDoc, contains('toolkit-ui-kit'));
      expect(capDoc, contains('callRole'));

      final bus = AppCommandBus(
        registry: AgentContextRegistry.instance,
        queue: PendingActionQueue.instance,
        dataSource: AgentDataSource.fromAppDatabase(),
      );
      final resAll = await bus.dispatch(const AgentInvocation(tool: 'list_host_capabilities', args: {'category': 'all'}));
      expect(resAll.isOk, isTrue);
      final data = resAll.data as Map<String, dynamic>;
      expect((data['uiBlocks'] as List).length, 9);
      expect((data['hikerHostApis'] as List), isNotEmpty);
      expect((data['dslPrimitives'] as List), isNotEmpty);
      expect(
        (data['installedRoleProviders'] as List).any((p) => p['providerId'] == 'toolkit-ui-kit'),
        isTrue,
      );

      final resFiltered = await bus.dispatch(
        const AgentInvocation(tool: 'list_host_capabilities', args: {'category': 'dsl_primitive', 'query': 'localVault'}),
      );
      expect(resFiltered.isOk, isTrue);
      final filteredPrims = (resFiltered.data as Map)['dslPrimitives'] as List;
      expect(filteredPrims.any((e) => e['id'] == 'prim_local_vault'), isTrue);
    });

    testWidgets('toolkit-ui-kit 与 RuleDevGuideSheet 渲染与一键插入交互正常', (tester) async {
      final pkg = DeepAppPackage.fromJson(_readUiKitJson());
      final home = pkg.pages['home']!;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              pkg: pkg,
              root: home.root,
              state: home.state,
              form: const {},
              loading: false,
              onFormChanged: (_, __) {},
              onTriggerActions: (_, {item, index, event}) {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump();
      expect(find.text('海报网格组件（HeroBanner + Grid + MediaCard）'), findsOneWidget);

      String? insertedSnippet;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () => RuleDevGuideSheet.show(ctx, onInsertSnippet: (s) => insertedSnippet = s),
                child: const Text('打开手册'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('打开手册'));
      await tester.pumpAndSettle();

      expect(find.text('墨海能力字典与开发手册'), findsOneWidget);
      expect(find.text('通用组件积木'), findsOneWidget);
      await tester.tap(find.text('插入').first);
      await tester.pumpAndSettle();
      expect(insertedSnippet, contains('MediaCard'));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepAppStudioGuideDialog(
              rule: HikerRule(
                id: 'toolkit-ui-kit',
                title: '通用组件库',
                url: 'deepapp://toolkit-ui-kit',
                type: 'deep_app',
                sourceJson: jsonEncode(_readUiKitJson()),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('list_host_capabilities'), findsOneWidget);
    });
  });
}
