import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/local_agent_mcp_server.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';

void main() {
  late LocalAgentMcpServer server;
  var writes = 0;
  setUp(() async {
    writes = 0;
    ContributionRegistry.instance.resetAllForTest();
    server = LocalAgentMcpServer(
        bus: AppCommandBus(
            registry: AgentContextRegistry.forTesting(),
            queue: PendingActionQueue.forTesting(),
            dataSource: AgentDataSource(
                loadRules: () async => [],
                loadHistory: ({int limit = 50}) async => [],
                loadFavorites: () async => [],
                executeHeadlessSearch: (
                        {required rules,
                        required keyword,
                        required int limit}) async =>
                    [],
                saveRule: (rule) async {
                  writes++;
                  return rule;
                })));
    await server.start(preferredPort: 0);
  });
  tearDown(() async {
    await server.stop();
    ContributionRegistry.instance.resetAllForTest();
  });
  Future<Map<String, dynamic>> rpc(
      String method, Map<String, dynamic> params) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse(server.mcpEndpoint));
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(
          {'jsonrpc': '2.0', 'id': 1, 'method': method, 'params': params}));
      final res = await req.close();
      return Map<String, dynamic>.from(
          jsonDecode(await utf8.decoder.bind(res).join()) as Map);
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<String, dynamic>> tool(Map<String, dynamic> args) async =>
      (await rpc('tools/call', {
        'name': 'list_host_capabilities',
        'arguments': {'category': 'ui_assets', ...args}
      }))['result']['structuredContent'];
  test('U12/U13 真实MCP schema与列表/详情/指南/Resource一致，零写库', () async {
    final tools = (await rpc('tools/list', {}))['result']['tools'] as List;
    final props = tools.firstWhere(
            (t) => t['name'] == 'list_host_capabilities')['inputSchema']
        ['properties'];
    expect(props['category']['enum'],
        containsAll(['ui', 'authoring', 'ui_assets']));
    expect(
        (props as Map).keys,
        containsAll([
          'assetId',
          'assetKind',
          'dslVersion',
          'platform',
          'inputMode',
          'verifiedOnly',
          'cursor',
          'limit'
        ]));
    final guideSchema = tools.firstWhere(
        (t) => t['name'] == 'get_rule_dev_guide')['inputSchema']['properties'];
    expect(guideSchema['topic']['enum'], contains('ui_assets'));
    final list = await tool({'assetKind': 'block'});
    expect(list['status'], 'OK');
    expect(list['data']['total'], 24);
    final a = await tool({'assetId': 'block:poster-grid'});
    expect(a['data']['asset']['schemaCoverage'], 'complete');
    final guide = await rpc('tools/call', {
      'name': 'get_rule_dev_guide',
      'arguments': {'topic': 'ui_assets'}
    });
    expect(guide['result']['structuredContent']['data']['contract'],
        'ui-assets-v1');
    final resource = await rpc(
        'resources/read', {'uri': 'deepcloud://docs/ui-asset-catalog'});
    expect(resource['result']['contents'][0]['text'],
        contains('contributes.uiAssets'));
    expect(writes, 0);
  });
  test('U03/U09/U10 真实MCP机器错误与分页不包成成功', () async {
    expect(
        (await tool({'assetId': 'missing'}))['errorCode'], 'ASSET_NOT_FOUND');
    expect((await tool({'dslVersion': 'v9'}))['errorCode'],
        'ASSET_VERSION_UNSUPPORTED');
    expect((await tool({'limit': 51}))['errorCode'], 'INVALID_ARGS');
    final first = (await tool({'limit': 2}))['data'];
    expect(
        (await tool(
            {'query': '变更', 'cursor': first['nextCursor']}))['errorCode'],
        'ASSET_CURSOR_STALE');
    expect(
        (await tool({
          'platform': 'android',
          'inputMode': 'remote',
          'verifiedOnly': true
        }))['data']['total'],
        0);
    expect(writes, 0);
  });
  test('U21/U22 提供方注册/卸载后同一HTTP服务动态可见', () async {
    final reg = ContributionRegistry.instance;
    reg.registerDeepApp(DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'tools', 'name': '场景', 'version': 1, 'entryPage': 'home'},
      'pages': {
        'home': {
          'root': {'id': 'home', 'type': 'Page'}
        }
      },
      'contributes': {
        'uiAssets': [
          {
            'id': 'banner',
            'kind': 'composite',
            'title': '新场景',
            'template': {
              'id': 'banner',
              'type': 'Text',
              'props': {'text': '新场景'}
            }
          }
        ]
      }
    }));
    final a = await tool({'assetId': 'provider:tools:component:banner'});
    expect(a['status'], 'OK');
    expect(a['data']['asset']['source']['providerId'], 'tools');
    reg.unregisterPackage('tools');
    expect(
        (await tool(
            {'assetId': 'provider:tools:component:banner'}))['errorCode'],
        'ASSET_NOT_FOUND');
    expect(writes, 0);
  });
}
