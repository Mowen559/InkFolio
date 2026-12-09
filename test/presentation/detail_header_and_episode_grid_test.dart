import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_detail_and_episodes.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_episode_tile.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_floating_toolbar.dart';

void main() {
  group('DetailHeader inline icons & EpisodeMatrix styling', () {
    test('stripSharedEpisodePrefix removes repeated bracketed show titles', () {
      expect(
        DslEpisodeMatrixCard.stripSharedEpisodePrefix([
          '《鬼灭之刃 游郭篇》 1',
          '《鬼灭之刃 游郭篇》 2 潜入游郭',
          '《鬼灭之刃 游郭篇》 第3集',
        ]),
        ['第1集', '2 潜入游郭', '第3集'],
      );
      expect(
        DslEpisodeMatrixCard.stripSharedEpisodePrefix(['OVA 1']),
        ['OVA 1'],
      );
    });

    testWidgets('DslDetailHeroHeader renders download, favorite and calendar icon buttons inline', (tester) async {
      final buttons = [
        DslActionIconButton(
          node: const DeepNodeDefinition(id: 'btn_dl', type: 'ActionButton', variant: 'icon'),
          props: const {'label': '离线缓存', 'icon': 'download', 'iconOnly': true},
          variant: 'icon',
          item: null,
          index: null,
          onTrigger: (_, {item, index, event}) {},
        ),
        DslActionIconButton(
          node: const DeepNodeDefinition(id: 'btn_fav', type: 'ActionButton', variant: 'icon'),
          props: const {'label': '加入收藏', 'icon': 'favorite', 'iconOnly': true, 'active': true},
          variant: 'icon',
          item: null,
          index: null,
          onTrigger: (_, {item, index, event}) {},
        ),
        DslActionIconButton(
          node: const DeepNodeDefinition(id: 'btn_trk', type: 'ActionButton', variant: 'icon'),
          props: const {'label': '加入追更', 'icon': 'calendar', 'iconOnly': true},
          variant: 'icon',
          item: null,
          index: null,
          onTrigger: (_, {item, index, event}) {},
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DslDetailHeroHeader(
              props: const {'title': '鬼灭之刃 游郭篇', 'description': '游郭篇简介'},
              onQuickPlayFirst: () {},
              actionButtons: buttons,
            ),
          ),
        ),
      );

      expect(find.text('立即播放正片'), findsOneWidget);
      expect(find.byIcon(Icons.download_rounded), findsOneWidget);
      expect(find.byIcon(Icons.favorite_rounded), findsOneWidget);
      expect(find.byIcon(Icons.calendar_month_rounded), findsOneWidget);
      expect(find.text('离线缓存'), findsNothing);
      expect(find.text('加入收藏'), findsNothing);
      expect(find.text('加入追更'), findsNothing);
    });

    testWidgets('DslEpisodeMatrixCard renders uniform-height tiles with cleaned episode labels', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DslEpisodeMatrixCard(
                node: const DeepNodeDefinition(id: 'detail_episodes', type: 'EpisodeMatrix'),
                playlists: const [
                  {
                    'name': '默认线路',
                    'episodes': [
                      {'name': '《鬼灭之刃 游郭篇》 1', 'url': 'u1'},
                      {'name': '《鬼灭之刃 游郭篇》 2 潜入游郭', 'url': 'u2'},
                      {'name': '《鬼灭之刃 游郭篇》 第3集', 'url': 'u3'},
                    ],
                  },
                ],
                onTrigger: (_, {item, index, event}) {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('第1集'), findsOneWidget);
      expect(find.text('2 潜入游郭'), findsOneWidget);
      expect(find.text('第3集'), findsOneWidget);

      final size0 = tester.getSize(find.byType(DslEpisodeTile).at(0));
      final size1 = tester.getSize(find.byType(DslEpisodeTile).at(1));
      expect(size0.height, closeTo(52.0, 0.5));
      expect(size1.height, closeTo(size0.height, 0.5));
    });

    testWidgets('DslDetailHeroHeader places quick play and 3 icons on one row on 390px phone screen', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final buttons = [
        DslActionIconButton(
          node: const DeepNodeDefinition(id: 'btn_dl', type: 'ActionButton', variant: 'icon'),
          props: const {'label': '离线缓存', 'icon': 'download', 'iconOnly': true},
          variant: 'icon',
          item: null,
          index: null,
          onTrigger: (_, {item, index, event}) {},
        ),
        DslActionIconButton(
          node: const DeepNodeDefinition(id: 'btn_fav', type: 'ActionButton', variant: 'icon'),
          props: const {'label': '加入收藏', 'icon': 'favorite', 'iconOnly': true},
          variant: 'icon',
          item: null,
          index: null,
          onTrigger: (_, {item, index, event}) {},
        ),
        DslActionIconButton(
          node: const DeepNodeDefinition(id: 'btn_trk', type: 'ActionButton', variant: 'icon'),
          props: const {'label': '加入追更', 'icon': 'calendar', 'iconOnly': true},
          variant: 'icon',
          item: null,
          index: null,
          onTrigger: (_, {item, index, event}) {},
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DslDetailHeroHeader(
                props: const {
                  'title': '鬼灭之刃 刀匠村篇',
                  'cover': 'https://example.com/poster.jpg',
                  'genres': '动画/动作/奇幻',
                  'year': '2025',
                  'rating': '7.2',
                  'description': '故事来到了新的地方——炭治郎的目的地是刀匠村，与霞柱与恋柱再会，而鬼也悄然逼近。',
                },
                fullBleed: true,
                onQuickPlayFirst: () {},
                actionButtons: buttons,
              ),
            ),
          ),
        ),
      );

      final playCenterY = tester.getCenter(find.text('立即播放正片')).dy;
      final dlCenterY = tester.getCenter(find.byIcon(Icons.download_rounded)).dy;
      final favCenterY = tester.getCenter(find.byIcon(Icons.favorite_border_rounded)).dy;
      final calCenterY = tester.getCenter(find.byIcon(Icons.calendar_month_rounded)).dy;
      expect(dlCenterY, closeTo(playCenterY, 2.0));
      expect(favCenterY, closeTo(playCenterY, 2.0));
      expect(calCenterY, closeTo(playCenterY, 2.0));
    });
  });
}
