import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_detail_and_episodes.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_detail_resume_helper.dart';

List<Map<String, dynamic>> _samplePlaylists() => [
      {
        'name': '线路一',
        'episodes': [
          for (var i = 1; i <= 20; i++) {'name': '第${i.toString().padLeft(2, '0')}集', 'url': 'https://l1/$i.m3u8'},
        ],
      },
      {
        'name': '线路二',
        'episodes': [
          for (var i = 1; i <= 40; i++) {'name': '第${i.toString().padLeft(2, '0')}集', 'url': 'https://l2/$i.m3u8'},
        ],
      },
    ];

DeepAppPackage _detailPkg() => DeepAppPackage(
      id: 'dsl_vod_demo',
      name: '星辰影视',
      version: 1,
      entryPage: 'detail',
      pages: {
        'detail': const DeepPageDefinition(
          title: '剧集详情',
          root: DeepNodeDefinition(
            id: 'root',
            type: 'Page',
            children: [
              DeepNodeDefinition(
                id: 'hero',
                type: 'DetailHeader',
                props: {'title': '长相思'},
              ),
              DeepNodeDefinition(
                id: 'ep_matrix',
                type: 'EpisodeMatrix',
                bind: 'state.detail.playlists',
                onClick: [
                  {'type': 'playVideo', 'url': r'${item.url}'},
                ],
              ),
            ],
          ),
        ),
      },
    );

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('DeepApp / DSL 详情历史定位、跨 Tab/分页选中与自动续播测试', () {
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
      await AppSettings.instance.setAutoPlayOnDetailEnter(true);
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
    });

    test('locateEpisodeInPlaylists 跨线路与分页准确定位第35集坐标', () {
      final hit = DslDetailResumeHelper.locateEpisodeInPlaylists(
        playlists: _samplePlaylists(),
        episodeTitle: '35',
      );
      expect(hit, isNotNull);
      expect(hit!.lineIndex, 1);
      expect(hit.episodeIndex, 34);
      expect(hit.chunkIndex, 1);
      expect(hit.episode['name'], '第35集');
    });

    testWidgets('DslEpisodeMatrixCard 自动切至第2条线+第2分页高亮第35集，并在播切换为均衡器图标', (tester) async {
      final playlists = _samplePlaylists();
      const matrixNode = DeepNodeDefinition(
        id: 'matrix',
        type: 'EpisodeMatrix',
        onClick: [
          {'type': 'playVideo'},
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DslEpisodeMatrixCard(
                node: matrixNode,
                playlists: playlists,
                resumeEpisodeTitle: '第35集',
                isPlayingActive: false,
                onTrigger: (_, {item, index, event}) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('第35集'), findsOneWidget);
      expect(find.text('第01集'), findsNothing);
      expect(find.byIcon(Icons.history_rounded), findsOneWidget);
      expect(find.byIcon(Icons.equalizer_rounded), findsNothing);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: DslEpisodeMatrixCard(
                node: matrixNode,
                playlists: playlists,
                resumeEpisodeTitle: '第35集',
                isPlayingActive: true,
                onTrigger: (_, {item, index, event}) {},
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.byIcon(Icons.equalizer_rounded), findsOneWidget);
      expect(find.byIcon(Icons.history_rounded), findsNothing);
    });

    testWidgets('DeepPageRenderer Hero 按钮显示继续播放 第35集 · 05:05 并触发目标集播放', (tester) async {
      final pkg = _detailPkg();
      final root = pkg.mobilePages['detail']!.root;
      Map<String, dynamic>? triggeredItem;
      int? triggeredIdx;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              pkg: pkg,
              root: root,
              state: {
                'detail': {'title': '长相思', 'playlists': _samplePlaylists()},
                DslDetailResumeHelper.stateHintKey: const DslDetailResumeHint(
                  episodeTitle: '第35集',
                  progressSeconds: 305,
                ),
              },
              onTriggerActions: (_, {item, index, event}) {
                triggeredItem = item;
                triggeredIdx = index;
              },
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('继续播放 第35集 · 05:05'), findsOneWidget);
      await tester.tap(find.text('继续播放 第35集 · 05:05'));
      await tester.pump();

      expect(triggeredItem?['name'], '第35集');
      expect(triggeredIdx, 34);
    });

    testWidgets('DslDetailHeroHeader 超长继续播放文案在窄屏下省略不溢出', (tester) async {
      const longLabel = '继续播放 My.heart.will.go.on.and.on.2026.2160p.WEB-DL.DDP5.1.H265 · 05:05';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 360,
              child: DslDetailHeroHeader(
                props: const {'title': '长片测试'},
                onQuickPlayFirst: () {},
                quickPlayLabel: longLabel,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(tester.takeException(), isNull);
      final textWidget = tester.widget<Text>(find.text(longLabel));
      expect(textWidget.maxLines, 1);
      expect(textWidget.overflow, TextOverflow.ellipsis);
      expect(textWidget.softWrap, false);
    });

    test('syncResumeAndMaybeAutoPlay 支持跨源命中、单次自动续播防重及关闭开关不触发', () async {
      await AppDatabase.instance.recordHistory(
        ruleTitle: '外部影视源',
        seriesTitle: '长相思',
        episodeTitle: '第35集',
        detailUrl: 'https://other.example/vod/1',
        videoUrl: 'https://other/35.m3u8',
        mediaType: 'video',
        progress: 305,
        duration: 1800,
      );

      final pkg = _detailPkg();
      final root = pkg.mobilePages['detail']!.root;
      final state = {
        'detail': {'title': '长相思', 'playlists': _samplePlaylists()},
      };
      final playedKeys = <String>{};
      DslDetailResumeHint? capturedHint;
      int triggerCount = 0;

      await AppSettings.instance.setAutoPlayOnDetailEnter(true);
      await DslDetailResumeHelper.syncResumeAndMaybeAutoPlay(
        root: root,
        appTitle: pkg.name,
        state: state,
        routeParams: const {'url': 'https://dsl.example/vod/99'},
        autoPlayedDetailKeys: playedKeys,
        isMounted: true,
        applyHint: (h) => capturedHint = h,
        triggerActions: (_, {item, index, event}) async {
          triggerCount++;
          expect(item?['name'], '第35集');
          expect(event?['initialProgress'], 305);
        },
      );
      expect(capturedHint?.episodeTitle, '第35集');
      expect(capturedHint?.progressSeconds, 305);
      expect(triggerCount, 1);

      // 第二次刷新（例如从播放器返回）：只更新提示，不再重复触发自动起播
      await DslDetailResumeHelper.syncResumeAndMaybeAutoPlay(
        root: root,
        appTitle: pkg.name,
        state: state,
        routeParams: const {'url': 'https://dsl.example/vod/99'},
        autoPlayedDetailKeys: playedKeys,
        isMounted: true,
        applyHint: (h) => capturedHint = h,
        triggerActions: (_, {item, index, event}) async {
          triggerCount++;
        },
      );
      expect(triggerCount, 1);

      // 关闭 autoPlayOnDetailEnter：清空去重集合也不起播，仍更新提示
      playedKeys.clear();
      await AppSettings.instance.setAutoPlayOnDetailEnter(false);
      await DslDetailResumeHelper.syncResumeAndMaybeAutoPlay(
        root: root,
        appTitle: pkg.name,
        state: state,
        routeParams: const {'url': 'https://dsl.example/vod/99'},
        autoPlayedDetailKeys: playedKeys,
        isMounted: true,
        applyHint: (h) => capturedHint = h,
        triggerActions: (_, {item, index, event}) async {
          triggerCount++;
        },
      );
      expect(triggerCount, 1);
      expect(capturedHint?.episodeTitle, '第35集');
    });
  });
}
