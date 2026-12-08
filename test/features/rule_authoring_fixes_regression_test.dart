import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/agent_rule_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/engine/hiker_debug_console.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_run_store.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_runtime.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_draft_runner.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import '../support/sql_authoring_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late List<HikerRule> rules;
  late AgentRuleQueryHandlers handlers;

  setUp(() {
    HikerDebugConsole.instance.clear();
    HikerStorageBridge.clearMemoryCache();
    rules = [
      HikerRule(
        id: 'r_extra',
        title: '带扩展字段规则',
        author: 'tester',
        version: '14',
        url: 'hiker://empty##fypage',
        colType: 'movie_3',
        findRule: 'js:\nsetResult([{title:"ok",url:"hiker://empty",col_type:"text_1"}]);',
        sourceJson: jsonEncode({
          'detail_col_type': 'movie_1',
          'custom_meta': {'keep': true},
          'empty_flag': '',
        }),
        pages: jsonEncode([
          {'name': '二级', 'path': 'erji', 'rule': 'js:\nsetResult([]);'}
        ]),
      ),
    ];
    final ds = AgentDataSource(
      ruleCommitRepository: TestSqlAuthoringRepository(() => rules),
      loadRules: () async => List<HikerRule>.from(rules),
      loadHistory: ({int limit = 50}) async => const [],
      loadFavorites: () async => const [],
      executeHeadlessSearch: ({
        required rules,
        required keyword,
        required int limit,
      }) async =>
          const [],
      queryAuthoringRuntime: () async =>
          AuthoringRuntime.describe(hiker: true, deepApp: true),
      executeDraftRun: ({
        required rule,
        required entry,
        targetUrl,
        keyword = '',
        pagePath,
        int page = 1,
        Duration timeout = const Duration(seconds: 25),
      }) =>
          HikerRuleDraftRunner.runDraft(
        rule: rule,
        entry: entry,
        targetUrl: targetUrl,
        keyword: keyword,
        pagePath: pagePath,
        page: page,
        timeout: timeout,
      ),
    );
    handlers = AgentRuleQueryHandlers(
      dataSource: ds,
      runStore: AuthoringRunStore(),
    );
    // 确保 AppCommandBus 依赖类型可装配
    AppCommandBus(
      registry: AgentContextRegistry.forTesting(),
      queue: PendingActionQueue.forTesting(),
      dataSource: ds,
    );
  });

  test('含 sourceJson 扩展字段规则首次 get_rule -> validate_rule -> patch_rule_draft -> save_rule(ops) 全链一致', () async {
    final g = await handlers.getRule({'id': 'r_extra'});
    expect(g.isOk, true);
    final baseHash = g.data['contentHash'] as String;
    final loadedRule = Map<String, dynamic>.from(g.data['rule'] as Map);

    final vById = await handlers.validateRule({'id': 'r_extra'});
    final vByObj = await handlers.validateRule({'rule': loadedRule});
    expect(vById.data['contentHash'], baseHash);
    expect(vByObj.data['contentHash'], baseHash);

    final patched = await handlers.patchRuleDraft({
      'rule': loadedRule,
      'baseContentHash': baseHash,
      'ops': [
        {'op': 'replace', 'path': '/author', 'value': 'mcp-editor'}
      ],
    });
    expect(patched.isOk, true, reason: patched.message);

    final saved = await handlers.saveRule({
      'intent': 'update',
      'targetRuleId': 'r_extra',
      'expectedContentHash': baseHash,
      'idempotencyKey': 'inc-ops-1',
      'ops': [
        {'op': 'replace', 'path': '/author', 'value': 'mcp-editor'}
      ],
    });
    expect(saved.isOk, true, reason: saved.message);
    expect(saved.data['readback'], 'passed');
    expect(saved.data['normalizedRule']['author'], 'mcp-editor');
    expect(saved.data['normalizedRule']['custom_meta'], {'keep': true});
  });

  test('真实 Isolate test_rule_draft 透传 log(...) 且隔离 putMyVar / storage0', () async {
    final g = await handlers.getRule({'id': 'r_extra'});
    final baseRule = Map<String, dynamic>.from(g.data['rule'] as Map);

    final writerRule = {
      ...baseRule,
      'find_rule': '''js:
putMyVar('draft_leak', 'leaked_val');
storage0.putMyVar('s_leak', 'leaked_obj');
log('draft-probe-msg-alpha');
setResult([{title: 'wrote', url: 'hiker://empty', col_type: 'text_1'}]);
'''
    };
    final run1 = await handlers.testRuleDraft({
      'rule': writerRule,
      'entry': 'home',
      'page': 1,
    });
    expect(run1.isOk, true, reason: run1.message);
    final logs1 = (run1.data['logs'] as List).cast<Map>();
    expect(
      logs1.any((l) => l['message'].toString().contains('draft-probe-msg-alpha')),
      true,
      reason: 'logs1=$logs1',
    );

    final qRun = await handlers.getRuleDebugLogs({'runId': run1.data['runId']});
    expect(
      (qRun.data['logs'] as List).any((l) => l['message'].toString().contains('draft-probe-msg-alpha')),
      true,
    );
    final qTitle = await handlers.getRuleDebugLogs({'ruleTitle': '带扩展字段规则'});
    expect(
      (qTitle.data['logs'] as List).any((l) => l['message'].toString().contains('draft-probe-msg-alpha')),
      true,
    );

    // 宿主机全局变量缓存未被污染
    expect(HikerStorageBridge.getMyVar('draft_leak', '', '带扩展字段规则'), '');

    // 第二次试跑读不到第一次草稿写入的变量
    final readerRule = {
      ...baseRule,
      'find_rule': '''js:
setResult([{
  title: getMyVar('draft_leak', 'clean') + '|' + String(storage0.getMyVar('s_leak') || 'clean'),
  url: 'hiker://empty',
  col_type: 'text_1'
}]);
'''
    };
    final run2 = await handlers.testRuleDraft({
      'rule': readerRule,
      'entry': 'home',
      'page': 1,
    });
    expect(run2.isOk, true, reason: run2.message);
    expect(run2.data['cases'][0]['items'][0]['title'], 'clean|clean');
  });

  test('test_rule_draft 保留自定义 caseId 且混合断言准确输出 partial 状态', () async {
    final mockHandlers = AgentRuleQueryHandlers(
      dataSource: AgentDataSource(
        loadRules: () async => rules,
        loadHistory: ({int limit = 50}) async => const [],
        loadFavorites: () async => const [],
        executeHeadlessSearch: ({required rules, required keyword, required int limit}) async => const [],
        queryAuthoringRuntime: () async => AuthoringRuntime.describe(hiker: true, deepApp: true),
        executeDraftRun: ({
          required rule,
          required entry,
          targetUrl,
          keyword = '',
          pagePath,
          int page = 1,
          Duration timeout = const Duration(seconds: 25),
        }) async =>
            HikerRuleDraftRunResult(
          success: true,
          entry: entry,
          resolvedUrl: targetUrl ?? rule.url,
          durationMs: 1,
          items: [RuleItem(title: 'row', url: 'https://example.invalid/1')],
        ),
      ),
      runStore: AuthoringRunStore(),
    );
    final g = await mockHandlers.getRule({'id': 'r_extra'});
    final res = await mockHandlers.testRuleDraft({
      'rule': g.data['rule'],
      'cases': [
        {
          'caseId': 'my-home',
          'entry': 'home',
          'assertions': {'minItems': 1}
        },
        {
          'caseId': 'my-erji',
          'entry': 'page',
          'pagePath': 'erji',
        },
      ],
    });
    expect(res.isOk, true, reason: res.message);
    final cases = res.data['cases'] as List;
    expect(cases[0]['caseId'], 'my-home');
    expect(cases[1]['caseId'], 'my-erji');
    expect(res.data['stages']['assertions']['status'], 'partial');
    expect(res.data['verification']['status'], 'not_run');
    expect(res.data['verification']['uncovered'], contains('unasserted-cases'));
  });
}
