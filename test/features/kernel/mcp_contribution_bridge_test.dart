import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/local_agent_mcp_server.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/kernel/mcp_contribution_bridge.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_hiker_provider_invoker.dart';
import 'package:deepcloud_mobile/core/rules/hiker_rule_draft_runner.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

Future<Map<String, dynamic>> _postMcp(int port, Map<String, dynamic> body) async {
  final client = HttpClient();
  try {
    final req = await client.post('127.0.0.1', port, '/mcp');
    req.headers.contentType = ContentType.json;
    req.write(jsonEncode(body));
    final resp = await req.close();
    final text = await utf8.decoder.bind(resp).join();
    return jsonDecode(text) as Map<String, dynamic>;
  } finally {
    client.close(force: true);
  }
}

void main() {
  test('LocalAgentMcpServer 动态暴露小程序 MCP 工具、解决重名冲突、支持调用与超时熔断', () async {
    final reg = ContributionRegistry.instance..resetAllForTest();
    final mcpBridge = McpContributionBridge.instance;
    mcpBridge.executionTimeout = const Duration(milliseconds: 120);
    mcpBridge.deepAppExecutorOverride = (appId, pipeline, args) async {
      if (pipeline == 'slowPipe') {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        return {'never': true};
      }
      return {'appId': appId, 'pipeline': pipeline, 'echo': args['q']};
    };

    reg.registerDeepApp(DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'pdf-pro', 'name': 'PDF Pro', 'version': 1, 'entryPage': 'home'},
      'pipelines': {
        'extractOutline': {'steps': [{'op': 'hostQuery', 'target': 'appPrefs'}]},
        'slowPipe': {'steps': [{'op': 'hostQuery', 'target': 'appPrefs'}]},
      },
      'contributes': {
        'mcpTools': [
          {'name': 'pdf_outline', 'description': '提取目录', 'pipeline': 'extractOutline'},
          {'name': 'list_rules', 'description': '与内置重名触发命名空间消解', 'pipeline': 'extractOutline'},
          {'name': 'slow_op', 'description': '模拟超时', 'pipeline': 'slowPipe'},
        ],
      },
      'pages': {'home': {'title': '首页', 'root': {'id': 'r', 'type': 'Page'}}},
    }));

    final bus = AppCommandBus(
      registry: AgentContextRegistry.instance,
      queue: PendingActionQueue.instance,
      dataSource: AgentDataSource(
        loadRules: () async => const [],
        loadHistory: ({int limit = 50}) async => const [],
        loadFavorites: () async => const [],
        executeHeadlessSearch: ({required rules, required keyword, required limit}) async => const [],
      ),
    );
    final server = LocalAgentMcpServer(bus: bus);
    await server.start(preferredPort: 18210);

    try {
      // 1. tools/list 自动包含贡献工具且重名工具已消解为 pdf-pro__list_rules
      final listResp = await _postMcp(server.port, {'jsonrpc': '2.0', 'id': 1, 'method': 'tools/list'});
      final tools = (listResp['result']['tools'] as List).cast<Map<String, dynamic>>();
      final names = tools.map((t) => t['name'].toString()).toSet();
      expect(names, contains('pdf_outline'));
      expect(names, contains('pdf-pro__list_rules'));
      expect(names, contains('list_rules'));

      // 2. tools/call 正常调用贡献工具
      final callResp = await _postMcp(server.port, {
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/call',
        'params': {'name': 'pdf_outline', 'arguments': {'q': '第一章'}},
      });
      expect(callResp['result']['isError'], isFalse);
      expect(callResp['result']['structuredContent']['data']['echo'], '第一章');

      // 3. 超时熔断保护不拖垮网关
      final timeoutResp = await _postMcp(server.port, {
        'jsonrpc': '2.0',
        'id': 3,
        'method': 'tools/call',
        'params': {'name': 'slow_op', 'arguments': {}},
      });
      expect(timeoutResp['result']['isError'], isTrue);
      expect(timeoutResp['result']['structuredContent']['errorCode'], 'TOOL_EXECUTION_TIMEOUT');

      // 4. 禁用小程序后工具从 MCP 列表同步注销
      await reg.setPackageEnabled('pdf-pro', false);
      final afterDisable = await _postMcp(server.port, {'jsonrpc': '2.0', 'id': 4, 'method': 'tools/list'});
      final afterNames = (afterDisable['result']['tools'] as List).map((t) => t['name']).toSet();
      expect(afterNames.contains('pdf_outline'), isFalse);
    } finally {
      mcpBridge.executionTimeout = const Duration(seconds: 15);
      mcpBridge.deepAppExecutorOverride = null;
      await server.stop();
    }
  });

  test('DslHikerProviderInvoker.syncHikerRules 绑定 mcpExecutor 并支持结构化调用与 sniff 阻断', () async {
    final reg = ContributionRegistry.instance..resetAllForTest();
    DslHikerProviderInvoker.debugMcpDraftRunnerOverride = ({
      required rule,
      required entry,
      targetUrl,
      keyword = '',
      pagePath,
      page = 1,
      timeout = const Duration(seconds: 25),
    }) async {
      final items = List.generate(
        55,
        (i) => RuleItem(title: 'Item $i', url: 'https://example.invalid/$i'),
      );
      return HikerRuleDraftRunResult(
        success: true,
        entry: entry,
        resolvedUrl: targetUrl ?? rule.url,
        durationMs: 12,
        items: items,
        logs: ['ok:$keyword'],
      );
    };

    final bus = AppCommandBus(
      registry: AgentContextRegistry.forTesting(),
      queue: PendingActionQueue.forTesting(),
      dataSource: AgentDataSource(
        loadRules: () async => const [],
        loadHistory: ({int limit = 50}) async => const [],
        loadFavorites: () async => const [],
        executeHeadlessSearch: ({required rules, required keyword, required limit}) async => const [],
      ),
    );
    final server = LocalAgentMcpServer(bus: bus);
    await server.start(preferredPort: 18215);

    try {
      DslHikerProviderInvoker.syncHikerRules([
        HikerRule(
          id: 'rule_demo_mcp',
          title: '中立测试规则',
          url: 'https://example.invalid/home',
          findRule: 'js:setResult([])',
          searchUrl: 'https://example.invalid/search?q=**',
          searchFind: 'js:setResult([])',
        ),
      ]);

      final okResp = await _postMcp(server.port, {
        'jsonrpc': '2.0',
        'id': 1,
        'method': 'tools/call',
        'params': {
          'name': 'hiker_rule_rule_demo_mcp',
          'arguments': {'evalType': 'search', 'keyword': 'test'},
        },
      });
      expect(okResp['result']['isError'], isFalse);
      final data = okResp['result']['structuredContent']['data'] as Map<String, dynamic>;
      expect(data['ruleId'], 'rule_demo_mcp');
      expect(data['entry'], 'search');
      expect((data['items'] as List).length, 50);
      expect(data['itemsTruncated'], isTrue);

      final sniffResp = await _postMcp(server.port, {
        'jsonrpc': '2.0',
        'id': 2,
        'method': 'tools/call',
        'params': {
          'name': 'hiker_rule_rule_demo_mcp',
          'arguments': {'evalType': 'sniff'},
        },
      });
      expect(sniffResp['result']['isError'], isTrue);
      expect(sniffResp['result']['structuredContent']['message'], contains('inspect_target_page'));
    } finally {
      DslHikerProviderInvoker.debugMcpDraftRunnerOverride = null;
      reg.resetAllForTest();
      await server.stop();
    }
  });
}
