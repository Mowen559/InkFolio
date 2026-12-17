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
import 'package:deepcloud_mobile/core/engine/hiker_debug_console.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_draft_runner.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/editor/deep_app_studio_guide_dialog.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/editor/rule_code_fullscreen_editor.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/editor/rule_editor_live_adjust_pane.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/editor/rule_editor_live_preview_pane.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/hiker_rule_editor_page.dart';
import 'package:deepcloud_mobile/presentation/pages/rules/rule_manager_more_sheet.dart';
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
      final visibleCardRule = HikerRule(
        id: 'card_deep_1',
        title: '卡片规则',
        type: 'deep_app',
        url: 'deepapp://card_deep_1',
        group: '默认',
      );

      await tester.pumpWidget(MaterialApp(
        home: RulesManagerPage(initialRules: [visibleCardRule]),
      ));
      await tester.pumpAndSettle();

      expect(find.text('管理'), findsOneWidget);
      expect(find.byTooltip('编辑规则'), findsOneWidget);
      await tester.tap(find.byTooltip('新建与导入'));
      await tester.pumpAndSettle();
      expect(find.text('新建规则'), findsOneWidget);
      await tester.tapAt(const Offset(10, 10));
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

      // 验证 Web IDE 地址弹窗可通过侧边栏「更多」面板（RuleMoreToolsEmbeddedPane）弹出
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: RuleMoreToolsEmbeddedPane(
            rules: [deepRule],
            onRefreshRules: () {},
          ),
        ),
      ));
      await tester.pumpAndSettle();
      final webIdeFinder = find.text('网页规则编辑器 (Web IDE)');
      await tester.ensureVisible(webIdeFinder);
      await tester.pumpAndSettle();
      await tester.tap(webIdeFinder);
      await tester.pumpAndSettle();
      expect(find.text('网页版规则编辑器 (Web IDE)'), findsOneWidget);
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

    testWidgets('renders interactive rule preview, dispatches actions, streams logs, and drills into detail',
        (tester) async {
      final seedRule = HikerRule(
        id: 'live_preview_1',
        title: '交互试跑规则',
        author: 'dev',
        version: '1',
        url: 'https://example.invalid',
        colType: 'movie_3',
        findRule: 'js:\nsetResult([]);',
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
            if (entry == HikerDraftEntry.detail) {
              return HikerRuleDraftRunResult(
                success: true,
                entry: entry,
                resolvedUrl: targetUrl ?? '',
                durationMs: 4,
                items: [
                  RuleItem(
                    title: '详情正文: ${targetUrl ?? ''}',
                    colType: ArticleColType.text1,
                  ),
                ],
              );
            }
            return HikerRuleDraftRunResult(
              success: true,
              entry: entry,
              resolvedUrl: rule.url,
              durationMs: 6,
              items: [
                RuleItem(
                  title: '动作按钮',
                  colType: ArticleColType.flexButton,
                  url: 'toast://互动触发成功',
                ),
                RuleItem(
                  title: '剧集卡片',
                  colType: ArticleColType.movie3,
                  url: 'https://example.invalid/vod/42',
                ),
              ],
            );
          },
        ),
      ));

      await tester.tap(find.text('试跑与日志'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('rule_debug_run_btn')));
      await tester.pumpAndSettle();

      // 默认进入真实交互预览而非纯文本卡片
      expect(find.byType(RuleEditorLivePreviewPane), findsOneWidget);
      expect(find.text('动作按钮'), findsOneWidget);

      // 在预览中真实点击按钮并验证交互派发
      await tester.tap(find.text('动作按钮'));
      await tester.pumpAndSettle();
      expect(find.text('互动触发成功'), findsOneWidget);

      // 控制台实时追加日志可在「日志」标签查看
      HikerDebugConsole.instance.record(
        ruleTitle: '交互试跑规则',
        message: '实时交互日志A',
      );
      await tester.pump();
      await tester.tap(find.text('日志'));
      await tester.pumpAndSettle();
      expect(find.textContaining('实时交互日志A'), findsOneWidget);

      // 在「条目」列表点击「以此链接试跑」直接带入详情入口并立即试跑
      await tester.tap(find.text('条目'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('以此链接试跑').last);
      await tester.pumpAndSettle();
      expect(find.text('详情正文: https://example.invalid/vod/42'), findsOneWidget);
      expect(saveCalled, isFalse);
    });

    testWidgets('supports wide split live-adjust editing script and JSON with apply-and-rerun without saving DB',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final seedRule = HikerRule(
        id: 'live_edit_1',
        title: '边跑边调规则',
        author: 'dev',
        version: '2',
        url: 'https://example.invalid',
        colType: 'movie_3',
        findRule: 'js:\nsetResult([{title: "初始条目"}]);',
      );
      var saveCalled = false;
      final seenFindRules = <String>[];
      final seenColTypes = <String>[];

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
            seenFindRules.add(rule.findRule ?? '');
            seenColTypes.add(rule.colType);
            final label = (rule.findRule ?? '').contains('热改结果')
                ? '热改后条目-${rule.colType}'
                : '初始条目-${rule.colType}';
            return HikerRuleDraftRunResult(
              success: true,
              entry: entry,
              resolvedUrl: rule.url,
              durationMs: 5,
              items: [RuleItem(title: label)],
            );
          },
        ),
      ));

      await tester.tap(find.text('试跑与日志'));
      await tester.pumpAndSettle();

      // 宽屏下自动呈现左右分栏「边跑边调」工作区
      expect(find.byType(RuleEditorLiveAdjustPane), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('rule_live_adjust_textfield')),
        'js:\nsetResult([{title: "热改结果"}]);',
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('rule_live_apply_rerun_btn')));
      await tester.pumpAndSettle();

      expect(seenFindRules.last, contains('热改结果'));
      expect(find.text('热改后条目-movie_3'), findsOneWidget);
      expect(find.text('保存*'), findsOneWidget);
      expect(saveCalled, isFalse);

      // 切到「规则 JSON」槽位修改 col_type 并立即重跑
      await tester.tap(find.byKey(const ValueKey('rule_live_slot_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('规则 JSON').last);
      await tester.pumpAndSettle();
      final liveCtrl = tester
          .widget<TextField>(find.byKey(const ValueKey('rule_live_adjust_textfield')))
          .controller!;
      await tester.enterText(
        find.byKey(const ValueKey('rule_live_adjust_textfield')),
        liveCtrl.text.replaceFirst('"movie_3"', '"movie_2"'),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('rule_live_apply_rerun_btn')));
      await tester.pumpAndSettle();

      expect(seenColTypes.last, 'movie_2');
      expect(find.text('热改后条目-movie_2'), findsOneWidget);
      expect(saveCalled, isFalse);
    });
  });
}
