import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';
import 'package:deepcloud_mobile/presentation/pages/favorites/favorites_grid_tab_view.dart';
import 'package:deepcloud_mobile/presentation/pages/favorites/history_list_tab_view.dart';
import 'package:deepcloud_mobile/presentation/pages/favorites/media_cover_thumbnail.dart';

void main() {
  test('MediaCoverThumbnail resolves pic_url, extra_json coverUrl and backfills favorites from history', () {
    expect(
      MediaCoverThumbnail.resolveCoverUrl({
        'pic_url': null,
        'extra_json': jsonEncode({'coverUrl': 'https://img.example/a.jpg'}),
      }),
      'https://img.example/a.jpg',
    );
    expect(
      MediaCoverThumbnail.resolveCoverUrl({
        'pic_url': '',
        'extra_json': jsonEncode({
          'detailExtra': {'__coverUrl': 'https://img.example/b.jpg'},
        }),
      }),
      'https://img.example/b.jpg',
    );

    final enriched = MediaCoverThumbnail.backfillFavoriteCovers(
      [
        {'id': 'f1', 'detail_url': 'd1', 'title': '过期爱', 'pic_url': ''},
        {'id': 'f2', 'detail_url': 'd2', 'title': '已有封面', 'pic_url': 'https://img.example/keep.jpg'},
      ],
      [
        {'detail_url': 'd1', 'series_title': '过期爱', 'pic_url': 'https://img.example/hist.jpg'},
      ],
    );
    expect(enriched[0]['pic_url'], 'https://img.example/hist.jpg');
    expect(enriched[1]['pic_url'], 'https://img.example/keep.jpg');
  });

  testWidgets('HistoryListTabView renders HikerImage when history row has cover url', (tester) async {
    final row = <String, dynamic>{
      'id': 1,
      'rule_title': '枕音',
      'series_title': '过期爱',
      'episode_title': '过期爱',
      'detail_url': 'deepapp://zhenyin-music/detail?id=1',
      'pic_url': 'https://img.example/cover.jpg',
      'media_type': 'audio',
      'progress': 10,
      'duration': 120,
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HistoryListTabView(
            history: [row],
            historyRules: const ['全部'],
            historyRuleCounts: const {'枕音': 1},
            displayList: [row],
            selectedHistoryRule: '全部',
            rulesByTitle: const {},
            hasMore: false,
            isLoadingMore: false,
            onLoadMore: () {},
            onSelectHistoryRule: (_) {},
            onOpenHistoryItem: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(HikerImage), findsOneWidget);
  });

  testWidgets('FavoritesGridTabView resolves cover from extra_json/coverUrl fields', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FavoritesGridTabView(
            favorites: [
              {
                'id': 'fav1',
                'rule_title': '枕音',
                'title': '测试歌曲',
                'detail_url': 'deepapp://zhenyin-music/detail?id=1',
                'pic_url': '',
                'extra_json': jsonEncode({'coverUrl': 'https://img.example/fav.jpg'}),
              },
            ],
            rulesByTitle: const {},
            onRemoveFavorite: (_) {},
            onRefresh: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(HikerImage), findsOneWidget);
  });

  testWidgets('HistoryListTabView renders single delete button cleanly on narrow viewport', (tester) async {
    Map<String, dynamic>? removed;
    final row = <String, dynamic>{
      'id': 42,
      'rule_title': '测试源',
      'series_title': '很长的影片标题测试溢出',
      'episode_title': '第01集',
      'detail_url': 'https://example.com/vod/42',
      'media_type': 'video',
      'progress': 60,
      'duration': 600,
    };
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 280,
              height: 400,
              child: HistoryListTabView(
                history: [row],
                historyRules: const ['全部'],
                historyRuleCounts: const {'测试源': 1},
                displayList: [row],
                selectedHistoryRule: '全部',
                rulesByTitle: const {},
                hasMore: false,
                isLoadingMore: false,
                onLoadMore: () {},
                onSelectHistoryRule: (_) {},
                onOpenHistoryItem: (_) {},
                onRemoveHistoryItem: (item) => removed = item,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    final deleteBtn = find.byKey(const ValueKey('history_delete_42'));
    expect(deleteBtn, findsOneWidget);
    await tester.tap(deleteBtn);
    await tester.pump();
    expect(removed?['id'], 42);
  });
}
