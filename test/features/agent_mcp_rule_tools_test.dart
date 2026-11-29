import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_models.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/local_agent_mcp_server.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/engine/hiker_debug_console.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_draft_runner.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  group('MCP 规则创作与海阔兼容开发端点', () {
    late List<HikerRule> store;
    late AppCommandBus bus;
    late LocalAgentMcpServer server;

    setUp(() async {
      HikerDebugConsole.instance.clear();
      store = [
        HikerRule(
          id: 'rule_demo_1',
          title: '已有示例规则',
          author: 'tester',
          version: '2',
          url: 'https://example.invalid/home?p=fypage',
          colType: 'movie_3',
          findRule: 'js:\nsetResult([]);',
          pages: jsonEncode([
            {'name': '二级', 'path': 'erji', 'rule': 'js:\nsetResult([]);'}
          ]),
        ),
      ];
      bus = AppCommandBus(
        registry: AgentContextRegistry.forTesting(),
        queue: PendingActionQueue.forTesting(),
        dataSource: AgentDataSource(
          loadRules: () async => List<HikerRule>.from(store),
          loadHistory: ({int limit = 50}) async => const [],
          loadFavorites: () async => const [],
          executeHeadlessSearch: ({
            required rules,
            required keyword,
            required int limit,
          }) async =>
              const [],
          saveRule: (rule) async {
            final idx = store.indexWhere((r) => r.id == rule.id || r.title == rule.title);
            if (idx >= 0) {
              store[idx] = rule;
            } else {
              store.add(rule);
            }
            return rule;
          },
          executeDraftRun: ({
            required rule,
            required entry,
            targetUrl,
            keyword = '',
            pagePath,
            page = 1,
            timeout = const Duration(seconds: 25),
          }) async {
            HikerDebugConsole.instance.record(ruleTitle: rule.title, message: 'sandbox:${entry.name}');
            return HikerRuleDraftRunResult(
              success: true,
              entry: entry,
              resolvedUrl: targetUrl ?? rule.url,
              durationMs: 12,
              items: [RuleItem(title: '草稿输出:${rule.title}')],
              logs: ['[00:00:00][info][${rule.title}] sandbox:${entry.name}'],
            );
          },
        ),
      );
      server = LocalAgentMcpServer(bus: bus);
      await server.start(allowLan: false, pairingToken: 'rule-dev-token', preferredPort: 18390);
    });

    tearDown(() async {
      await server.stop();
    });

    Future<(int, String)> httpReq(
      String method,
      String path, {
      String? token,
      Map<String, dynamic>? jsonBody,
    }) async {
      final client = HttpClient();
      try {
        final req = await client.openUrl(method, Uri.parse('http://127.0.0.1:${server.port}$path'));
        if (token != null) req.headers.set('Authorization', 'Bearer $token');
        if (jsonBody != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(jsonBody));
        }
        final resp = await req.close();
        final text = await utf8.decoder.bind(resp).join();
        return (resp.statusCode, text);
      } finally {
        client.close(force: true);
      }
    }

    test('supports get_rule, validate_rule, test_rule_draft, save_rule and get_rule_debug_logs via MCP', () async {
      final (c1, b1) = await httpReq('POST', '/mcp', token: 'rule-dev-token', jsonBody: {
        'jsonrpc': '2.0',
        'id': 10,
        'method': 'tools/call',
        'params': {
          'name': 'get_rule',
          'arguments': {'title': '已有示例规则'},
        },
      });
      expect(c1, HttpStatus.ok);
      final rpc1 = jsonDecode(b1) as Map<String, dynamic>;
      final sc1 = (rpc1['result'] as Map)['structuredContent'] as Map<String, dynamic>;
      expect((sc1['data'] as Map)['rule']['title'], '已有示例规则');

      // test_rule_draft 不应覆盖 store 中原有规则
      final (_, b2) = await httpReq('POST', '/mcp', token: 'rule-dev-token', jsonBody: {
        'jsonrpc': '2.0',
        'id': 11,
        'method': 'tools/call',
        'params': {
          'name': 'test_rule_draft',
          'arguments': {
            'rule': {
              'title': '已有示例规则',
              'url': 'https://draft.invalid/',
              'find_rule': 'js:\nsetResult([]);',
            },
            'entry': 'home',
          },
        },
      });
      final sc2 = ((jsonDecode(b2) as Map)['result'] as Map)['structuredContent'] as Map<String, dynamic>;
      expect((sc2['data'] as Map)['success'], isTrue);
      expect(store.first.url, 'https://example.invalid/home?p=fypage');

      // get_rule_debug_logs 可检索刚才记录的日志
      final logsRes = await bus.dispatch(const AgentInvocation(
        tool: 'get_rule_debug_logs',
        args: {'ruleTitle': '已有示例规则', 'limit': 10},
      ));
      expect(logsRes.status, AgentResultStatus.ok);
      expect((logsRes.data['logs'] as List).isNotEmpty, isTrue);

      // validate_rule 拦截语法错误
      final badVal = await bus.dispatch(const AgentInvocation(
        tool: 'validate_rule',
        args: {
          'rule': {'title': '坏规则', 'url': 'hiker://empty', 'find_rule': 'js:\nconst x = {'}
        },
      ));
      expect(badVal.data['valid'], isFalse);

      // save_rule 拒绝坏规则，允许合法规则写入
      final rejectSave = await bus.dispatch(const AgentInvocation(
        tool: 'save_rule',
        args: {
          'rule': {'title': '', 'url': 'hiker://empty'}
        },
      ));
      expect(rejectSave.status, AgentResultStatus.error);

      final goodSave = await bus.dispatch(const AgentInvocation(
        tool: 'save_rule',
        args: {
          'rule': {
            'title': 'MCP新建规则',
            'url': 'hiker://empty',
            'version': 5,
            'find_rule': 'js:\nsetResult([]);',
          }
        },
      ));
      expect(goodSave.status, AgentResultStatus.ok);
      expect(goodSave.data['title'], 'MCP新建规则');
      expect(store.any((r) => r.title == 'MCP新建规则' && r.version == '5'), isTrue);
    });

    test('exposes authenticated Hiker compatible HTTP endpoints and rejects unauthorized calls', () async {
      await server.stop();
      await server.start(allowLan: true, pairingToken: 'rule-dev-token', preferredPort: 18392);
      final (unauthCode, _) = await httpReq('GET', '/getAllRuleTitles');
      expect(unauthCode, HttpStatus.unauthorized);

      final (titlesCode, titlesBody) = await httpReq('GET', '/getAllRuleTitles', token: 'rule-dev-token');
      expect(titlesCode, HttpStatus.ok);
      expect(jsonDecode(titlesBody), contains('已有示例规则'));

      final (colCode, colBody) = await httpReq('GET', '/getColTypes', token: 'rule-dev-token');
      expect(colCode, HttpStatus.ok);
      expect(jsonDecode(colBody), contains('movie_3'));

      final (existCode, existBody) =
          await httpReq('GET', '/checkRuleExist?title=${Uri.encodeComponent('已有示例规则')}', token: 'rule-dev-token');
      expect(existCode, HttpStatus.ok);
      expect(existBody, 'true');

      final (saveCode, saveBody) = await httpReq('POST', '/saveRule', token: 'rule-dev-token', jsonBody: {
        'title': '海阔HTTP保存',
        'url': 'hiker://empty',
        'find_rule': 'js:\nsetResult([]);',
      });
      expect(saveCode, HttpStatus.ok);
      expect((jsonDecode(saveBody) as Map)['isSuccess'], isTrue);
      expect(store.any((r) => r.title == '海阔HTTP保存'), isTrue);
    });
  });
}
