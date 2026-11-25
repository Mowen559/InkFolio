import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_models.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';

void main() {
  group('AgentContextRegistry & PendingActionQueue', () {
    test('registers, updates metadata, and cleanly unregisters page handles', () {
      final registry = AgentContextRegistry.forTesting();

      registry.register(const AgentPageHandle(
        token: 'home_1',
        route: '/',
        ruleTitle: '测试规则A',
      ));
      registry.register(const AgentPageHandle(
        token: 'detail_1',
        route: '/detail',
        ruleTitle: '测试规则A',
        seriesTitle: '凡人修仙传',
        episodeIndex: 1,
        episodeCount: 100,
        isFavorite: false,
      ));

      final snap1 = registry.toContextSnapshot();
      expect(snap1['route'], '/detail');
      expect(snap1['seriesTitle'], '凡人修仙传');
      expect(snap1['canGoBack'], isTrue);

      registry.updateMetadata('detail_1', isFavorite: true, episodeIndex: 5);
      final snap2 = registry.toContextSnapshot();
      expect(snap2['isFavorite'], isTrue);
      expect(snap2['episodeIndex'], 5);

      registry.unregister('detail_1');
      final snap3 = registry.toContextSnapshot();
      expect(snap3['route'], '/');
      expect(snap3['seriesTitle'], isNull);
    });

    test('queues actions during cold start and drains in order once ready', () async {
      final queue = PendingActionQueue.forTesting();
      final executed = <String>[];

      final r1 = await queue.enqueueOrRun(const AgentInvocation(
        tool: 'switch_rule',
        args: {'name': 'RuleA'},
      ));
      final r2 = await queue.enqueueOrRun(const AgentInvocation(
        tool: 'open_search',
        args: {'keyword': '沙丘'},
      ));

      expect(r1.status, AgentResultStatus.queued);
      expect(r2.status, AgentResultStatus.queued);
      expect(queue.pendingLength, 2);
      expect(executed, isEmpty);

      await queue.markReady((inv) async {
        executed.add(inv.tool);
        return AgentResult.ok();
      });

      expect(queue.isReady, isTrue);
      expect(queue.pendingLength, 0);
      expect(executed, ['switch_rule', 'open_search']);

      final r3 = await queue.enqueueOrRun(const AgentInvocation(
        tool: 'navigate',
        args: {'action': 'back'},
      ));
      expect(r3.status, AgentResultStatus.ok);
      expect(executed, ['switch_rule', 'open_search', 'navigate']);
    });
  });
}
