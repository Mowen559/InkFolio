import 'package:deepcloud_mobile/core/agent/agent_models.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/local_agent_mcp_server.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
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
  });
}
