import 'dart:async';
import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_favorite_replay_helper.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_history_favorite_bridge.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_host_bridge.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/player/models/music_track.dart';
import 'package:deepcloud_mobile/core/toolkits/series_tracker_service.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/pages/favorites/favorites_grid_tab_view.dart';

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
    final executor = DslIsolateExecutor(
      dio: Dio(),
      capabilityPolicy: DslCapabilityPolicy(prompt: (_, __, ___) async => true),
    );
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
    final policy = DslCapabilityPolicy(prompt: (_, __, ___) async => true);
    final dslHistory = await policy.run(
      pkg.id,
      () => DslHostBridge.executeHostQuery(
        const {'op': 'hostQuery', 'target': 'history'},
        const {},
        appId: pkg.id,
        appName: pkg.name,
        dio: Dio(),
      ),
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

  testWidgets('5. DeepAppHostPage 渲染影客详情页时仅保留返回片库悬浮按钮，不再显示顶部冗余收藏按钮', (tester) async {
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
    expect(find.text('返回片库'), findsOneWidget);
    expect(find.text('收藏'), findsNothing);
    expect(find.text('已收藏'), findsNothing);
  });

  testWidgets('6. 市场带分组前缀主键 (tool:biecuile-shell-template) 与轻量 metadata matchedRule 可从墨海「我的收藏」回跳详情页',
      (tester) async {
    final pkg = _buildMockYingkePkg();
    final rawJson = jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': pkg.id, 'name': pkg.name, 'version': 3, 'entryPage': 'home'},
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
    await tester.runAsync(() async {
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(
          id: 'tool:biecuile-shell-template',
          title: '影客',
          url: 'deepapp://biecuile-shell-template',
          type: 'deep_dsl',
          sourceJson: rawJson,
        ),
      );

      final resolved = await DslAppRepository.resolveAppById('biecuile-shell-template');
      expect(resolved, isNotNull);
      expect(resolved!.id, equals('biecuile-shell-template'));
    });

    final lightMatched = HikerRule(
      id: 'tool:biecuile-shell-template',
      title: '影客',
      url: 'deepapp://biecuile-shell-template',
      type: 'deep_dsl',
    );
    const favUrl = 'deepapp://biecuile-shell-template/detail?sourceId=tvbox_py_7fcb8555f4be&id=608807420&sourceType=tvbox_py&detailUrl=608807420';
    late BuildContext hostCtx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) {
            hostCtx = ctx;
            return const Scaffold(body: Text('收藏宿主'));
          },
        ),
      ),
    );

    await tester.runAsync(() async {
      unawaited(
        DslHistoryFavoriteBridge.openFavoriteEntry(
          hostCtx,
          const {},
          title: 'CCTV1综合',
          ruleTitle: '影客',
          detailUrl: favUrl,
          matchedRule: lightMatched,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(DeepAppHostPage), findsOneWidget);
    expect(find.text('CCTV1综合'), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  test('7. 多规则超过 50 条历史记录时 loadHistoryForDsl 仍保留影客自身记录，且追更保留 sourceType/apiBase/detailUrl', () async {
    final pkg = _buildMockYingkePkg();
    await AppDatabase.instance.recordHistory(
      ruleTitle: pkg.name,
      seriesTitle: 'CCTV1综合',
      episodeTitle: '直播',
      detailUrl: 'deepapp://biecuile-shell-template/detail?sourceId=tvbox_py_1&id=608807420&sourceType=tvbox_py&detailUrl=608807420',
      videoUrl: 'http://live.example/cctv1.m3u8',
      mediaType: 'video',
    );
    await db.transaction((txn) async {
      final baseTs = DateTime.now().millisecondsSinceEpoch + 1000;
      for (var i = 0; i < 60; i++) {
        await txn.insert('hk_history', {
          'rule_title': '其他规则',
          'series_title': '外来影片_$i',
          'episode_title': '第1集',
          'detail_url': 'https://other.example/vod/$i',
          'video_url': 'https://other.example/v/$i.m3u8',
          'progress': 0,
          'duration': 0,
          'update_time': baseTs + i,
          'media_type': 'video',
        });
      }
    });

    final dslHistory = await DslHistoryFavoriteBridge.loadHistoryForDsl('biecuile-shell-template');
    expect(dslHistory.any((e) => e['title'] == 'CCTV1综合'), isTrue);

    final trackOn = await SeriesTrackerService.toggleTrack(
      sourceId: 'tvbox_py_1',
      sourceType: 'tvbox_py',
      apiBase: '/py/miguzb.py',
      detailUrl: '608807420',
      itemId: '608807420',
      title: 'CCTV1综合',
    );
    expect(trackOn['tracked'], isTrue);
    final trackedCards = (await SeriesTrackerService.loadTracked()).map((e) => e.toCardMap()).toList();
    expect(trackedCards.single['sourceType'], equals('tvbox_py'));
    expect(trackedCards.single['apiBase'], equals('/py/miguzb.py'));
    expect(trackedCards.single['detailUrl'], equals('608807420'));
  });

  testWidgets('8. DeepPageRenderer 支持裸 bind 路径与 \${state.*} 两种写法并正确渲染网格卡片', (tester) async {
    final pkg = DeepAppPackage.fromJson({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'bind-test', 'name': '影客', 'version': 3, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'editorial', 'chrome': 'app-shell', 'surfaceMode': 'auto'},
      'pipelines': const {},
      'pages': {
        'home': {
          'title': '影客',
          'targets': ['mobile'],
          'state': const {},
          'root': {'id': 'r', 'type': 'Page', 'children': []},
        }
      },
    });
    final rootNode = DeepNodeDefinition.fromJson({
      'id': 'col',
      'type': 'Column',
      'children': [
        {
          'id': 'bare_grid',
          'type': 'Grid',
          'props': {'columns': {'desktop': 3, 'mobile': 2}, 'gap': 8},
          'bind': 'state.favorites',
          'itemTemplate': {'id': 'c1', 'type': 'MediaCard', 'props': {'showCornerRibbon': false}},
        },
        {
          'id': 'braced_grid',
          'type': 'Grid',
          'props': {'columns': {'desktop': 3, 'mobile': 2}, 'gap': 8},
          'bind': r'${state.history}',
          'itemTemplate': {'id': 'c2', 'type': 'MediaCard', 'props': {'showCornerRibbon': false}},
        },
      ],
    });

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DeepPageRenderer(
            pkg: pkg,
            root: rootNode,
            state: const {
              'favorites': [{'id': '1', 'title': '裸路径收藏片'}],
              'history': [{'id': '2', 'title': '插值路径历史片'}],
            },
            onTriggerActions: (_, {item, index, event}) {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('裸路径收藏片'), findsOneWidget);
    expect(find.text('插值路径历史片'), findsOneWidget);
  });

  testWidgets('9. 枕音无 detail 页时歌单收藏回退至 playlist 页、单曲收藏直达音频舞台并展示音符兜底封面', (tester) async {
    final zhenyinJson = jsonEncode({
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'zhenyin-music', 'name': '枕音', 'version': 3, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'editorial', 'chrome': 'app-shell', 'surfaceMode': 'auto'},
      'pipelines': {
        'resolveSongUrl': {'steps': []},
      },
      'pages': {
        'home': {
          'title': '枕音首页',
          'targets': ['mobile'],
          'state': {},
          'root': {
            'id': 'home_root',
            'type': 'Page',
            'children': [
              {
                'id': 'song_row',
                'type': 'ListTile',
                'onClick': [
                  {'type': 'playMedia', 'resolvePlayPipeline': 'resolveSongUrl'}
                ],
              },
            ],
          },
        },
        'playlist': {
          'title': '歌单详情',
          'targets': ['mobile'],
          'state': {},
          'root': {
            'id': 'pl_root',
            'type': 'Page',
            'children': [
              {'id': 'pl_title', 'type': 'DetailHeader', 'props': {'title': r'${route.title}'}},
            ],
          },
        },
      },
    });
    final lightRule = HikerRule(
      id: 'tool:zhenyin-music',
      title: '枕音',
      url: 'deepapp://zhenyin-music',
      type: 'deep_dsl',
    );
    await tester.runAsync(() async {
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(
          id: 'tool:zhenyin-music',
          title: '枕音',
          url: 'deepapp://zhenyin-music',
          type: 'deep_dsl',
          sourceJson: zhenyinJson,
        ),
      );
    });

    // 9a. FavoritesGridTabView 对音频收藏在无封面时展示音符图标而非电影打板兜底
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FavoritesGridTabView(
            favorites: const [
              {
                'title': '风言风语 (空灵版) - 庄东茹',
                'rule_title': '枕音',
                'detail_url': 'deepapp://zhenyin-music/detail?id=228908&kwRid=228908&artist=%E5%BA%84%E4%B8%9C%E8%8C%B9&mediaType=audio',
                'pic_url': '',
              },
            ],
            rulesByTitle: {'枕音': lightRule},
            onRemoveFavorite: (_) {},
            onRefresh: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byIcon(Icons.music_note_rounded), findsOneWidget);

    // 9b. 单曲收藏点击后直达音频舞台构曲并保留 resolveSongUrl 管线与 kwRid 参数
    AudioTrack? launchedTrack;
    DslFavoriteReplayHelper.debugAudioTrackLauncher = (_, track) async {
      launchedTrack = track;
    };
    addTearDown(() => DslFavoriteReplayHelper.debugAudioTrackLauncher = null);

    late BuildContext hostCtx;
    await tester.pumpWidget(
      MaterialApp(
        routes: {
          '/detail': (_) => const Scaffold(body: Text('SHOULD_NOT_OPEN_HIKER_DETAIL')),
        },
        home: Builder(
          builder: (ctx) {
            hostCtx = ctx;
            return const Scaffold(body: Text('收藏宿主'));
          },
        ),
      ),
    );

    await tester.runAsync(() async {
      await DslFavoriteReplayHelper.openFavoriteEntry(
        hostCtx,
        const {},
        title: '风言风语 (空灵版)',
        ruleTitle: '枕音',
        detailUrl: 'deepapp://zhenyin-music/detail?id=228908&kwRid=228908&artist=%E5%BA%84%E4%B8%9C%E8%8C%B9&mediaType=audio',
        matchedRule: lightRule,
      );
    });
    expect(launchedTrack, isNotNull);
    expect(launchedTrack!.title, contains('风言风语'));
    expect(launchedTrack!.artist, equals('庄东茹'));
    expect(launchedTrack!.pageParams?['__dslResolvePlayPipeline'], equals('resolveSongUrl'));
    expect(launchedTrack!.pageParams?['__dslResolvePlayParams']?['kwRid'], equals('228908'));
    expect(find.text('SHOULD_NOT_OPEN_HIKER_DETAIL'), findsNothing);

    // 9c. 歌单收藏（无 mediaType=audio，仅带 id）回退至 playlist 页而非报错
    await tester.runAsync(() async {
      unawaited(
        DslFavoriteReplayHelper.openFavoriteEntry(
          hostCtx,
          const {},
          title: '深夜助眠歌单',
          ruleTitle: '枕音',
          detailUrl: 'deepapp://zhenyin-music/detail?id=3779629',
          matchedRule: lightRule,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(DeepAppHostPage), findsOneWidget);
    expect(find.text('深夜助眠歌单'), findsOneWidget);
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('10. 未安装小程序的 deepapp:// 收藏不强跳视频详情页，而是提示未安装；海阔规则收藏自动补全完整规则脚本', (tester) async {
    await tester.runAsync(() async {
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(
          id: 'hiker_full_1',
          title: '海阔测试影视',
          url: 'https://hiker.example/home',
          type: 'video',
          findRule: 'js:setResult([])',
        ),
      );
    });

    final lightHikerRule = HikerRule(
      id: 'hiker_full_1',
      title: '海阔测试影视',
      url: 'https://hiker.example/home',
      type: 'video',
    );
    HikerRule? receivedRule;
    late BuildContext hostCtx;
    await tester.pumpWidget(
      MaterialApp(
        routes: {
          '/detail': (ctx) {
            final args = ModalRoute.of(ctx)?.settings.arguments as Map<String, dynamic>?;
            receivedRule = args?['rule'] as HikerRule?;
            return const Scaffold(body: Text('HIKER_DETAIL_OPENED'));
          },
        },
        home: Builder(
          builder: (ctx) {
            hostCtx = ctx;
            return const Scaffold(body: Text('收藏宿主'));
          },
        ),
      ),
    );

    // 10a. 未安装的 deepapp:// 给出提示而不跳 /detail
    await tester.runAsync(() async {
      await DslFavoriteReplayHelper.openFavoriteEntry(
        hostCtx,
        const {},
        title: '未知小程序条目',
        ruleTitle: '未知小程序',
        detailUrl: 'deepapp://uninstalled-app/detail?id=99',
      );
    });
    await tester.pump();
    expect(find.text('该收藏所属小程序尚未安装或无可回溯页面'), findsOneWidget);
    expect(find.text('HIKER_DETAIL_OPENED'), findsNothing);

    // 10b. 仅持轻量元数据的海阔规则收藏会自动补全 findRule 后再进入 /detail
    await tester.runAsync(() async {
      unawaited(
        DslFavoriteReplayHelper.openFavoriteEntry(
          hostCtx,
          const {},
          title: '测试影片',
          ruleTitle: '海阔测试影视',
          detailUrl: 'https://hiker.example/vod/1',
          matchedRule: lightHikerRule,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 120));
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('HIKER_DETAIL_OPENED'), findsOneWidget);
    expect(receivedRule?.findRule, equals('js:setResult([])'));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
