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
  group('Hiker Web Rule Editor HTTP Server (/ruleEdit)', () {
    late List<HikerRule> store;
    late LocalAgentMcpServer server;

    setUp(() async {
      store = [
        HikerRule(
          id: 'web_rule_1',
          title: 'Web测试规则',
          url: 'https://example.invalid',
          colType: 'movie_3',
          findRule: 'js:\nsetResult([]);',
        ),
      ];
      final bus = AppCommandBus(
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
        ),
      );
      server = LocalAgentMcpServer(bus: bus);
      await server.start(allowLan: true, pairingToken: 'web-secret-999', preferredPort: 18410);
    });

    tearDown(() async => server.stop());

    Future<(int, String, String?)> sendReq(
      String method,
      String path, {
      String? token,
      Map<String, dynamic>? body,
    }) async {
      final client = HttpClient();
      try {
        final req = await client.openUrl(method, Uri.parse('http://127.0.0.1:${server.port}$path'));
        if (token != null) req.headers.set('Authorization', 'Bearer $token');
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(body));
        }
        final resp = await req.close();
        final text = await utf8.decoder.bind(resp).join();
        return (resp.statusCode, text, resp.headers.contentType?.mimeType);
      } finally {
        client.close(force: true);
      }
    }

    test('serves static /ruleEdit and /rule-editor HTML shells without exposing rule data before auth', () async {
      final (c1, html1, mime1) = await sendReq('GET', '/ruleEdit');
      expect(c1, HttpStatus.ok);
      expect(mime1, 'text/html');
      expect(html1, contains('双轨规则 Web IDE'));
      expect(html1, contains('generate_deep_app'));
      expect(html1, isNot(contains('Web测试规则')));

      final (c2, html2, mime2) = await sendReq('GET', '/rule-editor');
      expect(c2, HttpStatus.ok);
      expect(mime2, 'text/html');
      expect(html2, contains('DeepPage DSL'));

      // 局域网模式下所有数据读写与保存接口严格受 Bearer Token 保护
      final unauthTitles = await sendReq('GET', '/getAllRuleTitles');
      expect(unauthTitles.$1, HttpStatus.unauthorized);

      final unauthSave = await sendReq('POST', '/saveRule', body: {'title': '偷写'});
      expect(unauthSave.$1, HttpStatus.unauthorized);

      final authSave = await sendReq('POST', '/saveRule', token: 'web-secret-999', body: {
        'title': 'Web保存新规则',
        'url': 'hiker://empty',
        'version': 4,
        'find_rule': 'js:\nsetResult([]);',
      });
      expect(authSave.$1, HttpStatus.ok);
      expect((jsonDecode(authSave.$2) as Map)['isSuccess'], isTrue);
      expect(store.any((r) => r.title == 'Web保存新规则' && r.version == '4'), isTrue);
    });

    test('builds clean LAN and loopback Web IDE URLs with optional token param', () {
      expect(
        server.buildWebEditorUrl(lanIp: '192.168.1.66', allowLanOverride: true),
        'http://192.168.1.66:${server.port}/ruleEdit',
      );
      expect(
        server.buildWebEditorUrl(lanIp: '192.168.1.66', allowLanOverride: true, token: 'abc 123'),
        'http://192.168.1.66:${server.port}/ruleEdit?token=abc+123',
      );
      expect(
        server.buildWebEditorUrl(allowLanOverride: false, token: 'ignored'),
        'http://127.0.0.1:${server.port}/ruleEdit',
      );
    });
  });
}
