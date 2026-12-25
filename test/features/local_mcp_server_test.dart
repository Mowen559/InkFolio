import 'package:deepcloud_mobile/core/agent/agent_models.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/local_agent_mcp_server.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/logging/error_log_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  group('LocalAgentMcpServer', () {
    late AppCommandBus bus;
    late LocalAgentMcpServer server;

    setUp(() {
      final registry = AgentContextRegistry.forTesting();
      registry.register(const AgentPageHandle(
        token: 'home',
        route: '/',
        ruleTitle: '测试规则',
      ));
      bus = AppCommandBus(
        registry: registry,
        queue: PendingActionQueue.forTesting(),
        dataSource: AgentDataSource(
          loadRules: () async => [HikerRule(id: 'r1', title: '测试规则', url: 'https://example.com')],
          loadHistory: ({int limit = 50}) async => const [],
          loadFavorites: () async => const [],
          executeHeadlessSearch: ({required rules, required keyword, required limit}) async => const [],
        ),
      );
      server = LocalAgentMcpServer(bus: bus);
    });

    tearDown(() async {
      await server.stop();
    });

    Future<({int statusCode, String body})> postJson(
      int port,
      String path,
      Map<String, dynamic> body, {
      String? bearerToken,
    }) async {
      final client = HttpClient();
      try {
        final req = await client.post('127.0.0.1', port, path);
        req.headers.contentType = ContentType.json;
        if (bearerToken != null) {
          req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $bearerToken');
        }
        req.write(jsonEncode(body));
        final resp = await req.close();
        final respBody = await utf8.decoder.bind(resp).join();
        return (statusCode: resp.statusCode, body: respBody);
      } finally {
        client.close(force: true);
      }
    }

    test('binds to 127.0.0.1 by default and serves MCP tools/list & tools/call', () async {
      await server.start(allowLan: false, preferredPort: 18310);
      expect(server.isRunning, isTrue);
      expect(server.bindAddress, '127.0.0.1');

      final listResp = await postJson(server.port, '/mcp', {
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/list',
      });
      expect(listResp.statusCode, 200);
      final listBody = jsonDecode(listResp.body) as Map<String, dynamic>;
      final tools = listBody['result']['tools'] as List;
      expect(tools.length, AgentToolCatalog.tools.length);
      expect(tools.map((t) => t['name']), contains('patch_rule_draft'));
      final toolNames = tools.map((e) => (e as Map)['name']).toList();
      expect(
        toolNames,
        containsAll([
          'get_rule',
          'validate_rule',
          'test_rule_draft',
          'get_rule_debug_logs',
          'get_rule_dev_guide',
          'generate_deep_app',
          'list_host_capabilities',
          'save_rule',
          'inspect_target_page',
          'preview_rule_draft',
          'open_rule_editor',
          'preview_deep_app',
        ]),
      );

      final callResp = await postJson(server.port, '/mcp', {
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/call',
        'params': {'name': 'get_app_context', 'arguments': {}},
      });
      expect(callResp.statusCode, 200);
      final callBody = jsonDecode(callResp.body) as Map<String, dynamic>;
      expect(callBody['result']['structuredContent']['data']['ruleTitle'], '测试规则');
    });

    test('enforces Bearer token authentication (401 vs 200) when LAN mode is enabled', () async {
      await server.start(allowLan: true, pairingToken: 'secret-token-123', preferredPort: 18320);
      expect(server.bindAddress, '0.0.0.0');

      final unauthResp = await postJson(server.port, '/api/agent/invoke', {
        'tool': 'get_app_context',
      });
      expect(unauthResp.statusCode, 401);

      final authResp = await postJson(
        server.port,
        '/api/agent/invoke',
        {'tool': 'get_app_context'},
        bearerToken: 'secret-token-123',
      );
      expect(authResp.statusCode, 200);
      final body = jsonDecode(authResp.body) as Map<String, dynamic>;
      expect(body['status'], 'OK');
      expect(body['data']['ruleTitle'], '测试规则');
    });

    test('ranks RFC1918 LAN IPs and builds full LAN MCP endpoint without placeholder', () async {
      final ranked = LocalAgentMcpServer.rankLanIps([
        '169.254.12.34',
        '127.0.0.1',
        '172.20.10.2',
        '10.0.0.8',
        '192.168.1.88',
        '192.168.1.88',
        '0.0.0.0',
      ]);
      expect(ranked, ['192.168.1.88', '10.0.0.8', '172.20.10.2']);

      await server.start(allowLan: true, pairingToken: 'secret-token-123', preferredPort: 18330);
      expect(server.mcpEndpoint.contains('<本机局域网IP>'), isFalse);
      expect(
        server.buildEndpointUrl(lanIp: '192.168.1.88', allowLanOverride: true),
        'http://192.168.1.88:${server.port}/mcp',
      );
      expect(
        server.buildEndpointUrl(allowLanOverride: false),
        'http://127.0.0.1:${server.port}/mcp',
      );
    });

    test('handles JSON-RPC notifications with 202 Accepted and responds to ping', () async {
      await server.start(allowLan: false, preferredPort: 18350);

      for (final notif in [
        {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
        {'jsonrpc': '2.0', 'method': 'notifications/cancelled', 'params': {'requestId': 9}},
      ]) {
        final resp = await postJson(server.port, '/mcp', notif);
        expect(resp.statusCode, 202);
        expect(resp.body, isEmpty);
      }

      final pingResp = await postJson(server.port, '/mcp', {
        'jsonrpc': '2.0',
        'id': 99,
        'method': 'ping',
      });
      expect(pingResp.statusCode, 200);
      final pingBody = jsonDecode(pingResp.body) as Map<String, dynamic>;
      expect(pingBody['result'], equals({}));

      final listResp = await postJson(server.port, '/mcp', {
        'jsonrpc': '2.0',
        'id': 100,
        'method': 'tools/list',
      });
      final tools = (jsonDecode(listResp.body)['result']['tools'] as List).cast<Map<String, dynamic>>();
      final saveTool = tools.firstWhere((t) => t['name'] == 'save_rule');
      final testTool = tools.firstWhere((t) => t['name'] == 'test_rule_draft');
      final patchTool = tools.firstWhere((t) => t['name'] == 'patch_rule_draft');
      expect((saveTool['inputSchema']['properties']['ops']['items']['properties'] as Map).keys, containsAll(['op', 'path', 'value']));
      expect((patchTool['inputSchema']['properties']['ops']['items']['properties'] as Map).keys, containsAll(['op', 'path', 'value']));
      expect(
        (testTool['inputSchema']['properties']['assertions']['properties'] as Map).keys,
        containsAll(['minItems', 'requiredFields', 'allowedUrlSchemes', 'contains', 'distinctFromCase', 'identityField']),
      );
      expect(
        (testTool['inputSchema']['properties']['cases']['items']['properties'] as Map).keys,
        containsAll(['id', 'entry', 'keyword', 'pipeline', 'assertions']),
      );

      final initResp = await postJson(server.port, '/mcp', {
        'jsonrpc': '2.0',
        'id': 101,
        'method': 'initialize',
        'params': {},
      });
      final initResult = jsonDecode(initResp.body)['result'] as Map<String, dynamic>;
      expect(initResult['capabilities']['prompts'], isA<Map>());
      expect(initResult['instructions'], contains('external_ui_blocks'));
      expect(initResult['instructions'], contains('ackPoll'));

      final promptsResp = await postJson(server.port, '/mcp', {
        'jsonrpc': '2.0',
        'id': 102,
        'method': 'prompts/list',
      });
      final prompts = (jsonDecode(promptsResp.body)['result']['prompts'] as List).cast<Map<String, dynamic>>();
      expect(prompts.length, 4);
      expect(
        prompts.map((p) => p['name']),
        containsAll(['create_deep_app_v3', 'compose_cross_app_blocks', 'debug_hiker_rule', 'diagnose_client_errors']),
      );

      final getPromptResp = await postJson(server.port, '/mcp', {
        'jsonrpc': '2.0',
        'id': 103,
        'method': 'prompts/get',
        'params': {
          'name': 'compose_cross_app_blocks',
          'arguments': {'providerId': 'toolkit-ui-blocks-hub', 'pageGoal': '看板'},
        },
      });
      final promptText = jsonDecode(getPromptResp.body)['result']['messages'][0]['content']['text'] as String;
      expect(promptText, contains('toolkit-ui-blocks-hub'));
      expect(promptText, contains('看板'));

      final badPromptResp = await postJson(server.port, '/mcp', {
        'jsonrpc': '2.0',
        'id': 104,
        'method': 'prompts/get',
        'params': {'name': 'not_exists'},
      });
      expect(jsonDecode(badPromptResp.body)['error']['code'], -32602);
    });

    test('exposes error log paths in get_app_context, get_error_logs tool, and MCP resource', () async {
      final tempDir = await Directory.systemTemp.createTemp('dc_flutter_mcp_errlog_');
      final errServer = LocalAgentMcpServer(
        bus: AppCommandBus(
          registry: AgentContextRegistry.forTesting(),
          queue: PendingActionQueue.forTesting(),
          dataSource: AgentDataSource(
            loadRules: () async => const [],
            loadHistory: ({int limit = 50}) async => const [],
            loadFavorites: () async => const [],
            executeHeadlessSearch: ({required rules, required keyword, required limit}) async => const [],
          ),
          errorLogService: ErrorLogService.forTesting(logDir: tempDir.path),
        ),
      );
      try {
        final svc = errServer.bus.errorLogService!;
        svc.logError('[Player] libmpv crash Authorization: Bearer tok_secret_123');
        svc.logError('[Player] retry Bearer tok_standalone_456');
        svc.logError('[Network] normal info password=my_pw');

        await errServer.start(allowLan: false, preferredPort: 18340);

        final ctxResp = await postJson(errServer.port, '/mcp', {
          'jsonrpc': '2.0',
          'id': 10,
          'method': 'tools/call',
          'params': {'name': 'get_app_context', 'arguments': {}},
        });
        expect(ctxResp.statusCode, 200);
        final ctxData = jsonDecode(ctxResp.body)['result']['structuredContent']['data'] as Map<String, dynamic>;
        final logsMeta = ctxData['logs'] as Map<String, dynamic>;
        expect(logsMeta['logDir'], tempDir.path);
        expect(logsMeta['todayExists'], isTrue);
        expect(logsMeta['todayErrorLogPath'], p.join(tempDir.path, 'error-${ErrorLogService.formatDateKey(DateTime.now())}.log'));
        expect(logsMeta['fileCount'], 1);

        final errResp = await postJson(errServer.port, '/mcp', {
          'jsonrpc': '2.0',
          'id': 11,
          'method': 'tools/call',
          'params': {
            'name': 'get_error_logs',
            'arguments': {'keyword': 'libmpv', 'tailLines': 20},
          },
        });
        expect(errResp.statusCode, 200);
        final errData = jsonDecode(errResp.body)['result']['structuredContent']['data'] as Map<String, dynamic>;
        expect(errData['exists'], isTrue);
        expect(errData['redacted'], isTrue);
        expect(errData['returnedLines'], 1);
        final lines = (errData['lines'] as List).cast<String>();
        expect(lines.first, contains('Authorization=[REDACTED]'));
        expect(lines.first, isNot(contains('tok_secret_123')));

        final badDateResp = await postJson(errServer.port, '/mcp', {
          'jsonrpc': '2.0',
          'id': 12,
          'method': 'tools/call',
          'params': {
            'name': 'get_error_logs',
            'arguments': {'date': '../../etc/passwd'},
          },
        });
        final badBody = jsonDecode(badDateResp.body)['result']['structuredContent'] as Map<String, dynamic>;
        expect(badBody['status'], 'ERROR');
        expect(badBody['errorCode'], 'INVALID_ARGS');

        final resListResp = await postJson(errServer.port, '/mcp', {
          'jsonrpc': '2.0',
          'id': 13,
          'method': 'resources/list',
        });
        final uris = (jsonDecode(resListResp.body)['result']['resources'] as List)
            .map((e) => (e as Map)['uri'])
            .toList();
        expect(uris, contains('deepcloud://logs/error/today'));

        final resReadResp = await postJson(errServer.port, '/mcp', {
          'jsonrpc': '2.0',
          'id': 14,
          'method': 'resources/read',
          'params': {'uri': 'deepcloud://logs/error/today'},
        });
        final mdText = jsonDecode(resReadResp.body)['result']['contents'][0]['text'] as String;
        expect(mdText, contains(tempDir.path));
        expect(mdText, contains('password=[REDACTED]'));
        expect(mdText, isNot(contains('my_pw')));
      } finally {
        await errServer.stop();
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });
  });
}
