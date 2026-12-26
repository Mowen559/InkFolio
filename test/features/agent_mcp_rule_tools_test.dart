import '../support/sql_authoring_repository.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_models.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/agent_rule_preview_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/local_agent_mcp_server.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/engine/hiker_debug_console.dart';
import 'package:deepcloud_mobile/core/rules/hiker_draft_hot_reload_bus.dart';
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
          ruleCommitRepository: TestSqlAuthoringRepository(() => store),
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

    test('inspect_target_page 校验 URL、触发人工过盾回调并返回精简 DOM', () async {
      String? manualUrl;
      final testBus = AppCommandBus(
        registry: AgentContextRegistry.forTesting(),
        queue: PendingActionQueue.forTesting(),
        dataSource: AgentDataSource(
          loadRules: () async => List<HikerRule>.from(store),
          loadHistory: ({int limit = 50}) async => const [],
          loadFavorites: () async => const [],
          executeHeadlessSearch: ({required rules, required keyword, required int limit}) async => const [],
          inspectTargetPage: ({required url, required mode, headers = const {}}) async {
            if (url.contains('challenge')) {
              return (
                statusCode: 403,
                finalUrl: url,
                html: '<html><title>Just a moment...</title><div class="cf-browser-verification"></div></html>',
              );
            }
            return (
              statusCode: 200,
              finalUrl: url,
              html:
                  '<html><title>列表</title><body><script>bad()</script><div class="card"><a href="/1">A</a></div></body></html>',
            );
          },
          onManualVerificationNeeded: (url, reason) async {
            manualUrl = url;
          },
        ),
      );
      final testServer = LocalAgentMcpServer(bus: testBus);
      await testServer.start(allowLan: true, pairingToken: 'inspect-token', preferredPort: 18393);
      try {
        final client = HttpClient();
        Future<(int, Map<String, dynamic>)> callTool(String name, Map<String, dynamic> args, {String? token}) async {
          final req = await client.postUrl(Uri.parse('http://127.0.0.1:${testServer.port}/mcp'));
          if (token != null) req.headers.set('Authorization', 'Bearer $token');
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'tools/call',
            'params': {'name': name, 'arguments': args},
          }));
          final res = await req.close();
          final body = await utf8.decodeStream(res);
          final parsed = body.trim().isEmpty ? <String, dynamic>{} : jsonDecode(body) as Map<String, dynamic>;
          final result = parsed['result'];
          final sc = result is Map && result['structuredContent'] is Map
              ? Map<String, dynamic>.from(result['structuredContent'] as Map)
              : parsed;
          return (res.statusCode, sc);
        }

        final (unauthCode, _) = await callTool('inspect_target_page', {'url': 'https://example.invalid'});
        expect(unauthCode, HttpStatus.unauthorized);

        final (_, badUrlRes) = await callTool(
          'inspect_target_page',
          {'url': 'ftp://bad.invalid'},
          token: 'inspect-token',
        );
        expect(badUrlRes['status'], 'ERROR');

        final (_, okRes) = await callTool(
          'inspect_target_page',
          {'url': 'https://example.invalid/ok', 'selector': '.card'},
          token: 'inspect-token',
        );
        expect(okRes['status'], 'OK');
        expect(okRes['data']['needsManualAction'], isFalse);
        expect(okRes['data']['matchedCount'], 1);
        expect(okRes['data']['domSnippet'], isNot(contains('bad()')));

        final (_, challengeRes) = await callTool(
          'inspect_target_page',
          {'url': 'https://example.invalid/challenge', 'mode': 'webview'},
          token: 'inspect-token',
        );
        expect(challengeRes['status'], 'OK');
        expect(challengeRes['data']['needsManualAction'], isTrue);
        expect(manualUrl, 'https://example.invalid/challenge');
      } finally {
        await testServer.stop();
      }
    });

    test('preview_rule_draft 阻断非法草稿并将合法草稿热推到总线而不写库', () async {
      final hotBus = HikerDraftHotReloadBus.forTesting();
      final previewHandlers = AgentRulePreviewHandlers(
        dataSource: bus.dataSource,
        hotReloadBus: hotBus,
      );

      final invalid = await previewHandlers.previewRuleDraft({
        'rule': {
          'title': '',
          'url': 'https://example.invalid',
          'find_rule': 'js:\nsetResult([',
        },
      });
      expect(invalid.status, AgentResultStatus.error);
      expect(hotBus.revision, 0);

      final initialStoreCount = store.length;
      final valid = await previewHandlers.previewRuleDraft({
        'rule': {
          'title': '热推测试规则',
          'url': 'https://example.invalid/home',
          'col_type': 'movie_2',
          'find_rule': 'js:\nsetResult([]);',
        },
        'entry': 'home',
      });
      expect(valid.status, AgentResultStatus.ok);
      expect(valid.data['persisted'], isFalse);
      expect(valid.data['revision'], 1);
      expect(valid.data['ackPoll'], equals({
        'tool': 'get_rule_debug_logs',
        'args': {'runId': valid.data['runId']},
      }));
      expect(hotBus.latest?.rule.title, '热推测试规则');
      expect(hotBus.latest?.rule.colType, 'movie_2');
      expect(store.length, initialStoreCount);
    });

    test('supports get_rule_dev_guide(examples) and MCP resources/list + resources/read', () async {
      final (initCode, initBody) = await httpReq('POST', '/mcp', token: 'rule-dev-token', jsonBody: {
        'jsonrpc': '2.0',
        'id': 20,
        'method': 'initialize',
        'params': {},
      });
      expect(initCode, 200);
      final initJson = jsonDecode(initBody) as Map<String, dynamic>;
      expect(initJson['result']['capabilities']['resources'], isA<Map>());

      final (listCode, listBody) = await httpReq('POST', '/mcp', token: 'rule-dev-token', jsonBody: {
        'jsonrpc': '2.0',
        'id': 21,
        'method': 'resources/list',
        'params': {},
      });
      expect(listCode, 200);
      final listJson = jsonDecode(listBody) as Map<String, dynamic>;
      final resources = (listJson['result']['resources'] as List).cast<Map<String, dynamic>>();
      expect(resources.length, greaterThanOrEqualTo(3));
      expect(resources.any((r) => r['uri'] == 'deepcloud://docs/hiker-rule-quickstart'), isTrue);

      final (readCode, readBody) = await httpReq('POST', '/mcp', token: 'rule-dev-token', jsonBody: {
        'jsonrpc': '2.0',
        'id': 22,
        'method': 'resources/read',
        'params': {'uri': 'deepcloud://docs/hiker-rule-quickstart'},
      });
      expect(readCode, 200);
      final readJson = jsonDecode(readBody) as Map<String, dynamic>;
      final contents = (readJson['result']['contents'] as List).cast<Map<String, dynamic>>();
      expect(contents.first['mimeType'], 'text/markdown');
      expect(contents.first['text'], contains('setResult(d)'));

      final (_, badReadBody) = await httpReq('POST', '/mcp', token: 'rule-dev-token', jsonBody: {
        'jsonrpc': '2.0',
        'id': 23,
        'method': 'resources/read',
        'params': {'uri': 'deepcloud://docs/not-exists'},
      });
      expect((jsonDecode(badReadBody) as Map)['error']['code'], -32602);

      final (_, guideBody) = await httpReq('POST', '/mcp', token: 'rule-dev-token', jsonBody: {
        'jsonrpc': '2.0',
        'id': 24,
        'method': 'tools/call',
        'params': {
          'name': 'get_rule_dev_guide',
          'arguments': {'topic': 'examples'},
        },
      });
      final guideResult = jsonDecode(guideBody)['result']['structuredContent'] as Map<String, dynamic>;
      final hikerHtmlExample = guideResult['data']['hikerExamples']['minimalHtmlRule'] as Map<String, dynamic>;
      final valRes = await bus.dispatch(AgentInvocation(
        tool: 'validate_rule',
        args: {'rule': hikerHtmlExample},
      ));
      expect(valRes.status, AgentResultStatus.ok);
      expect(valRes.data['valid'], isTrue);
    });
  });
}
