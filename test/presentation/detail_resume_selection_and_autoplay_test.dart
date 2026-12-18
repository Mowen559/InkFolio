import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_auto_play_resolver.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_episode_grid.dart';

Map<String, String> _epMap(String title, String url) => {
      'title': title,
      'url': url,
      'primaryUrl': url,
    };

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('DetailEpisodeGrid 历史高亮与跨源续播解析测试', () {
    late Database db;

    setUp(() async {
      db = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
      );
      await DatabaseSchemaMigrator.ensureTableColumns(db);
      AppDatabase.instance.setDatabaseForTesting(db);
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
    });

    testWidgets('playingEpisodeIndex 为空时用历史图标高亮 resumeEpisodeIndex，播放中切换为均衡器图标', (tester) async {
      final eps = [
        _epMap('第01集', 'https://cdn/1.m3u8'),
        _epMap('第02集', 'https://cdn/2.m3u8'),
        _epMap('第03集', 'https://cdn/3.m3u8'),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: DetailEpisodeGrid(
                    episodes: eps,
                    isEpisodesReversed: false,
                    maxLineCount: 1,
                    isNovel: false,
                    isComic: false,
                    isAudio: false,
                    isOpeningMedia: false,
                    openingEpisodeIndex: null,
                    playingEpisodeIndex: null,
                    resumeEpisodeIndex: 1,
                    resumeProgressSeconds: 185,
                    onToggleReversed: () {},
                    onOpenBatchDownload: () {},
                    onSelectEpisode: (_, __) {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.history_rounded), findsOneWidget);
      expect(find.byIcon(Icons.equalizer_rounded), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: DetailEpisodeGrid(
                    episodes: eps,
                    isEpisodesReversed: false,
                    maxLineCount: 1,
                    isNovel: false,
                    isComic: false,
                    isAudio: false,
                    isOpeningMedia: false,
                    openingEpisodeIndex: null,
                    playingEpisodeIndex: 2,
                    resumeEpisodeIndex: 1,
                    resumeProgressSeconds: 185,
                    onToggleReversed: () {},
                    onOpenBatchDownload: () {},
                    onSelectEpisode: (_, __) {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.equalizer_rounded), findsOneWidget);
      expect(find.byIcon(Icons.history_rounded), findsNothing);
    });

    test('resolveDetailTarget 与单线 resolveHomeFrameTarget 支持跨源同剧按集名回溯进度', () async {
      await AppDatabase.instance.recordHistory(
        ruleTitle: '源A',
        seriesTitle: '庆余年 第二季',
        episodeTitle: '第02集',
        detailUrl: 'https://a.example/vod/1',
        videoUrl: 'https://cdn-a/2.m3u8',
        mediaType: 'video',
        progress: 245,
        duration: 1800,
      );

      final targetEps = [
        _epMap('第1集', 'https://cdn-b/1.m3u8'),
        _epMap('2', 'https://cdn-b/2.m3u8'),
        _epMap('第3集', 'https://cdn-b/3.m3u8'),
      ];

      final detailTarget = await DetailAutoPlayResolver.resolveDetailTarget(
        ruleTitle: '源B',
        detailUrl: 'https://b.example/vod/99',
        seriesTitle: '庆余年 第二季',
        episodes: targetEps,
        findMatchingEpisodeIndex: (_, __) => -1,
      );

      expect(detailTarget, isNotNull);
      expect(detailTarget!.fromHistory, isTrue);
      expect(detailTarget.episodeIndex, 1);
      expect(detailTarget.initialPosition?.inSeconds, 245);

      final homeItems = [
        RuleItem(title: '第1集', url: 'https://cdn-b/1.m3u8', colType: ArticleColType.flexButton),
        RuleItem(title: '2', url: 'https://cdn-b/2.m3u8', colType: ArticleColType.flexButton),
        RuleItem(title: '第3集', url: 'https://cdn-b/3.m3u8', colType: ArticleColType.flexButton),
      ];
      final homeTarget = await DetailAutoPlayResolver.resolveHomeFrameTarget(
        ruleTitle: '源B',
        detailUrl: 'https://b.example/vod/99',
        seriesTitle: '庆余年 第二季',
        items: homeItems,
        multiLineAggregation: false,
      );

      expect(homeTarget, isNotNull);
      expect(homeTarget!.fromHistory, isTrue);
      expect(homeTarget.episodeIndex, 1);
      expect(homeTarget.initialPosition?.inSeconds, 245);
    });
  });
}
