import '../support/sql_authoring_repository.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/local_agent_mcp_server.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/rules/authoring/authoring_runtime.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_draft_runner.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  late LocalAgentMcpServer server;
  late List<HikerRule> rules;
  setUp(() async {
    rules = [
      HikerRule(
          id: 'r',
          title: '中立规则',
          url: 'hiker://empty',
          version: '1',
          findRule: 'js: setResult([]);')
    ];
    server = LocalAgentMcpServer(
        bus: AppCommandBus(
            registry: AgentContextRegistry.forTesting(),
            queue: PendingActionQueue.forTesting(),
            dataSource: AgentDataSource(
              ruleCommitRepository: TestSqlAuthoringRepository(() => rules),
              loadRules: () async => rules,
              loadHistory: ({int limit = 50}) async => [],
              loadFavorites: () async => [],
              executeHeadlessSearch: (
                      {required rules,
                      required keyword,
                      required int limit}) async =>
                  [],
              queryAuthoringRuntime: () async =>
                  AuthoringRuntime.describe(hiker: true, deepApp: true),
              executeDraftRun: (
                      {required rule,
                      required entry,
                      targetUrl,
                      keyword = '',
                      pagePath,
                      int page = 1,
                      Duration timeout = const Duration(seconds: 25)}) async =>
                  HikerRuleDraftRunResult(
                      success: true,
                      entry: entry,
                      resolvedUrl: targetUrl ?? rule.url,
                      durationMs: 1,
                      items: rule.findRule!.contains('one')
                          ? [
                              RuleItem(
                                  title: 'one',
                                  url: 'https://example.invalid/item')
                            ]
                          : []),
            )));
    await server.start(preferredPort: 0);
  });
  tearDown(() async => server.stop());
  Future<Map<String, dynamic>> rpc(
      String method, Map<String, dynamic> params) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(Uri.parse(server.mcpEndpoint));
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(
          {'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params}));
      final response = await request.close();
      return Map<String, dynamic>.from(
          jsonDecode(await utf8.decoder.bind(response).join()) as Map);
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> tool(
          String name, Map<String, dynamic> args) async =>
      (await rpc('tools/call', {'name': name, 'arguments': args}))['result']
          ['structuredContent'];
  test('MCP 工具schema与处理器支持新增参数一致', () async {
    final result = await rpc('tools/list', {});
    final tools = (result['result']['tools'] as List).cast<Map>();
    expect(tools.where((t) => t['name'] == 'patch_rule_draft').length, 1);
    final run =
        tools.firstWhere((t) => t['name'] == 'test_rule_draft')['inputSchema']
            ['properties'] as Map;
    expect(
        run.keys,
        containsAll([
          'timeoutMs',
          'route',
          'cases',
          'assertions',
          'requestId',
          'totalTimeoutMs'
        ]));
    final save =
        tools.firstWhere((t) => t['name'] == 'save_rule')['inputSchema']
            ['properties'] as Map;
    expect(
        save.keys,
        containsAll([
          'expectedContentHash',
          'targetRuleId',
          'idempotencyKey',
          'receiptOnly'
        ]));
  });
  test('A04 MCP外层OK不掩盖静态失败、诊断及未运行', () async {
    final r = await tool('validate_rule', {
      'rule': {
        'title': 'x',
        'url': 'hiker://empty',
        'find_rule': 'js: setResult(['
      }
    });
    expect(r['status'], 'OK');
    expect(r['data']['valid'], false);
    expect(r['data']['stages']['validation']['status'], 'failed');
    expect(r['data']['stages']['execution']['status'], 'not_run');
  });
  test('读取→失败→局部补丁→同版重跑→查询回执，零写库', () async {
    final loaded = (await tool('get_rule', {'id': 'r'}))['data'] as Map;
    expect(loaded['targetRuleId'], 'r');
    final first = await tool('test_rule_draft', {
      'rule': loaded['rule'],
      'requestId': 'mcp-first',
      'assertions': {'minItems': 1}
    });
    expect(first['data']['verification']['status'], 'failed');
    final patched = (await tool('patch_rule_draft', {
      'rule': loaded['rule'],
      'baseContentHash': loaded['contentHash'],
      'ops': [
        {
          'op': 'replace',
          'path': '/find_rule',
          'value': 'js: setResult([{title:"one"}]);'
        }
      ]
    }))['data'] as Map;
    final fixed = (await tool('test_rule_draft', {
      'rule': patched['rule'],
      'requestId': 'mcp-fixed',
      'assertions': {'minItems': 1}
    }))['data'] as Map;
    expect(fixed['verification']['status'], 'passed');
    expect(fixed['contentHash'], patched['contentHash']);
    expect(fixed['executor']['mode'], 'fixture');
    final receipt =
        (await tool('get_rule_debug_logs', {'runId': fixed['runId']}))['data'];
    expect(receipt['state'], 'terminal');
    expect(receipt['report']['contentHash'], fixed['contentHash']);
    final unchanged = (await tool('get_rule', {'id': 'r'}))['data'];
    expect(unchanged['contentHash'], loaded['contentHash']);
  });
  test('能力画像与版本指南来自当前宿主，未知版本拒绝', () async {
    final r = (await tool(
        'list_host_capabilities', {'category': 'authoring'}))['data'];
    expect(r['authoringContract'], 'rule-authoring-v1');
    expect(r['executors']['hiker']['mode'], 'fixture');
    expect((await tool('get_rule_dev_guide', {'version': 'v9'}))['errorCode'],
        'VERSION_UNSUPPORTED');
    expect((await tool('generate_deep_app', {'version': 'v9'}))['errorCode'],
        'VERSION_UNSUPPORTED');
  });
  test('读取资源仍保留URI且包含安全迁移说明', () async {
    final r = await rpc(
        'resources/read', {'uri': 'deepcloud://docs/rule-dev-workflow'});
    expect(r['result']['contents'][0]['text'], contains('expectedContentHash'));
    expect(r['result']['contents'][0]['text'], contains('preview.phase'));
  });
  test('生成后安全保存及更名更新保留原appId，重试返回原回执', () async {
    final created = (await tool('generate_deep_app', {
      'version': 'v2',
      'mode': 'blank',
      'title': '初始原生应用',
      'save': true,
      'intent': 'create',
      'idempotencyKey': 'gen-create'
    }));
    expect(created['status'], 'OK', reason: created.toString());
    final saved = created['data']['saved'];
    final loaded = (await tool('get_rule', {'id': saved['id']}))['data'];
    final args = {
      'version': 'v2',
      'mode': 'blank',
      'title': '更名后应用',
      'save': true,
      'intent': 'update',
      'targetRuleId': saved['id'],
      'expectedContentHash': loaded['contentHash'],
      'idempotencyKey': 'gen-update'
    };
    final updated = await tool('generate_deep_app', args);
    expect(updated['status'], 'OK', reason: updated.toString());
    expect(updated['data']['rule']['app']['id'],
        created['data']['rule']['app']['id']);
    expect(updated['data']['saved']['readback'], 'passed');
    final repeated = await tool('generate_deep_app', args);
    expect(repeated['data']['saved']['commitId'],
        updated['data']['saved']['commitId']);
  });
}
