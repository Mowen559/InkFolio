import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_action_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_episode_play_resolver.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_expression_and_extractors.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_history_favorite_bridge.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/player/episode_preloader_service.dart';
import 'package:deepcloud_mobile/core/player/hiker_media_action.dart';
import 'package:deepcloud_mobile/core/player/m3u8_quality_service.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_track_controller.dart';

Map<String, dynamic> _rawResolvePlayPkgJson() => {
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'yingke-next-ep-test', 'name': '影客测试', 'version': 1, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'editorial', 'chrome': 'app-shell', 'surfaceMode': 'auto'},
      'pipelines': {
        'resolvePlay': {
          'steps': [
            {
              'op': 'callProvider',
              'legacyHikerBridge': <String, dynamic>{},
              'fallback': {
                'url': r'https://cdn.example.com/${item.flag}/${item.url}.m3u8',
                'header': {'Referer': r'https://ref.example.com/${route.id}', 'User-Agent': 'YingKeTest/1.0'},
              },
            }
          ],
        },
      },
      'pages': {
        'home': {
          'title': '首页',
          'targets': ['mobile'],
          'root': {'id': 'r', 'type': 'Page', 'children': []},
        },
      },
    };

DeepAppPackage _buildResolvePlayPkg() => DeepAppPackage.fromJson(_rawResolvePlayPkgJson());

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Database db;

  setUp(() async {
    DslIsolateExecutor.evictAllForTest();
    DslEpisodePlayResolver.debugResolveOverride = null;
    MultiLineRacingEngine.instance.debugResolveOverride = null;
    MultiLineRacingEngine.instance.debugHttpProbeOverride = null;
    EpisodePreloaderService.instance.clearAll();
    db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    await DatabaseSchemaMigrator.ensureTableColumns(db);
    AppDatabase.instance.setDatabaseForTesting(db);
  });

  tearDown(() async {
    DslEpisodePlayResolver.debugResolveOverride = null;
    MultiLineRacingEngine.instance.debugHttpProbeOverride = null;
    EpisodePreloaderService.instance.clearAll();
    AppDatabase.instance.setDatabaseForTesting(null);
    await db.close();
  });

  test('1. 合流与抽屉选集保留当前选中线路及各源 urlFlags', () {
    final playlists = <Map<String, dynamic>>[
      {
        'sourceId': 'line1',
        'sourceName': '蓝光A',
        'episodes': [
          {'id': 'a1', 'name': '第1集', 'url': 'tokA_1'},
          {'id': 'a2', 'name': '第2集', 'url': 'tokA_2'},
        ],
      },
      {
        'sourceId': 'line2',
        'sourceName': '备用B',
        'episodes': [
          {'id': 'b1', 'name': '第1集', 'url': 'tokB_1'},
          {'id': 'b2', 'name': '第2集', 'url': 'tokB_2'},
        ],
      },
    ];

    // 未合流时点击线路 2 条目，抽屉应精确抽取线路 2 而非硬编码 first
    final line2Eps = DslActionExecutor.extractDrawerEpisodes({
      'item': {'id': 'b1', 'name': '第1集', 'url': 'tokB_1', 'flag': '备用B'},
      'state': {'detail': {'playlists': playlists}},
    });
    expect(line2Eps, isNotNull);
    expect(line2Eps!.length, 2);
    expect(line2Eps[1]['url'], 'tokB_2');
    expect(line2Eps[1]['flag'], '备用B');

    // 合流后应保留每条候选源对应的 urlFlags
    final unified = DslExpressionAndExtractors.mergePlaylistsToUnified(playlists);
    final drawer = DslActionExecutor.extractDrawerEpisodes({
      'item': {'id': 'u_0', 'name': '第1集', 'url': 'tokA_1'},
      'state': {'detail': {'playlists': unified}},
    });
    expect(drawer, isNotNull);
    expect(drawer![1]['flag'], '蓝光A');
    final decodedFlags = jsonDecode(drawer[1]['dslUrlFlags']!) as Map<String, dynamic>;
    expect(decodedFlags['tokA_2'], '蓝光A');
    expect(decodedFlags['tokB_2'], '备用B');
    final payload = jsonDecode(drawer[1]['url']!) as Map<String, dynamic>;
    expect(payload['urls'], ['tokA_2', 'tokB_2']);
  });

  test('2. needsDslResolution 精确区分未解析 token/网盘链接与已解析 HTTP 直链', () {
    const dslParams = {
      '__dslAppId': 'yingke-vod',
      '__dslResolvePlayPipeline': 'resolvePlay',
    };
    expect(DslEpisodePlayResolver.needsDslResolution('ES48JDItToken', pageParams: dslParams), isTrue);
    expect(DslEpisodePlayResolver.needsDslResolution('608807420', pageParams: dslParams), isTrue);
    expect(DslEpisodePlayResolver.needsDslResolution('https://pan.quark.cn/s/abc123', pageParams: dslParams), isTrue);
    expect(DslEpisodePlayResolver.needsDslResolution('https://cdn.example.com/ep1/index.m3u8', pageParams: dslParams), isFalse);
    expect(DslEpisodePlayResolver.needsDslResolution('file:///tmp/ep1.mp4', pageParams: dslParams), isFalse);
    expect(DslEpisodePlayResolver.needsDslResolution(r'D:\videos\ep1.mp4', pageParams: dslParams), isFalse);
    expect(DslEpisodePlayResolver.needsDslResolution('ES48JDItToken', pageParams: const {}), isFalse);
  });

  test('3. 切集/连播通过 PlayerTrackController 与 MultiLineRacingEngine 触发 resolvePlay 并透传 flag 与 header', () async {
    final pkg = _buildResolvePlayPkg();
    final ctx = DslHistoryFavoriteBridge.buildPlaybackContext(
      pkg: pkg,
      act: {
        'type': 'playMedia',
        'title': '测试剧集',
        'episodeTitle': '第1集',
        'resolvePlayPipeline': 'resolvePlay',
        'params': {'customArg': '1'},
      },
      scope: {
        'route': {'id': 'vod_99', 'sourceId': 'py_demo'},
        'item': {'name': '第1集', 'url': 'tokA_1', 'flag': '蓝光A'},
        'state': {'detail': {'cover': 'https://img.example.com/c.jpg'}},
      },
    );

    final episodes = <Map<String, String>>[
      {'title': '第1集', 'url': 'tokA_1', 'flag': '蓝光A'},
      {
        'title': '第2集',
        'url': jsonEncode({'names': ['优选源 1', '优选源 2'], 'urls': ['tokA_2', 'tokB_2']}),
        'flag': '蓝光A',
        'dslUrlFlags': jsonEncode({'tokA_2': '蓝光A', 'tokB_2': '备用B'}),
      },
    ];

    final ep2Params = DslEpisodePlayResolver.withEpisodeParams(ctx.detailExtra, episodes, 1);
    final seenScopes = <Map<String, dynamic>>[];
    DslEpisodePlayResolver.debugResolveOverride = ({
      required String appId,
      required String pipelineName,
      required Map<String, dynamic> scope,
      bool bypassCache = true,
    }) async {
      seenScopes.add(scope);
      final url = '${scope['url']}';
      final flag = '${scope['flag']}';
      return {
        'url': 'https://stream.example.com/$flag/$url.m3u8',
        'header': {'Referer': 'https://ref.example.com/$flag'},
      };
    };

    // 3a) 多线竞速链路不得再因无 @lazyRule 而跳过求值
    MultiLineRacingEngine.instance.debugHttpProbeOverride = (finalUrl, headers, cancelToken) async => (
          statusCode: 200,
          data: '#EXTM3U\n#EXTINF:5,\n0.ts\n'.codeUnits,
          contentType: 'application/vnd.apple.mpegurl',
        );
    final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
      rawPlayUrl: episodes[1]['url']!,
      ruleTitle: pkg.name,
      detailUrl: ctx.detailUri,
      position: 1,
      pageParams: ep2Params,
      cancelled: Completer<void>().future,
    );
    expect(winner.isDirectlyPlayable, isTrue);
    expect(winner.playUrl, anyOf('https://stream.example.com/蓝光A/tokA_2.m3u8', 'https://stream.example.com/备用B/tokB_2.m3u8'));
    expect(winner.headers['Referer'], isNotEmpty);

    // 3b) Fallback 多轨解析链路同样不得短路跳过未解析 token
    final req = Completer<void>();
    final fallbackRes = await PlayerTrackController.resolveFallbackTracksFastFirst(
      initialTracks: [
        const M3u8Track(label: '源1', url: 'tokA_2', bandwidth: 0, isDefault: true),
        const M3u8Track(label: '源2', url: 'tokB_2', bandwidth: 0, isDefault: false),
      ],
      request: req,
      isCurrentEpisode: (r) => !r.isCompleted,
      failedTrackUrls: <String>{},
      pageParams: ep2Params,
      resolveTrack: (track, r) async {
        final entries = await resolveHikerVideoSource(
          HikerPlaybackEntry(label: track.label, url: track.url, headers: track.headers),
          ruleTitle: pkg.name,
          detailUrl: ctx.detailUri,
          pageParams: ep2Params,
          position: 1,
          cancelled: r.future,
        );
        return entries
            .map((e) => M3u8Track(label: e.label, url: e.url, bandwidth: 0, isDefault: track.isDefault, headers: e.headers))
            .toList();
      },
    );
    expect(fallbackRes, isNotNull);
    expect(fallbackRes!.chosen.url, anyOf('https://stream.example.com/蓝光A/tokA_2.m3u8', 'https://stream.example.com/备用B/tokB_2.m3u8'));
    expect(seenScopes.any((s) => s['url'] == 'tokA_2' && s['flag'] == '蓝光A'), isTrue);
    expect(seenScopes.any((s) => (s['params'] as Map?)?['customArg'] == '1'), isTrue);

    // 3c) 下一集静默预加载也注入 flag 上下文并成功预解析（多源走 1200ms 竞速窗口）
    EpisodePreloaderService.instance.preloadEpisodeAt(
      episodes: episodes,
      episodeIndex: 1,
      ruleTitle: pkg.name,
      detailUrl: ctx.detailUri,
      pageParams: ctx.detailExtra,
    );
    PreloadedEpisodeEntry? preloaded;
    for (var attempt = 0; attempt < 35; attempt++) {
      preloaded = EpisodePreloaderService.instance.peekFresh(
        ruleTitle: pkg.name,
        detailUrl: ctx.detailUri,
        episodeIndex: 1,
        rawUrl: episodes[1]['url']!,
      );
      if (preloaded != null) break;
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    expect(preloaded, isNotNull);
    expect(preloaded!.playUrl, anyOf('https://stream.example.com/蓝光A/tokA_2.m3u8', 'https://stream.example.com/备用B/tokB_2.m3u8'));
  });

  test('4. 真实 DslIsolateExecutor + AppDatabase 安装包端到端解析下一集', () async {
    await DslAppRepository.saveRawPackageJson(_rawResolvePlayPkgJson());
    final resolved = await DslEpisodePlayResolver.resolveSingleUrl(
      '608807420',
      pageParams: const {
        '__dslAppId': 'yingke-next-ep-test',
        '__dslResolvePlayPipeline': 'resolvePlay',
        '__dslRoute': {'id': 'vod_77'},
        '__dslCurrentFlag': '自建专线',
      },
    );
    expect(resolved, isNotNull);
    expect(resolved!.url, 'https://cdn.example.com/自建专线/608807420.m3u8');
    expect(resolved.headers['Referer'], 'https://ref.example.com/vod_77');
    expect(resolved.headers['User-Agent'], 'YingKeTest/1.0');
  });

  test('5. 切集动态重算 __dslResolvePlayParamsTemplate，绝不沿用首集冻死的 url/id/flag/episodeId', () async {
    final pkg = _buildResolvePlayPkg();
    final ctx = DslHistoryFavoriteBridge.buildPlaybackContext(
      pkg: pkg,
      rawAct: {
        'type': 'playMedia',
        'resolvePlayPipeline': 'resolvePlay',
        'params': {
          'sourceId': r'${route.sourceId}',
          'id': r'${item.url}',
          'url': r'${item.url}',
          'flag': r'${item.flag}',
          'episodeId': r'${item.url}',
        },
      },
      act: {
        'type': 'playMedia',
        'title': '测试剧集',
        'episodeTitle': '第1集',
        'resolvePlayPipeline': 'resolvePlay',
        'params': {
          'sourceId': 'py_demo',
          'id': 'ep1_tok',
          'url': 'ep1_tok',
          'flag': '蓝光A',
          'episodeId': 'ep1_tok',
        },
      },
      scope: {
        'route': {'id': 'vod_99', 'sourceId': 'py_demo'},
        'item': {'name': '第1集', 'url': 'ep1_tok', 'flag': '蓝光A'},
        'state': {'detail': {'cover': 'https://img.example.com/c.jpg'}},
      },
    );

    final drawer = DslActionExecutor.extractDrawerEpisodes({
      'item': {'id': 'a1', 'name': '第1集', 'url': 'ep1_tok', 'flag': '蓝光A'},
      'state': {
        'detail': {
          'playlists': [
            {
              'sourceName': '蓝光A',
              'episodes': [
                {'id': 'a1', 'name': '第1集', 'url': 'ep1_tok', 'flag': '蓝光A'},
                {'id': 'a2', 'name': '第2集', 'url': 'ep2_tok', 'flag': '备用B'},
              ],
            }
          ]
        }
      },
    });
    expect(drawer, isNotNull);
    final ep2Params = DslEpisodePlayResolver.withEpisodeParams(ctx.detailExtra, drawer, 1);
    Map<String, dynamic>? capturedScope;
    DslEpisodePlayResolver.debugResolveOverride = ({
      required String appId,
      required String pipelineName,
      required Map<String, dynamic> scope,
      bool bypassCache = true,
    }) async {
      capturedScope = scope;
      final p = scope['params'] as Map<String, dynamic>;
      return {'url': 'https://stream.example.com/${p['flag']}/${p['url']}.m3u8'};
    };

    final resolved = await DslEpisodePlayResolver.resolveSingleUrl('ep2_tok', pageParams: ep2Params);
    expect(resolved, isNotNull);
    expect(resolved!.url, 'https://stream.example.com/备用B/ep2_tok.m3u8');
    expect((capturedScope?['item'] as Map?)?['url'], 'ep2_tok');
    expect((capturedScope?['item'] as Map?)?['flag'], '备用B');
    expect((capturedScope?['params'] as Map?)?['url'], 'ep2_tok');
    expect((capturedScope?['params'] as Map?)?['id'], 'ep2_tok');
    expect((capturedScope?['params'] as Map?)?['flag'], '备用B');
    expect((capturedScope?['params'] as Map?)?['episodeId'], 'ep2_tok');
    expect((capturedScope?['params'] as Map?)?['sourceId'], 'py_demo');
  });

  test('6. 未解析 HTTP(S) 剧集页/API 地址在切集时必须触发 resolvePlay 且只执行一次不循环', () async {
    const dslParams = {
      '__dslAppId': 'yingke-vod',
      '__dslResolvePlayPipeline': 'resolvePlay',
      '__dslResolvePlayParams': {'url': 'https://site.example.com/play/1-1'},
    };
    expect(
      DslEpisodePlayResolver.needsDslResolution('https://site.example.com/play/1-2', pageParams: dslParams),
      isTrue,
    );
    expect(
      DslEpisodePlayResolver.needsDslResolution('https://cdn.example.com/live/ep2.m3u8?sig=1', pageParams: dslParams),
      isFalse,
    );

    var invokeCount = 0;
    DslEpisodePlayResolver.debugResolveOverride = ({
      required String appId,
      required String pipelineName,
      required Map<String, dynamic> scope,
      bool bypassCache = true,
    }) async {
      invokeCount++;
      expect((scope['params'] as Map?)?['url'], 'https://site.example.com/play/1-2');
      // 模拟返回不带 .m3u8 后缀的动态代理流地址，验证不会递归死循环再次调用 resolvePlay
      return {'url': 'https://cdn.example.com/stream?token=ep2_ok'};
    };

    final entries = await resolveHikerVideoSource(
      const HikerPlaybackEntry(label: '主线', url: 'https://site.example.com/play/1-2'),
      ruleTitle: '影客',
      detailUrl: 'deepapp://yingke/detail',
      pageParams: dslParams,
      position: 1,
      cancelled: Completer<void>().future,
    );
    expect(invokeCount, 1);
    expect(entries.length, 1);
    expect(entries.first.url, 'https://cdn.example.com/stream?token=ep2_ok');
  });

  test('7. 海阔详情页单集 itemExtra 在切集时合并进 pageParams', () {
    final episodes = [
      {'title': '第1集', 'url': 'u1', 'itemExtra': jsonEncode({'vid': '101'})},
      {'title': '第2集', 'url': 'u2', 'itemExtra': jsonEncode({'vid': '202', 'token': 't2'})},
    ];
    final merged = DslEpisodePlayResolver.withEpisodeParams({'ruleKey': 'k'}, episodes, 1);
    expect(merged?['ruleKey'], 'k');
    expect(merged?['vid'], '202');
    expect(merged?['token'], 't2');
  });
}
