import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_models.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  group('AppCommandBus & Headless Queries', () {
    late AgentContextRegistry registry;
    late PendingActionQueue queue;
    late AppCommandBus bus;
    var routeJumpTriggered = false;

    setUp(() {
      routeJumpTriggered = false;
      registry = AgentContextRegistry.forTesting();
      queue = PendingActionQueue.forTesting();

      final mockRules = [
        HikerRule(
          id: 'r1',
          title: '测试影院A',
          url: 'https://example.com/a',
          group: '影视',
          searchUrl: 'https://example.com/search?wd=**',
        ),
        HikerRule(
          id: 'r2',
          title: '测试影院B',
          url: 'https://example.com/b',
          group: '影视',
          searchUrl: 'https://example.com/b/search?wd=**',
        ),
      ];

      bus = AppCommandBus(
        registry: registry,
        queue: queue,
        dataSource: AgentDataSource(
          loadRules: () async => mockRules,
          loadHistory: ({int limit = 50}) async => [
            {
              'rule_title': '测试影院A',
              'series_title': '庆余年',
              'episode_title': '第12集',
              'detail_url': 'https://example.com/detail/1',
              'progress': 320,
              'duration': 2400,
            }
          ],
          loadFavorites: () async => [
            {
              'id': 'https://example.com/detail/1',
              'rule_title': '测试影院A',
              'title': '庆余年',
              'detail_url': 'https://example.com/detail/1',
            }
          ],
          executeHeadlessSearch: ({
            required rules,
            required keyword,
            required limit,
          }) async {
            return [
              {
                'title': '$keyword - 测试结果',
                'desc': '2026',
                'pic': '',
                'url': 'https://example.com/detail/99',
                'ruleTitle': rules.first.title,
              }
            ];
          },
        ),
      );

      bus.registerActionHandler('open_search', (inv) async {
        routeJumpTriggered = true;
        return AgentResult.ok(data: {'opened': inv.args['keyword']});
      });
    });

    test('executes headless queries immediately without triggering UI navigation', () async {
      registry.register(const AgentPageHandle(
        token: 'home',
        route: '/',
        ruleTitle: '测试影院A',
      ));

      final ctxRes = await bus.dispatch(const AgentInvocation(tool: 'get_app_context'));
      expect(ctxRes.isOk, isTrue);
      expect(ctxRes.data['ruleTitle'], '测试影院A');

      final rulesRes = await bus.dispatch(const AgentInvocation(
        tool: 'list_rules',
        args: {'group': '影视'},
      ));
      expect(rulesRes.isOk, isTrue);
      expect(rulesRes.data['total'], 2);

      final searchRes = await bus.dispatch(const AgentInvocation(
        tool: 'search_media',
        args: {'keyword': '凡人修仙传', 'ruleTitle': '测试影院A'},
      ));
      expect(searchRes.isOk, isTrue);
      expect((searchRes.data['results'] as List).first['title'], '凡人修仙传 - 测试结果');

      final histRes = await bus.dispatch(const AgentInvocation(tool: 'list_history'));
      expect(histRes.isOk, isTrue);
      expect((histRes.data['history'] as List).first['series_title'], '庆余年');

      final favRes = await bus.dispatch(const AgentInvocation(tool: 'list_favorites'));
      expect(favRes.isOk, isTrue);
      expect((favRes.data['favorites'] as List).first['title'], '庆余年');

      // 无头查询绝不触发任何 UI 导航
      expect(routeJumpTriggered, isFalse);
    });

    test('returns AMBIGUOUS when interactive search_media matches multiple rules', () async {
      final res = await bus.dispatch(const AgentInvocation(
        tool: 'search_media',
        args: {'keyword': '沙丘', 'ruleTitle': '测试影院'},
        channelMode: AgentChannelMode.interactive,
      ));
      expect(res.status, AgentResultStatus.ambiguous);
      expect(res.candidates?.length, 2);
    });
  });
}
