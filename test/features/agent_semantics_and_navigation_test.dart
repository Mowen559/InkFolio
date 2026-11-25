import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/agent/agent_action_handlers.dart';
import 'package:deepcloud_mobile/core/agent/agent_context_registry.dart';
import 'package:deepcloud_mobile/core/agent/agent_models.dart';
import 'package:deepcloud_mobile/core/agent/agent_query_handlers.dart';
import 'package:deepcloud_mobile/core/agent/app_command_bus.dart';
import 'package:deepcloud_mobile/core/agent/pending_action_queue.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_episode_grid.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_app_bar.dart';
import 'package:deepcloud_mobile/presentation/pages/search/search_scope.dart';

void main() {
  group('Agent Semantics & UI Action Wiring', () {
    testWidgets('DetailEpisodeGrid and SearchTopAppBar expose accessibility semantics labels', (tester) async {
      final semanticsHandle = tester.ensureSemantics();
      final textCtrl = TextEditingController();
      final focusNode = FocusNode();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: SearchTopAppBar(
              tapGroupId: 'test',
              controller: textCtrl,
              focusNode: focusNode,
              hintText: '搜索影片',
              currentScope: SearchScope.all(),
              onChanged: (_) {},
              onSubmitted: (_) {},
              onClear: () {},
              onSearchPressed: () {},
              onScopeTap: () {},
            ),
            body: DetailEpisodeGrid(
              episodes: const [
                {'title': '第01集', 'url': 'https://example.com/1.m3u8'},
                {'title': '第02集', 'url': 'https://example.com/2.m3u8'},
              ],
              isEpisodesReversed: false,
              maxLineCount: 1,
              isNovel: false,
              isComic: false,
              isAudio: false,
              isOpeningMedia: false,
              openingEpisodeIndex: null,
              onToggleReversed: () {},
              onOpenBatchDownload: () {},
              onSelectEpisode: (_, __) {},
            ),
          ),
        ),
      );

      expect(find.bySemanticsLabel('搜索输入框'), findsOneWidget);
      expect(find.bySemanticsLabel('执行搜索'), findsOneWidget);
      expect(find.bySemanticsLabel('播放第01集'), findsOneWidget);
      expect(find.bySemanticsLabel('播放第02集'), findsOneWidget);

      semanticsHandle.dispose();
      textCtrl.dispose();
      focusNode.dispose();
    });

    testWidgets('dispatches 7 UI action tools through AppCommandBus', (tester) async {
      final navKey = GlobalKey<NavigatorState>();
      final registry = AgentContextRegistry.forTesting();
      final queue = PendingActionQueue.forTesting();
      final scrollController = ScrollController();

      final mockRule = HikerRule(id: 'r1', title: '测试规则', url: 'https://example.com');
      final bus = AppCommandBus(
        registry: registry,
        queue: queue,
        dataSource: AgentDataSource(
          loadRules: () async => [mockRule],
          loadHistory: ({int limit = 50}) async => [
            {
              'rule_title': '测试规则',
              'series_title': '测试剧集',
              'episode_title': '第03集',
              'detail_url': 'https://example.com/d/1',
              'video_url': 'https://example.com/v/3.mp4',
              'progress': 120,
            }
          ],
          loadFavorites: () async => const [],
          executeHeadlessSearch: ({required rules, required keyword, required limit}) async => const [],
        ),
      );

      registerDefaultAgentActions(bus: bus, navigatorKey: navKey);
      await bus.markSystemReady();

      final events = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navKey,
          onGenerateRoute: (settings) {
            events.add('route:${settings.name}:${settings.arguments}');
            return MaterialPageRoute(
              builder: (_) => Scaffold(
                body: ListView.builder(
                  controller: scrollController,
                  itemCount: 50,
                  itemBuilder: (_, i) => SizedBox(height: 80, child: Text('Item $i')),
                ),
              ),
            );
          },
        ),
      );

      registry.register(AgentPageHandle(
        token: 'home_root',
        route: '/',
        scrollControllerProvider: () => scrollController,
        onSwitchRule: (name) async {
          events.add('switch:$name');
          return true;
        },
        onPlayEpisode: (ep) async {
          events.add('play_ep:$ep');
          return true;
        },
        onToggleFavorite: (mode) async {
          events.add('fav:$mode');
          return true;
        },
        onBack: () async {
          events.add('back');
          return true;
        },
      ));

      final rSwitch = await bus.dispatch(const AgentInvocation(tool: 'switch_rule', args: {'name': '测试规则'}));
      expect(rSwitch.isOk, isTrue);

      final scrollFuture = bus.dispatch(const AgentInvocation(tool: 'scroll_view', args: {'direction': 'down'}));
      await tester.pump();
      await tester.pumpAndSettle();
      final rScroll = await scrollFuture;
      expect(rScroll.isOk, isTrue);
      expect(scrollController.offset, greaterThan(0));

      final rEp = await bus.dispatch(const AgentInvocation(tool: 'play_episode', args: {'ep': '第五集'}));
      expect(rEp.isOk, isTrue);

      final rFav = await bus.dispatch(const AgentInvocation(tool: 'toggle_favorite', args: {'mode': 'add'}));
      expect(rFav.isOk, isTrue);
      expect(rFav.data['isFavorite'], isTrue);

      final rBack = await bus.dispatch(const AgentInvocation(tool: 'navigate', args: {'action': 'back'}));
      expect(rBack.isOk, isTrue);

      final rSearch = await bus.dispatch(const AgentInvocation(tool: 'open_search', args: {'keyword': '凡人'}));
      await tester.pumpAndSettle();
      expect(rSearch.isOk, isTrue);

      final rResume = await bus.dispatch(const AgentInvocation(tool: 'resume_history', args: {'title': '测试剧集'}));
      await tester.pumpAndSettle();
      expect(rResume.isOk, isTrue);

      expect(events.any((e) => e == 'switch:测试规则'), isTrue);
      expect(events.any((e) => e == 'play_ep:第五集'), isTrue);
      expect(events.any((e) => e == 'fav:add'), isTrue);
      expect(events.any((e) => e == 'back'), isTrue);
      expect(events.any((e) => e.startsWith('route:/search')), isTrue);
      expect(events.any((e) => e.startsWith('route:/detail')), isTrue);

      scrollController.dispose();
    });
  });
}
