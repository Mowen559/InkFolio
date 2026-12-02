import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/engine/python/tvbox_spider_adapter.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_detail_enrichment_service.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/local_resource_import_service.dart';
import 'package:deepcloud_mobile/core/toolkits/tmdb_toolkit_service.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/presentation/dsl/deep_page_renderer.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_detail_and_episodes.dart';

class _MockTmdbAdapter implements HttpClientAdapter {
  int requests = 0;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests += 1;
    final path = options.uri.path;
    final payload = path.contains('/search/')
        ? {
            'results': [
              {
                'id': 9527,
                'media_type': 'tv',
                'name': '演示科幻剧',
                'poster_path': '/poster_9527.jpg',
                'backdrop_path': '/bg_9527.jpg',
                'first_air_date': '2025-05-01',
                'vote_average': 8.9,
                'overview': '这是一段来自 TMDB 的详细剧情简介。',
              },
            ],
          }
        : {
            'id': 9527,
            'name': '演示科幻剧',
            'poster_path': '/poster_9527.jpg',
            'backdrop_path': '/bg_9527.jpg',
            'first_air_date': '2025-05-01',
            'vote_average': 8.9,
            'overview': '这是一段来自 TMDB 的完整长篇简介内容，包含详尽设定。',
            'genres': [
              {'name': '科幻'},
              {'name': '悬疑'},
            ],
            'credits': {
              'cast': [
                {'name': '演员甲'},
                {'name': '演员乙'},
              ],
            },
          };
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('影客体验增强、线路收敛/下载/TMDB 与 TVBox 目录/UA 修复回归测试', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('yingke_enh_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'unit.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
      TmdbToolkitService.clearCacheForTest();
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('1. TvBoxSpiderAdapter.normalizePlayerContent 正确 JSON 序列化 Map header 且目录导入去重 Py', () async {
      final norm = TvBoxSpiderAdapter.normalizePlayerContent({
        'parse': 0,
        'url': 'https://live.example.test/stream.m3u8',
        'header': {'User-Agent': 'Dalvik/2.1.0 (Linux; U; Android 12)'},
      });
      final decodedHeader = jsonDecode('${norm['header']}') as Map<String, dynamic>;
      expect(decodedHeader['User-Agent'], 'Dalvik/2.1.0 (Linux; U; Android 12)');

      final bundleDir = Directory(p.join(tempDir.path, 'tvbox_bundle'));
      final pyDir = Directory(p.join(bundleDir.path, 'py'))..createSync(recursive: true);
      final sandboxPyDir = Directory(p.join(tempDir.path, 'sandbox_py'))..createSync(recursive: true);

      File(p.join(pyDir.path, 'miguzb.py')).writeAsStringSync('class Spider:\n  pass\n');
      File(p.join(bundleDir.path, 'mg.json')).writeAsStringSync(jsonEncode({
        'sites': [
          {
            'key': 'migu_live',
            'name': '咪咕直播',
            'type': 3,
            'api': './py/miguzb.py',
            'ext': '{"rateType":4}',
          },
        ],
      }));
      File(p.join(bundleDir.path, 'channels.m3u')).writeAsStringSync(
        '#EXTM3U\n#EXTINF:-1 group-title="央视",CCTV1\nhttps://live.example.test/cctv1.m3u8\n',
      );

      final summary = await LocalResourceImportService.importDirectory(
        bundleDir.path,
        sandboxPyDirOverride: sandboxPyDir.path,
      );
      expect(summary.importedResources, 2);

      final all = await DslResourceSourceStore.loadAll();
      expect(all.length, 2);
      final pyEntry = all.firstWhere((e) => e.kind == 'tvbox_py');
      expect(pyEntry.title, '咪咕直播');
      expect(pyEntry.ext, '{"rateType":4}');
      expect(all.any((e) => e.title == 'miguzb'), isFalse);
    });

    testWidgets('2. DslDetailEnrichmentService 线路收敛保留 rawPlaylists 并支持 DslEpisodeMatrixCard 原线切换', (tester) async {
      final rawDetail = {
        'id': 'v1',
        'title': '测试连续剧',
        'playlists': [
          {
            'sourceName': '极速蓝光',
            'episodes': [
              {'name': '第1集', 'url': 'https://cdn1.example.test/1.m3u8'},
              {'name': '第2集', 'url': 'https://cdn1.example.test/2.m3u8'},
            ],
          },
          {
            'sourceName': '备用专线',
            'episodes': [
              {'name': '第1集', 'url': 'https://cdn2.example.test/1.m3u8'},
            ],
          },
        ],
      };

      final converged = DslDetailEnrichmentService.convergeDetailPlaylists(rawDetail);
      expect(converged['converged'], isTrue);
      expect((converged['playlists'] as List).length, 1);
      expect((converged['rawPlaylists'] as List).length, 2);

      final dlEps = DslDetailEnrichmentService.extractDownloadEpisodes(converged['playlists']);
      expect(dlEps.length, 2);
      expect(dlEps.first['title'], '第1集');
      expect(jsonDecode(dlEps.first['url']!)['urls'], [
        'https://cdn1.example.test/1.m3u8',
        'https://cdn2.example.test/1.m3u8',
      ]);

      final node = DeepNodeDefinition.fromJson({'id': 'ep', 'type': 'EpisodeMatrix'});
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DslEpisodeMatrixCard(
              node: node,
              playlists: (converged['playlists'] as List).cast<Map<String, dynamic>>(),
              rawPlaylists: (converged['rawPlaylists'] as List).cast<Map<String, dynamic>>(),
              onTrigger: (_, {item, index, event}) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.textContaining('已收敛 2 路'), findsOneWidget);
      expect(find.text('查看 2 线'), findsOneWidget);

      await tester.tap(find.text('查看 2 线'));
      await tester.pumpAndSettle();

      expect(find.text('极速蓝光'), findsOneWidget);
      expect(find.text('备用专线'), findsOneWidget);
      expect(find.text('收敛线路'), findsOneWidget);
    });

    test('3. TMDB 自动刮削与手动绑定持久化：跳过直播条目、非破坏补强影视元数据', () async {
      await TmdbToolkitService.saveConfig(const TmdbConfig(apiKey: 'demo_key_v3', language: 'zh-CN'));
      final adapter = _MockTmdbAdapter();
      final dio = Dio()..httpClientAdapter = adapter;

      final liveDetail = {
        'id': 'cctv1',
        'title': 'CCTV1综合',
        'sourceId': 'migu',
        'sourceType': 'tvbox_py',
        'badge': '直播',
        'playlists': [
          {
            'sourceName': '咪咕直播',
            'episodes': [
              {'name': '直播', 'url': '608807420'},
            ],
          },
        ],
      };
      final liveOut = await DslDetailEnrichmentService.enrichDetailWithTmdb(dio, liveDetail, badge: '直播');
      expect(liveOut['tmdbSkippedLive'], isTrue);
      expect(adapter.requests, 0);

      final vodDetail = {
        'id': 'vod_100',
        'title': '演示科幻剧',
        'sourceId': 'cms_1',
        'detailUrl': 'https://cms.example.test/100',
        'referer': 'https://cms.example.test/',
        'description': '',
        'playlists': [
          {
            'sourceName': '主力',
            'episodes': [
              {'name': '第1集', 'url': 'https://cdn.example.test/1.m3u8'},
            ],
          },
        ],
      };
      final enriched = await DslDetailEnrichmentService.enrichDetailWithTmdb(dio, vodDetail);
      expect(enriched['tmdbMatched'], isTrue);
      expect(enriched['rating'], '8.9');
      expect(enriched['genres'], '科幻 / 悬疑');
      expect(enriched['backdrop'], contains('/bg_9527.jpg'));
      expect(enriched['referer'], 'https://cms.example.test/');
      expect((enriched['playlists'] as List).length, 1);

      final seed = DslDetailEnrichmentService.buildDetailBindingSeed(vodDetail);
      await DslDetailEnrichmentService.saveManualTmdbBinding(seed, {'tmdbId': 8888, 'mediaType': 'movie', 'title': '手动锁定片'});
      final savedBinding = await DslDetailEnrichmentService.loadManualTmdbBinding(seed);
      expect(savedBinding?['tmdbId'], '8888');
    });

    testWidgets('4. 首页 Grid/Rail offset 切片与 Section hideWhenEmpty 条件隐藏生效', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 820));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      final pkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {'id': 'slice-test', 'name': '切片测试', 'version': 1, 'entryPage': 'home'},
        'pages': {
          'home': {
            'title': '首页',
            'root': {
              'id': 'root',
              'type': 'Page',
              'children': [
                {
                  'id': 'sec_empty',
                  'type': 'Section',
                  'props': {'title': '正在追更', 'hideWhenEmpty': true},
                  'children': [
                    {
                      'id': 'r_empty',
                      'type': 'Rail',
                      'bind': r'${state.tracking}',
                      'itemTemplate': {'id': 'c0', 'type': 'MediaCard', 'variant': 'poster'},
                    },
                  ],
                },
                {
                  'id': 'sec_sliced',
                  'type': 'Section',
                  'props': {'title': '精选分片'},
                  'children': [
                    {
                      'id': 'grid_sliced',
                      'type': 'Grid',
                      'props': {
                        'columns': {'desktop': 3},
                        'offset': 1,
                        'maxItems': 2,
                      },
                      'bind': r'${state.items}',
                      'itemTemplate': {'id': 'c1', 'type': 'MediaCard', 'variant': 'poster'},
                    },
                  ],
                },
              ],
            },
          },
        },
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepPageRenderer(
              pkg: pkg,
              root: pkg.pages['home']!.root,
              state: const {
                'tracking': [],
                'items': [
                  {'id': '0', 'title': '头条第一部', 'cover': ''},
                  {'id': '1', 'title': '焦点第二部', 'cover': ''},
                  {'id': '2', 'title': '焦点第三部', 'cover': ''},
                  {'id': '3', 'title': '普通第四部', 'cover': ''},
                ],
              },
              onTriggerActions: (_, {item, index, event}) {},
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('正在追更'), findsNothing);
      expect(find.text('头条第一部'), findsNothing);
      expect(find.text('焦点第二部'), findsOneWidget);
      expect(find.text('焦点第三部'), findsOneWidget);
      expect(find.text('普通第四部'), findsNothing);
    });
  });
}
