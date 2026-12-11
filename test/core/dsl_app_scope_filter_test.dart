import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_app_scope_filter.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_preview_page.dart';

void main() {
  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    DslIsolateExecutor.evictAllForTest();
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

  test('scope: "app" filters favorites and history to current DSL app only', () async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'zhenyin-music', 'name': '枕音', 'version': 3, 'entryPage': 'home'},
      'pipelines': {
        'loadFavorites': {
          'steps': [
            {'op': 'hostQuery', 'target': 'favorites', 'action': 'list', 'scope': 'app'}
          ]
        },
        'clearFavorites': {
          'steps': [
            {'op': 'hostQuery', 'target': 'favorites', 'action': 'clear', 'scope': 'app'}
          ]
        },
        'loadHistory': {
          'steps': [
            {'op': 'hostQuery', 'target': 'history', 'action': 'list', 'scope': 'app'}
          ]
        },
        'clearHistory': {
          'steps': [
            {'op': 'hostQuery', 'target': 'history', 'action': 'clear', 'scope': 'app'}
          ]
        },
      },
      'pages': {
        'home': {
          'title': '枕音',
          'targets': ['mobile'],
          'root': {'id': 'r', 'type': 'Page', 'children': []}
        }
      },
    });

    await AppDatabase.instance.addFavorite(
      id: 'deepapp://zhenyin-music/detail?id=pl_1',
      ruleTitle: '枕音',
      title: '夜听歌单',
      detailUrl: 'deepapp://zhenyin-music/detail?id=pl_1',
    );
    await AppDatabase.instance.addFavorite(
      id: 'https://other.example/vod/1',
      ruleTitle: 'MINO',
      title: '吞噬星空',
      detailUrl: 'https://other.example/vod/1',
    );

    await AppDatabase.instance.recordHistory(
      ruleTitle: '枕音',
      seriesTitle: '晴天',
      episodeTitle: '周杰伦',
      detailUrl: 'deepapp://zhenyin-music/detail?title=%E6%99%B4%E5%A4%A9',
      videoUrl: 'http://car.example/qingtian.mp3',
      mediaType: 'audio',
      extraJson: '{"__dslAppId":"zhenyin-music"}',
    );
    await AppDatabase.instance.recordHistory(
      ruleTitle: 'MINO',
      seriesTitle: '吞噬星空',
      episodeTitle: '第253集',
      detailUrl: 'https://other.example/vod/253',
      videoUrl: 'http://other.example/253.m3u8',
      mediaType: 'video',
    );

    final exec = DslIsolateExecutor(
      dio: Dio(),
      capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
    );
    final favRes = await exec.execute(pkg, 'loadFavorites', const {});
    final favList = favRes.data as List;
    expect(favList.length, 1);
    expect(favList.single['title'], '夜听歌单');

    final histRes = await exec.execute(pkg, 'loadHistory', const {});
    final histList = histRes.data as List;
    expect(histList.length, 1);
    expect(histList.single['title'], '晴天');

    await exec.execute(pkg, 'clearFavorites', const {});
    final remainingFavs = await AppDatabase.instance.getAllFavorites();
    expect(remainingFavs.length, 1);
    expect(remainingFavs.single['title'], '吞噬星空');

    await exec.execute(pkg, 'clearHistory', const {});
    final remainingHist = await AppDatabase.instance.getHistoryList(limit: 20);
    expect(remainingHist.length, 1);
    expect(remainingHist.single['series_title'], '吞噬星空');
  });

  test('standalone app isolates favorites/history by default even without explicit scope field', () async {
    expect(DslAppScopeFilter.isCurrentAppOnly(const {}, hostAppId: 'zhenyin-music'), isTrue);
    expect(DslAppScopeFilter.isCurrentAppOnly(const {}, hostAppId: 'biecuile-shell-template'), isFalse);
    expect(
      DslAppScopeFilter.isCurrentAppOnly(const {'scope': 'all'}, hostAppId: 'zhenyin-music'),
      isFalse,
    );
  });

  testWidgets('DslEmbeddedPortalView suppresses empty status pill when named list state is populated', (tester) async {
    final pkgJson = {
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'zhenyin-music', 'name': '枕音', 'version': 3, 'entryPage': 'home'},
      'pipelines': {
        'loadCustomList': {
          'steps': [
            {
              'op': 'hostQuery',
              'target': 'static',
              'value': [
                {'id': '1', 'title': '歌曲一', 'subtitle': '歌手'}
              ]
            }
          ]
        }
      },
      'pages': {
        'home': {
          'title': '枕音',
          'targets': ['mobile'],
          'state': {'homeSongs': []},
          'onLoad': [
            {'type': 'fetchPipeline', 'pipeline': 'loadCustomList', 'assignTo': 'state.homeSongs'}
          ],
          'root': {
            'id': 'root_page',
            'type': 'Page',
            'children': [
              {'id': 'songs_list', 'type': 'DataList', 'bind': r'${state.homeSongs}'}
            ]
          }
        }
      },
    };

    await tester.pumpWidget(
      MaterialApp(home: Scaffold(body: DslEmbeddedPortalView(sourceJson: jsonEncode(pkgJson)))),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('歌曲一'), findsOneWidget);
    expect(find.text('未获取到列表数据，请检查网络或重新导入规则包'), findsNothing);
  });
}
