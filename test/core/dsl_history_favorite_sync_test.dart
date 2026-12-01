import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_history_favorite_bridge.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_host_bridge.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/history/history_replay_service.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_app_host_page.dart';

DeepAppPackage _buildMockYingkePkg() => DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'biecuile-shell-template', 'name': '影客', 'version': 1, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'editorial', 'chrome': 'app-shell', 'surfaceMode': 'auto'},
      'pipelines': {
        'loadFavorites': {
          'steps': [
            {'op': 'hostQuery', 'target': 'favorites'}
          ]
        },
        'checkFavorite': {
          'steps': [
            {
              'op': 'hostQuery',
              'target': 'favorites',
              'action': 'isFavorite',
              'sourceId': r'${route.sourceId}',
              'sourceType': r'${route.sourceType}',
              'apiBase': r'${route.apiBase}',
              'itemId': r'${route.id}',
              'detailUrl': r'${route.detailUrl}',
              'title': r'${route.title}',
            }
          ]
        },
        'toggleFavorite': {
          'steps': [
            {
              'op': 'hostQuery',
              'target': 'favorites',
              'action': 'toggle',
              'sourceId': r'${params.sourceId}',
              'sourceType': r'${params.sourceType}',
              'apiBase': r'${params.apiBase}',
              'itemId': r'${params.itemId}',
              'detailUrl': r'${params.detailUrl}',
              'title': r'${params.title}',
              'cover': r'${params.cover}',
            }
          ]
        },
        'loadHistory': {
          'steps': [
            {'op': 'hostQuery', 'target': 'history'}
          ]
        },
      },
      'pages': {
        'home': {
          'title': '影客',
          'targets': ['mobile'],
          'state': {'favorites': [], 'history': []},
          'root': {'id': 'r', 'type': 'Page', 'children': []},
        },
        'detail': {
          'title': '影片详情',
          'targets': ['mobile'],
          'state': {'detail': {}, 'playlists': []},
          'root': {
            'id': 'detail_root',
            'type': 'Page',
            'children': [
              {
                'id': 'detail_header',
                'type': 'DetailHeader',
                'props': {'title': r'${route.title}', 'cover': r'${route.cover}'},
              },
            ],
          },
        },
      },
    });

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Database db;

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

  test('1. deepapp:// URI 编解码保持幂等且避免嵌套套娃', () {
    final uri = DslHistoryFavoriteBridge.buildDetailUri('biecuile-shell-template', {
      'sourceId': 'custom-cms',
      'id': 'vod-42',
      'sourceType': 'cms-json',
      'apiBase': 'https://cms.example/api.php/provide/vod/',
      'detailUrl': 'https://cms.example/detail/42',
    });
    expect(uri, startsWith('deepapp://biecuile-shell-template/detail?'));
    final parsed = DslHistoryFavoriteBridge.parseDetailUri(uri);
    expect(parsed, isNotNull);
    expect(parsed!.appId, equals('biecuile-shell-template'));
    expect(parsed.routeParams['sourceId'], equals('custom-cms'));
    expect(parsed.routeParams['id'], equals('vod-42'));
    expect(parsed.routeParams['apiBase'], equals('https://cms.example/api.php/provide/vod/'));

    // 传入已编码的 deepapp:// 作为 detailUrl 不应二次套娃
    final reEncoded = DslHistoryFavoriteBridge.buildDetailUri('biecuile-shell-template', {
      'detailUrl': uri,
      'title': '星际穿越',
    });
    expect(reEncoded, equals(uri));
  });

  test('2. 影客收藏读写直通墨海 hk_favorites 且绕过 90s 缓存实时生效', () async {
    final pkg = _buildMockYingkePkg();
    final executor = DslIsolateExecutor(dio: Dio());
    final route = {
      'sourceId': 'src-vod-1',
      'sourceType': 'cms-json',
      'apiBase': 'https://vod.example/api.php/provide/vod/',
      'id': '9981',
      'detailUrl': 'https://vod.example/detail/9981',
      'title': '星际穿越',
      'cover': 'https://img.example/interstellar.jpg',
    };

    // 首次读取为空列表
    final fav0 = await executor.execute(pkg, 'loadFavorites', {'state': const {}, 'route': const {}});
    expect(fav0.data, isEmpty);

    // 影客内点击收藏 -> 直接写入墨海 hk_favorites
    final toggledOn = await executor.execute(pkg, 'toggleFavorite', {
      'state': const {},
      'route': route,
      'params': {...route, 'itemId': '9981'},
    });
    expect(toggledOn.data['favorited'], isTrue);

    // 墨海原生表立刻查得到，且归属在「影客」下
    final nativeFavs = await AppDatabase.instance.getAllFavorites();
    expect(nativeFavs.length, equals(1));
    expect(nativeFavs.first['rule_title'], equals('影客'));
    expect(nativeFavs.first['title'], equals('星际穿越'));
    expect(nativeFavs.first['pic_url'], equals('https://img.example/interstellar.jpg'));
    expect(nativeFavs.first['detail_url'].toString(), startsWith('deepapp://biecuile-shell-template/detail?'));

    // 立即在 90s 内再次读取 loadFavorites，绝不返回旧缓存空列表，且字段完整
    final fav1 = await executor.execute(pkg, 'loadFavorites', {'state': const {}, 'route': const {}});
    final list1 = fav1.data as List;
    expect(list1.length, equals(1));
    expect(list1.first['sourceId'], equals('src-vod-1'));
    expect(list1.first['sourceType'], equals('cms-json'));
    expect(list1.first['apiBase'], equals('https://vod.example/api.php/provide/vod/'));
    expect(list1.first['id'], equals('9981'));

    // 在墨海侧取消收藏后，影客 checkFavorite 立刻感知为未收藏
    await AppDatabase.instance.removeFavorite(nativeFavs.first['id'].toString());
    final checkAfter = await executor.execute(pkg, 'checkFavorite', {'state': const {}, 'route': route});
    expect(checkAfter.data['favorited'], isFalse);
  });

  test('3. 影客起播历史写入墨海 hk_history、与播放器进度合并、且影客历史卡片不拿过期视频直链当 detailUrl', () async {
    final pkg = _buildMockYingkePkg();
    final route = {
      'sourceId': 'ysc-vod-matrix',
      'sourceType': 'deep-app',
      'apiBase': '',
      'id': 'three-body-1',
      'detailUrl': 'https://source.example/vod/three-body-1',
      'title': '三体',
      'cover': 'https://img.example/3body.jpg',
    };
    final playbackCtx = DslHistoryFavoriteBridge.buildPlaybackContext(
      pkg: pkg,
      act: {'title': '三体', 'episodeTitle': '第02集', 'resolvePlayPipeline': 'resolvePlay'},
      scope: {'route': route, 'state': {'detail': {'description': '科幻神作'}}, 'item': {'url': 'ep2-raw', 'flag': 'line1'}},
    );

    expect(playbackCtx.detailUri, startsWith('deepapp://biecuile-shell-template/detail?'));
    expect(playbackCtx.coverUrl, equals('https://img.example/3body.jpg'));
    expect(playbackCtx.detailExtra['__dslAppId'], equals('biecuile-shell-template'));

    // 起播初始落盘
    await DslHistoryFavoriteBridge.recordInitialPlaybackHistory(
      pkg: pkg,
      seriesTitle: '三体',
      episodeTitle: '第02集',
      detailUri: playbackCtx.detailUri,
      videoUrl: 'https://cdn.example/ep2.m3u8?token=expired1',
      coverUrl: playbackCtx.coverUrl,
      mediaType: 'video',
      sourceRef: playbackCtx.sourceRef,
      detailExtra: playbackCtx.detailExtra,
      episodes: const [
        {'title': '第01集', 'url': 'ep1-raw'},
        {'title': '第02集', 'url': 'ep2-raw'},
      ],
      episodeIndex: 1,
    );

    // 模拟 PlayerPage 持续播放进度更新，应合并到同一条记录且保留封面与 detailUrl
    await AppDatabase.instance.recordHistory(
      ruleTitle: pkg.name,
      seriesTitle: '三体',
      episodeTitle: '第02集',
      detailUrl: playbackCtx.detailUri,
      videoUrl: 'https://cdn.example/ep2.m3u8?token=expired1',
      picUrl: playbackCtx.coverUrl,
      mediaType: 'video',
      sourceUrl: playbackCtx.sourceRef,
      progress: 420,
      duration: 2700,
    );

    final nativeHistory = await AppDatabase.instance.getHistoryList(limit: 20);
    expect(nativeHistory.length, equals(1));
    expect(nativeHistory.first['rule_title'], equals('影客'));
    expect(nativeHistory.first['series_title'], equals('三体'));
    expect(nativeHistory.first['episode_title'], equals('第02集'));
    expect(nativeHistory.first['progress'], equals(420));
    expect(nativeHistory.first['pic_url'], equals('https://img.example/3body.jpg'));

    // 影客拉取历史列表：返回的 url/detailUrl 应是详情源地址而非过期 m3u8
    final dslHistory = await DslHostBridge.executeHostQuery(
      const {'op': 'hostQuery', 'target': 'history'},
      const {},
      appId: pkg.id,
      appName: pkg.name,
      dio: Dio(),
    ) as List;
    expect(dslHistory.length, equals(1));
    expect(dslHistory.first['sourceId'], equals('ysc-vod-matrix'));
    expect(dslHistory.first['id'], equals('three-body-1'));
    expect(dslHistory.first['detailUrl'], equals('https://source.example/vod/three-body-1'));
    expect(dslHistory.first['url'].toString(), isNot(contains('.m3u8')));
  });

  test('4. DslAppRepository 可从 hk_rules 解析影客且收藏/回跳解析链完整写入 hk_favorites', () async {
    final pkg = _buildMockYingkePkg();
    final rawJson = jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': pkg.id, 'name': pkg.name, 'version': 1, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'editorial', 'chrome': 'app-shell', 'surfaceMode': 'auto'},
      'pipelines': pkg.pipelines,
      'pages': {
        'home': {'title': '影客', 'targets': ['mobile'], 'state': {}, 'root': {'id': 'r', 'type': 'Page', 'children': []}},
        'detail': {
          'title': '影片详情',
          'targets': ['mobile'],
          'state': {'detail': {}, 'playlists': []},
          'root': {
            'id': 'detail_root',
            'type': 'Page',
            'children': [
              {'id': 'detail_header', 'type': 'DetailHeader', 'props': {'title': r'${route.title}', 'cover': r'${route.cover}'}},
            ],
          },
        },
      },
    });
    final yingkeRule = HikerRule(
      id: 'biecuile-shell-template',
      title: '影客',
      url: '',
      type: 'deep_dsl',
      sourceJson: rawJson,
    );
    await AppDatabase.instance.insertOrUpdateRule(yingkeRule);

    final resolved = await DslAppRepository.resolveAppById('biecuile-shell-template');
    expect(resolved, isNotNull);
    expect(resolved!.name, equals('影客'));

    final detailUri = DslHistoryFavoriteBridge.buildDetailUri('biecuile-shell-template', {
      'sourceId': 'src-1',
      'id': 'movie-7',
      'title': '盗梦空间',
    });
    final ref = DslHistoryFavoriteBridge.resolveDetailRef(
      detailUrl: detailUri,
      matchedRule: yingkeRule,
      title: '盗梦空间',
    );
    expect(ref, isNotNull);
    expect(ref!.appId, equals('biecuile-shell-template'));
    expect(ref.page, equals('detail'));
    expect(ref.routeParams['id'], equals('movie-7'));

    final res = await DslHistoryFavoriteBridge.executeFavoritesQuery(
      pkg.id,
      {'action': 'toggle', ...ref.routeParams},
      appName: pkg.name,
    );
    expect(res['favorited'], isTrue);

    final favs = await AppDatabase.instance.getAllFavorites();
    expect(favs.length, equals(1));
    expect(favs.first['rule_title'], equals('影客'));
    expect(favs.first['title'], equals('盗梦空间'));
    expect(favs.first['detail_url'], equals(detailUri));
  });

  testWidgets('5. DeepAppHostPage 渲染影客详情页时自动挂载原生顶部收藏按钮', (tester) async {
    final pkg = _buildMockYingkePkg();
    await tester.pumpWidget(
      MaterialApp(
        home: DeepAppHostPage(
          pkg: pkg,
          initialPage: 'detail',
          routeParams: const {'sourceId': 'src-1', 'id': 'movie-7', 'title': '盗梦空间'},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(DeepAppHostPage), findsOneWidget);
    expect(find.text('盗梦空间'), findsOneWidget);
    expect(find.text('收藏'), findsOneWidget);
  });
}
