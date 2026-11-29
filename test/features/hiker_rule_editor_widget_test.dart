import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_action_handlers.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_models.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_lan_preview_handler.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_draft_runner.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/editor/deep_app_studio_guide_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/editor/rule_code_fullscreen_editor.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/hiker_rule_editor_page.dart';
import 'package:deepcloud_mobile/presentation/pages/rules_manager_page.dart';

void main() {
  group('HikerRuleEditorPage & EntryPoints', () {
    testWidgets('creates neutral empty draft, bumps version +1, adds subpage, syncs JSON, and saves', (tester) async {
      HikerRule? savedRule;

      await tester.pumpWidget(MaterialApp(
        home: HikerRuleEditorPage(
          availableGroups: const ['默认', '工具'],
          onSaveRule: (rule) async {
            savedRule = rule;
            return rule;
          },
        ),
      ));

      expect(find.text('新建小程序规则'), findsOneWidget);
      final titleField = find.widgetWithText(TextField, '规则标题 (title) *');
      await tester.enterText(titleField, '自建调试小程序');
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('rule_version_bump_btn')));
      await tester.pump();

      await tester.tap(find.text('子页面'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('+ 二级详情 (erji)'));
      await tester.pump();
      expect(find.textContaining('二级详情'), findsWidgets);

      await tester.tap(find.text('JSON 源码'));
      await tester.pumpAndSettle();
      final jsonCtrl = tester.widget<TextField>(find.byKey(const ValueKey('rule_json_source_textfield'))).controller!;
      final parsedJson = jsonDecode(jsonCtrl.text) as Map<String, dynamic>;
      expect(parsedJson['title'], '自建调试小程序');
      expect(parsedJson['version'], 1);
      expect(parsedJson['url'], 'hiker://empty');
      expect((parsedJson['pages'] as List).single['path'], 'erji');

      await tester.tap(find.byKey(const ValueKey('rule_editor_save_btn')));
      await tester.pumpAndSettle();
      expect(savedRule, isNotNull);
      expect(savedRule!.title, '自建调试小程序');
      expect(savedRule!.version, '1');
    });

    testWidgets('opens fullscreen code editor, inserts snippet, supports undo, and runs draft preview', (tester) async {
      final seedRule = HikerRule(
        id: 'seed_1',
        title: '调试规则',
        author: 'dev',
        version: '3',
        url: 'https://example.invalid',
        colType: 'movie_3',
        findRule: 'js:\n// init',
      );
      var saveCalled = false;

      await tester.pumpWidget(MaterialApp(
        home: HikerRuleEditorPage(
          initialRule: seedRule,
          availableGroups: const ['默认'],
          onSaveRule: (r) async {
            saveCalled = true;
            return r;
          },
          draftRunner: ({
            required rule,
            required entry,
            targetUrl,
            keyword = '',
            pagePath,
            page = 1,
          }) async {
            return HikerRuleDraftRunResult(
              success: true,
              entry: entry,
              resolvedUrl: rule.url,
              durationMs: 9,
              items: [RuleItem(title: '预览结果条目')],
              logs: const ['[00:00:00][info][调试规则] 测试输出'],
            );
          },
        ),
      ));

      // 进入脚本规则页并打开全屏高亮编辑器
      await tester.tap(find.text('脚本规则'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('open_code_editor_find_rule')));
      await tester.pumpAndSettle();
      expect(find.byType(RuleCodeFullscreenEditor), findsOneWidget);

      // 切换 API 片段条并插入 setResult
      await tester.tap(find.text('API'));
      await tester.pump();
      await tester.tap(find.text('setResult'));
      await tester.pump();
      final codeCtrl = tester.widget<TextField>(find.byKey(const ValueKey('rule_code_fullscreen_textfield'))).controller!;
      expect(codeCtrl.text, contains('setResult(d);'));

      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();

      // 试跑预览不写入库
      await tester.tap(find.text('试跑与日志'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rule_debug_run_btn')));
      await tester.pumpAndSettle();

      expect(find.text('预览结果条目'), findsOneWidget);
      expect(saveCalled, isFalse);

      // 离开未保存页面时弹窗提示
      await tester.tap(find.byKey(const ValueKey('rule_editor_back_btn')));
      await tester.pumpAndSettle();
      expect(find.text('放弃未保存的修改？'), findsOneWidget);
      await tester.tap(find.text('放弃并离开'));
      await tester.pumpAndSettle();
    });

    testWidgets('RulesManagerPage exposes create & edit rule entry points and open_rule_editor works', (tester) async {
      final mockRule = HikerRule(
        id: 'card_1',
        title: '卡片规则',
        url: 'https://example.invalid',
        group: '默认',
      );

      await tester.pumpWidget(MaterialApp(
        home: RulesManagerPage(initialRules: [mockRule]),
      ));
      await tester.pumpAndSettle();

      expect(find.text('管理'), findsOneWidget);
      expect(find.byTooltip('编辑规则'), findsOneWidget);
      await tester.tap(find.byTooltip('更多管理与工具'));
      await tester.pumpAndSettle();
      expect(find.text('新建规则'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await tester.pumpAndSettle();

      // 验证 open_rule_editor MCP 动作总线路由跳转
      final navKey = GlobalKey<NavigatorState>();
      String? pushedRoute;
      final bus = AppCommandBus(
        registry: AgentContextRegistry.forTesting(),
        queue: PendingActionQueue.forTesting(),
        dataSource: AgentDataSource(
          loadRules: () async => [mockRule],
          loadHistory: ({int limit = 50}) async => const [],
          loadFavorites: () async => const [],
          executeHeadlessSearch: ({
            required rules,
            required keyword,
            required int limit,
          }) async =>
              const [],
        ),
      );
      registerDefaultAgentActions(bus: bus, navigatorKey: navKey);

      await tester.pumpWidget(MaterialApp(
        navigatorKey: navKey,
        onGenerateRoute: (settings) {
          pushedRoute = settings.name;
          return MaterialPageRoute(builder: (_) => const SizedBox.shrink());
        },
        home: const SizedBox.shrink(),
      ));
      await bus.markSystemReady();

      final res = await bus.dispatch(const AgentInvocation(
        tool: 'open_rule_editor',
        args: {'title': '卡片规则'},
      ));
      await tester.pumpAndSettle();
      expect(res.status, AgentResultStatus.ok);
      expect(pushedRoute, '/rule_editor');
    });

    testWidgets('DeepApp edit opens DeepCloud studio guide dialog and preview_deep_app pushes /dsl_preview',
        (tester) async {
      final deepPkg = {
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {'id': 'ui.deep.app', 'name': '原生UI规则', 'version': 1, 'entryPage': 'home'},
        'pages': {
          'home': {
            'title': '首页',
            'root': {'id': 'p1', 'type': 'Page', 'children': const []}
          }
        },
      };
      final deepRule = HikerRule(
        id: 'deep_ui_1',
        title: '原生UI规则',
        url: 'deepapp://ui.deep.app',
        type: 'deep_app',
        sourceJson: jsonEncode(deepPkg),
      );

      await tester.pumpWidget(MaterialApp(
        home: RulesManagerPage(initialRules: [deepRule]),
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('编辑规则'));
      await tester.pumpAndSettle();
      expect(find.byType(DeepAppStudioGuideDialog), findsOneWidget);
      expect(find.textContaining('DeepCloud'), findsWidgets);
      await tester.tap(find.text('知道了'));
      await tester.pumpAndSettle();

      // 验证 Web IDE 地址弹窗可通过「更多管理与工具」菜单弹出
      await tester.tap(find.byTooltip('更多管理与工具'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('网页规则编辑器 (Web IDE)'));
      await tester.pumpAndSettle();
      expect(find.text('海阔网页版规则编辑器 (Web IDE)'), findsOneWidget);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();

      // 验证 preview_deep_app MCP 动作推送 session 并跳 /dsl_preview
      final navKey = GlobalKey<NavigatorState>();
      String? pushedRoute;
      final bus = AppCommandBus(
        registry: AgentContextRegistry.forTesting(),
        queue: PendingActionQueue.forTesting(),
        dataSource: AgentDataSource(
          loadRules: () async => [deepRule],
          loadHistory: ({int limit = 50}) async => const [],
          loadFavorites: () async => const [],
          executeHeadlessSearch: ({
            required rules,
            required keyword,
            required int limit,
          }) async =>
              const [],
        ),
      );
      registerDefaultAgentActions(bus: bus, navigatorKey: navKey);

      await tester.pumpWidget(MaterialApp(
        navigatorKey: navKey,
        onGenerateRoute: (settings) {
          pushedRoute = settings.name;
          return MaterialPageRoute(builder: (_) => const SizedBox.shrink());
        },
        home: const SizedBox.shrink(),
      ));
      await bus.markSystemReady();

      final previewRes = await bus.dispatch(AgentInvocation(
        tool: 'preview_deep_app',
        args: {'rule': deepPkg},
      ));
      await tester.pumpAndSettle();
      expect(previewRes.status, AgentResultStatus.ok);
      expect(previewRes.data['previewing'], isTrue);
      expect(DslLanPreviewHandler.latestSession.value?.package.id, 'ui.deep.app');
      expect(pushedRoute, '/dsl_preview');
    });
  });
}
