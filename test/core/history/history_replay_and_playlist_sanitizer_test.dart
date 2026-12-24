import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/history/history_episode_sanitizer.dart';
import 'package:deepcloud_mobile/core/history/history_episode_snapshot.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_body_view.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_episode_grid.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_hero_header.dart';

void main() {
  group('HistoryEpisodeSanitizer & EpisodeCluster.buildPlayerPlaylist', () {
    test('bridges range dividers/spacers/season headers and excludes route headers & synopsis', () {
      final items = <RuleItem>[
        RuleItem(
          title: '剧情简介\n作者：三九音域 · 完结 · 共 40 集',
          url: '#noLoading#@lazyRule=.js:1',
          colType: ArticleColType.text1,
        ),
        RuleItem(title: '线路1', url: 'hiker://empty#tab', colType: ArticleColType.flexButton),
        RuleItem(title: '1-2', url: 'hiker://empty#r1', colType: ArticleColType.flexButton),
        RuleItem(title: '正序', url: 'hiker://empty@lazyRule=.js:refreshPage()', colType: ArticleColType.flexButton),
        RuleItem(title: '第1集', url: 'https://cdn.example/1.m3u8', colType: ArticleColType.flexButton),
        RuleItem(title: '第2集', url: 'https://cdn.example/2.m3u8', colType: ArticleColType.flexButton),
        RuleItem(title: '1-20', url: 'hiker://empty#p1', colType: ArticleColType.flexButton),
        RuleItem(title: '21-40', url: 'https://example.com/range2', colType: ArticleColType.flexButton),
        RuleItem(title: '第1季 · 共 4 集', url: 'hiker://empty#s1', colType: ArticleColType.text1),
        RuleItem(title: '', url: '', colType: ArticleColType.lineBlank),
        RuleItem(title: '第3集', url: 'https://cdn.example/3.m3u8', colType: ArticleColType.flexButton),
        RuleItem(title: '第4集', url: 'https://cdn.example/4.m3u8', colType: ArticleColType.flexButton),
        RuleItem(title: '线路2', url: 'hiker://empty#tab2', colType: ArticleColType.flexButton),
        RuleItem(title: '第1集', url: 'https://cdn2.example/1.m3u8', colType: ArticleColType.flexButton),
      ];

      final res = EpisodeCluster.buildPlayerPlaylist(items, items[4]);
      expect(res.episodes.map((e) => e['title']).toList(), ['第1集', '第2集', '第3集', '第4集']);
      expect(res.initialIndex, 0);
      // 严禁跨过「线路2」混入另一条线路的分集
      expect(res.episodes.any((e) => (e['url'] ?? '').contains('cdn2.example')), isFalse);
    });

    test('preserves legitimate S-E multi-season playable episodes (e.g. 1-2 with m3u8)', () {
      expect(
        HistoryEpisodeSanitizer.isPollutedSnapshotEntry(
          '1-2',
          url: 'https://cdn.example/s1e2.m3u8',
        ),
        isFalse,
      );
      expect(
        HistoryEpisodeSanitizer.isPollutedSnapshotEntry(
          '1-20',
          url: 'https://example.com/page1',
        ),
        isTrue,
      );
    });

    test('strips legacy polluted synopsis entry and adjusts episodeIndex', () {
      final rawExtra = {
        'episodeIndex': 2,
        'episodes': [
          {'title': '剧情简介\n作者：三九音域', 'url': '#noLoading#@lazyRule=.js:1'},
          {'title': '001 我不是戏神', 'url': 'https://cdn.example/001.mp3'},
          {'title': '002 红纸怪影', 'url': 'https://cdn.example/002.mp3'},
        ],
      };
      final eps = HistoryEpisodeSnapshot.extractEpisodes(rawExtra);
      expect(eps.map((e) => e['title']).toList(), ['001 我不是戏神', '002 红纸怪影']);

      final encoded = HistoryEpisodeSnapshot.encodeVideoExtra(
        episodes: List<Map<String, String>>.from(
          (rawExtra['episodes'] as List).map((e) => Map<String, String>.from(e as Map)),
        ),
        episodeIndex: 2,
      );
      expect(encoded.contains('剧情简介'), isFalse);
      expect(encoded.contains('"episodeIndex":1'), isTrue);
    });
  });

  testWidgets('DetailBodyView renders hero + episodes when snapshot fallback runs with aggregation disabled', (tester) async {
    AppSettings.debugVarWriterOverride = (_, __) async {};
    addTearDown(() => AppSettings.debugVarWriterOverride = null);
    expect(AppSettings.instance.isAggregationEnabledForRule('七猫短剧APP'), isFalse);

    final episodes = [
      for (var i = 1; i <= 5; i++) {'title': '$i', 'url': 'https://cdn.example/$i.m3u8'},
    ];
    final rootItem = RuleItem(title: '宋服嫁到', url: 'hiker://empty##28484');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DetailBodyView(
            rule: HikerRule(id: 'r_qimao', title: '七猫短剧APP', url: 'hiker://empty'),
            rootItem: rootItem,
            cleanTargetUrl: 'hiker://empty##28484',
            pageTitle: '宋服嫁到',
            detailItems: [rootItem],
            episodes: episodes,
            clusteredEpisodes: const [],
            maxLineCount: 1,
            isSeriesDetailMode: true,
            isSnapshotFallback: true,
            isFavorite: false,
            isNovel: false,
            isComic: false,
            isAudio: false,
            isEpisodesReversed: false,
            isOpeningMedia: false,
            openingEpisodeIndex: null,
            autoPlayEpisodeTitle: '1',
            initialProgress: 30,
            findMatchingEpisodeIndex: (_, __) => 0,
            onRefresh: () async {},
            onToggleFavorite: () {},
            onPlayFirstEpisode: () {},
            onToggleReversed: () {},
            onOpenBatchDownload: () {},
            onToggleMultiLineAggregation: () {},
            onSelectEpisode: ({required url, required title, required index, initialPosition}) {},
            onItemTap: (_) {},
            onPlayDetectedMedia: (_, __) {},
            onItemLongPress: (_) {},
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.byType(DetailHeroHeader), findsOneWidget);
    expect(find.byType(DetailEpisodeGrid), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    expect(find.text('5'), findsOneWidget);
  });
}
