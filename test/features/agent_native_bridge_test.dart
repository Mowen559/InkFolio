import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_models.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/native_agent_bridge.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NativeAgentBridge', () {
    test('parses all deepcloud://agent DeepLink actions into direct invocations', () {
      final search = NativeAgentBridge.parseDeepLinkUri(
        Uri.parse('deepcloud://agent/search?keyword=%E5%87%A1%E4%BA%BA&rule=%E6%B5%8B%E8%AF%95'),
      );
      expect(search?.tool, 'open_search');
      expect(search?.args['keyword'], '凡人');
      expect(search?.args['ruleTitle'], '测试');
      expect(search?.channelMode, AgentChannelMode.direct);

      final switchRule = NativeAgentBridge.parseDeepLinkUri(
        Uri.parse('deepcloud://agent/switch_rule?name=%E6%9E%AB%E5%8F%B6'),
      );
      expect(switchRule?.tool, 'switch_rule');
      expect(switchRule?.args['name'], '枫叶');

      final scroll = NativeAgentBridge.parseDeepLinkUri(
        Uri.parse('deepcloud://agent/scroll?direction=up&ratio=0.5'),
      );
      expect(scroll?.tool, 'scroll_view');
      expect(scroll?.args['direction'], 'up');
      expect(scroll?.args['ratio'], 0.5);

      final nav = NativeAgentBridge.parseDeepLinkUri(Uri.parse('deepcloud://agent/home'));
      expect(nav?.tool, 'navigate');
      expect(nav?.args['action'], 'home');

      final ep = NativeAgentBridge.parseDeepLinkUri(
        Uri.parse('deepcloud://agent/play_episode?ep=%E7%AC%AC%E4%BA%94%E9%9B%86'),
      );
      expect(ep?.tool, 'play_episode');
      expect(ep?.args['ep'], '第五集');

      final fav = NativeAgentBridge.parseDeepLinkUri(Uri.parse('deepcloud://agent/favorite?mode=add'));
      expect(fav?.tool, 'toggle_favorite');
      expect(fav?.args['mode'], 'add');

      final resume = NativeAgentBridge.parseDeepLinkUri(
        Uri.parse('deepcloud://agent/resume?title=%E5%BA%86%E4%BD%99%E5%B9%B4'),
      );
      expect(resume?.tool, 'resume_history');
      expect(resume?.args['title'], '庆余年');

      expect(NativeAgentBridge.parseDeepLinkUri(Uri.parse('https://example.com')), isNull);
    });

    test('dispatches MethodChannel onDeepLink, onAgentCall, and onMediaCommand', () async {
      final queue = PendingActionQueue.forTesting();
      final bus = AppCommandBus(
        registry: AgentContextRegistry.forTesting(),
        queue: queue,
        dataSource: AgentDataSource(
          loadRules: () async => const [],
          loadHistory: ({int limit = 50}) async => const [],
          loadFavorites: () async => const [],
          executeHeadlessSearch: ({required rules, required keyword, required limit}) async => const [],
        ),
      );

      final executed = <String>[];
      bus.registerActionHandler('open_search', (inv) async {
        executed.add('open_search:${inv.args['keyword']}:${inv.channelMode.name}');
        return AgentResult.ok();
      });
      await bus.markSystemReady();

      final bridge = NativeAgentBridge(bus: bus);
      String? lastMediaCmd;
      bridge.onMediaCommand = (cmd, _) async => lastMediaCmd = cmd;

      final dlRes = await bridge.handleNativeMethodCall(
        const MethodCall('onDeepLink', 'deepcloud://agent/search?keyword=Dune'),
      ) as Map<String, dynamic>;
      expect(dlRes['status'], 'OK');
      expect(executed, ['open_search:Dune:direct']);

      final agentRes = await bridge.handleNativeMethodCall(
        const MethodCall('onAgentCall', {
          'tool': 'get_app_context',
          'args': {},
        }),
      ) as Map<String, dynamic>;
      expect(agentRes['status'], 'OK');

      await bridge.handleNativeMethodCall(
        const MethodCall('onMediaCommand', {'command': 'next'}),
      );
      expect(lastMediaCmd, 'next');
    });
  });
}
