import 'dart:convert';
import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_hiker_http_bridge.dart';
import 'package:deepcloud_mobile/core/agent/agent_js_file_store.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/agent_server_lifecycle.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/hiker_legacy_52020_server.dart';
import 'package:deepcloud_mobile/core/agent/local_agent_mcp_server.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  group('Hiker 52020 Legacy Server, JS Plugin Store & CORS', () {
    late Directory tempJsDir;
    late List<HikerRule> store;
    late LocalAgentMcpServer mcpServer;
    late HikerLegacy52020Server legacyServer;
    var refreshedCount = 0;

    setUp(() async {
      tempJsDir = Directory.systemTemp.createTempSync('dc_52020_js_test_');
      refreshedCount = 0;
      store = [
        HikerRule(
          id: 'rule_52020_1',
          title: '旧端联调规则',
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
      final bridge = AgentHikerHttpBridge(
        bus: bus,
        jsFileStore: AgentJsFileStore(ruleFilesDirectoryOverride: tempJsDir.path),
        onRefreshRules: () async {
          refreshedCount++;
        },
      );
      mcpServer = LocalAgentMcpServer(bus: bus, hikerBridge: bridge);
      legacyServer = HikerLegacy52020Server(
        bus: bus,
        hikerBridge: bridge,
        requestDispatcher: mcpServer.handleHttpRequest,
      );
      await mcpServer.start(allowLan: true, pairingToken: 'tok-52020', preferredPort: 18480);
      await legacyServer.start(allowLan: true, preferredPort: 52480);
    });

    tearDown(() async {
      await legacyServer.stop();
      await mcpServer.stop();
      AppSettings.debugVarWriterOverride = null;
      await AppSettings.instance.setEnableHiker52020Server(false);
      await AppSettings.instance.setEnableLanAgentBridge(false);
      if (tempJsDir.existsSync()) {
        tempJsDir.deleteSync(recursive: true);
      }
    });

    Future<(int, String, HttpHeaders)> sendReq(
      int port,
      String method,
      String path, {
      String? token,
      Map<String, dynamic>? body,
    }) async {
      final client = HttpClient();
      try {
        final req = await client.openUrl(method, Uri.parse('http://127.0.0.1:$port$path'));
        if (token != null) req.headers.set('Authorization', 'Bearer $token');
        if (body != null) {
          req.headers.contentType = ContentType.json;
          req.write(jsonEncode(body));
        }
        final resp = await req.close();
        final text = await utf8.decoder.bind(resp).join();
        return (resp.statusCode, text, resp.headers);
      } finally {
        client.close(force: true);
      }
    }

    test('AgentJsFileStore validates paths safely and persists .js files', () {
      final jsStore = AgentJsFileStore(ruleFilesDirectoryOverride: tempJsDir.path);
      expect(AgentJsFileStore.normalizeSafeJsName('../secret.js'), isNull);
      expect(AgentJsFileStore.normalizeSafeJsName('/etc/passwd'), isNull);
      expect(AgentJsFileStore.normalizeSafeJsName('evil.exe'), isNull);
      expect(AgentJsFileStore.normalizeSafeJsName('helper'), 'helper.js');

      final saveRes = jsStore.saveJsContent('common', 'exports.v = 1;');
      expect(saveRes.success, isTrue);
      expect(saveRes.name, 'common.js');
      expect(jsStore.saveJsContent('js/sub.js', 'exports.sub = 2;').success, isTrue);

      expect(jsStore.listJsTitles(), containsAll(['common.js', 'js/sub.js']));
      expect(jsStore.readJsContent('common.js'), 'exports.v = 1;');
      expect(jsStore.readJsContent('missing.js'), '');
    });

    test('18100 allows CORS OPTIONS preflight and guards JS & refresh APIs behind Bearer token', () async {
      final (optStatus, _, optHeaders) = await sendReq(mcpServer.port, 'OPTIONS', '/api/agent/invoke');
      expect(optStatus, HttpStatus.noContent);
      expect(optHeaders.value('access-control-allow-origin'), '*');

      final (unauthJs, _, unauthHeaders) = await sendReq(mcpServer.port, 'GET', '/getAllJsTitles');
      expect(unauthJs, HttpStatus.unauthorized);
      expect(unauthHeaders.value('access-control-allow-origin'), '*');

      final (saveStatus, saveBody, _) = await sendReq(
        mcpServer.port,
        'POST',
        '/saveJs',
        token: 'tok-52020',
        body: {'name': 'bridge.js', 'content': 'exports.ok = true;'},
      );
      expect(saveStatus, HttpStatus.ok);
      expect(jsonDecode(saveBody)['isSuccess'], isTrue);

      final (listStatus, listBody, _) = await sendReq(
        mcpServer.port,
        'GET',
        '/getAllJsTitles',
        token: 'tok-52020',
      );
      expect(listStatus, HttpStatus.ok);
      expect(jsonDecode(listBody), contains('bridge.js'));
    });

    test('52020 serves Web IDE at /, /test, /refreshRules, JS endpoints & MCP invoke without token', () async {
      final (rootCode, rootHtml, _) = await sendReq(legacyServer.port, 'GET', '/');
      expect(rootCode, HttpStatus.ok);
      expect(rootHtml, contains('JS 插件文件'));
      expect(rootHtml, contains('刷新客户端'));

      final (pingCode, pingText, _) = await sendReq(legacyServer.port, 'GET', '/test');
      expect(pingCode, HttpStatus.ok);
      expect(pingText, 'ok');

      final (refCode, refBody, _) = await sendReq(legacyServer.port, 'POST', '/refreshRules');
      expect(refCode, HttpStatus.ok);
      expect(jsonDecode(refBody)['isSuccess'], isTrue);
      expect(refreshedCount, 1);

      final (badSaveCode, badSaveBody, _) = await sendReq(
        legacyServer.port,
        'POST',
        '/saveJs',
        body: {'name': '../../escape.js', 'content': 'x'},
      );
      expect(badSaveCode, HttpStatus.badRequest);
      expect(jsonDecode(badSaveBody)['isSuccess'], isFalse);

      final (okSaveCode, _, saveHeaders) = await sendReq(
        legacyServer.port,
        'POST',
        '/saveJs',
        body: {'name': 'util.js', 'content': 'function hi(){return 42;}'},
      );
      expect(okSaveCode, HttpStatus.ok);
      expect(saveHeaders.value('access-control-allow-origin'), '*');

      final (readCode, readBody, _) = await sendReq(
        legacyServer.port,
        'GET',
        '/getJsContent?name=util.js',
      );
      expect(readCode, HttpStatus.ok);
      expect(readBody, 'function hi(){return 42;}');

      final (agentCode, agentBody, _) = await sendReq(
        legacyServer.port,
        'POST',
        '/api/agent/invoke',
        body: {'tool': 'list_rules', 'args': {}},
      );
      expect(agentCode, HttpStatus.ok);
      expect(jsonDecode(agentBody)['status'], 'OK');
    });

    test('AgentServerLifecycle toggles 52020 opt-in server cleanly alongside MCP server', () async {
      AppSettings.debugVarWriterOverride = (_, __) async {};
      await AppSettings.instance.setEnableAgentMcpServer(true);
      await AppSettings.instance.setEnableLanAgentBridge(false);
      await AppSettings.instance.setEnableHiker52020Server(false);

      final lifecycleLegacy = HikerLegacy52020Server(bus: legacyServer.bus);
      final lifecycle = AgentServerLifecycle(
        server: mcpServer,
        legacy52020Server: lifecycleLegacy,
        settings: AppSettings.instance,
      );

      await lifecycle.handleLifecycleState(AppLifecycleState.resumed);
      expect(AppSettings.instance.enableHiker52020Server, isFalse);
      expect(lifecycleLegacy.isRunning, isFalse);

      await AppSettings.instance.setEnableHiker52020Server(true);
      await lifecycle.syncServerState();
      expect(lifecycleLegacy.isRunning, isTrue);

      await lifecycle.handleLifecycleState(AppLifecycleState.paused);
      expect(lifecycleLegacy.isRunning, isFalse);

      await AppSettings.instance.setEnableHiker52020Server(false);
      await lifecycle.handleLifecycleState(AppLifecycleState.resumed);
      expect(lifecycleLegacy.isRunning, isFalse);
      await lifecycleLegacy.stop();
    });
  });
}
