import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/engine/catvod/catvod_node_host_client.dart';
import 'package:deepcloud_mobile/core/player/player_picture_config_service.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_extended_toolkit_router.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_toolkit_catalog_router.dart';
import 'package:deepcloud_mobile/core/toolkits/local_resource_import_service.dart';
import 'package:deepcloud_mobile/core/toolkits/series_tracker_service.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';

class _FakeMpvPlayer {
  final Map<String, String> properties = {};

  Future<void> setProperty(String key, String value) async {
    properties[key] = value;
  }
}

const String _mockCatVodIndexJs = r'''
exports.start = async function () {
  const srv = globalThis.catServerFactory((req, res) => {
    let body = '';
    req.on('data', (c) => (body += c));
    req.on('end', () => {
      res.setHeader('content-type', 'application/json; charset=utf-8');
      const data = body ? JSON.parse(body) : {};
      if (req.url === '/home') {
        res.end(JSON.stringify({
          class: [{ type_id: 'movie', type_name: '电影' }],
          list: [{ vod_id: 'cv1', vod_name: '猫源测试片', vod_pic: 'https://img.example/c1.jpg', vod_remarks: 'HD' }],
        }));
      } else if (req.url === '/category') {
        res.end(JSON.stringify({
          list: [{ vod_id: 'cv2', vod_name: '分类' + data.id, vod_pic: '', vod_remarks: '第1集' }],
        }));
      } else if (req.url === '/search') {
        res.end(JSON.stringify({
          list: [{ vod_id: 'cv3', vod_name: '搜到-' + data.wd, vod_pic: '', vod_remarks: '4K' }],
        }));
      } else if (req.url === '/detail') {
        res.end(JSON.stringify({
          list: [{
            vod_id: data.id,
            vod_name: '猫源测试片',
            vod_pic: 'https://img.example/c1.jpg',
            vod_content: '简介内容',
            vod_play_from: '主线',
            vod_play_url: '第01集$id_1#第02集$id_2',
          }],
        }));
      } else if (req.url === '/play') {
        res.end(JSON.stringify({ url: 'https://cdn.example/' + data.id + '.m3u8', parse: 0 }));
      } else {
        res.statusCode = 404;
        res.end('{}');
      }
    });
  });
  await new Promise((resolve) => srv.listen(0, '127.0.0.1', resolve));
};
''';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('CatVod Node Worker / 追更中 / 画面均衡工具包内核测试', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('cat_tk_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
      CatVodNodeHostClient.instance.debugWorkingDirOverride = tempDir.path;
    });

    tearDown(() async {
      await CatVodNodeHostClient.instance.dispose();
      CatVodNodeHostClient.instance.debugWorkingDirOverride = null;
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    test('CatVod ZIP 导入与 Node Worker 全阶段路由 + 探活', () async {
      final zipFile = File(p.join(tempDir.path, 'demo_cat.zip'));
      final archive = Archive()..addFile(ArchiveFile.string('pkg/index.js', _mockCatVodIndexJs));
      await zipFile.writeAsBytes(ZipEncoder().encode(archive)!);

      final summary = await LocalResourceImportService.importZipFile(
        zipFile.path,
        sandboxPyDirOverride: p.join(tempDir.path, 'sandbox_py'),
      );
      expect(summary.importedResources, 1);

      final sources = await DslResourceSourceStore.loadAll(kindFilter: 'tvbox_cat');
      expect(sources.length, 1);
      final catEntry = sources.first;
      expect(catEntry.badgeLabel, 'CatVod/JS');

      final dio = Dio();
      final probe = await DslExtendedToolkitRouter.queryExtendedToolkit(
        'catvod',
        'probe',
        {'sourceId': catEntry.id},
        dio,
      ) as Map;
      expect(probe['ok'], isTrue);

      final cats = await DslToolkitCatalogRouter.handleCatalogStage(
        catEntry,
        stage: 'categories',
        step: const {},
        dio: dio,
      ) as List;
      expect(cats.any((c) => c['label'] == '电影' && c['value'] == 'movie'), isTrue);

      final searchList = await DslToolkitCatalogRouter.handleCatalogStage(
        catEntry,
        stage: 'search',
        step: const {'keyword': '科幻', 'page': 1},
        dio: dio,
      ) as List;
      expect(searchList.first['title'], '搜到-科幻');

      final detail = await DslToolkitCatalogRouter.handleCatalogStage(
        catEntry,
        stage: 'detail',
        step: const {'id': 'cv1'},
        dio: dio,
      ) as Map;
      final playlists = detail['playlists'] as List;
      expect((playlists.first['episodes'] as List).length, 2);

      final play = await DslToolkitCatalogRouter.handleCatalogStage(
        catEntry,
        stage: 'play',
        step: const {'flag': '主线', 'id': 'id_2'},
        dio: dio,
      ) as Map;
      expect(play['url'], 'https://cdn.example/id_2.m3u8');

      final jarCheck = await DslExtendedToolkitRouter.checkJarRuntimeSupport();
      expect(jarCheck['supported'], isFalse);
    });

    test('SeriesTrackerService 追更持久化与 CatVod 新剧集更新检测', () async {
      final dir = Directory(p.join(tempDir.path, 'cat_src'))..createSync();
      File(p.join(dir.path, 'index.js')).writeAsStringSync(_mockCatVodIndexJs);
      final realSrc = ToolkitResourceEntry(
        id: 'cat_track_src',
        kind: 'tvbox_cat',
        title: 'Cat追更源',
        baseUrl: dir.path,
      );
      await DslResourceSourceStore.upsert(realSrc);

      final added = await SeriesTrackerService.toggleTrack(
        sourceId: realSrc.id,
        itemId: 'cv1',
        title: '猫源测试片',
        episodeCount: 1,
      );
      expect(added['tracked'], isTrue);
      expect(added['label'], '已追更 · 点击取消');

      final isTracked = await DslExtendedToolkitRouter.queryExtendedToolkit(
        'tracker',
        'isTracked',
        {'sourceId': realSrc.id, 'itemId': 'cv1'},
        Dio(),
      ) as Map;
      expect(isTracked['tracked'], isTrue);

      final updatedCards = await SeriesTrackerService.checkUpdates(Dio());
      expect(updatedCards.length, 1);
      expect(updatedCards.first['episodeCount'], 2);
      expect(updatedCards.first['hasUpdate'], isTrue);

      final removed = await SeriesTrackerService.toggleTrack(
        sourceId: realSrc.id,
        itemId: 'cv1',
        title: '猫源测试片',
      );
      expect(removed['tracked'], isFalse);
    });

    test('PlayerPictureConfigService 与 pictureEq 路由持久化并注入 MPV 属性', () async {
      final fakePlayer = _FakeMpvPlayer();
      final saved = await DslExtendedToolkitRouter.queryExtendedToolkit(
        'pictureEq',
        'set',
        const {'brightness': 18, 'contrast': -12, 'saturation': 140, 'hue': 5, 'gamma': -200},
        Dio(),
      ) as Map;
      expect(saved['brightness'], 18);
      expect(saved['saturation'], 100);
      expect(saved['gamma'], -100);

      await PlayerPictureConfigService.applyStoredToPlayer(fakePlayer);
      expect(fakePlayer.properties['brightness'], '18');
      expect(fakePlayer.properties['contrast'], '-12');
      expect(fakePlayer.properties['saturation'], '100');
      expect(fakePlayer.properties['hue'], '5');
      expect(fakePlayer.properties['gamma'], '-100');

      final reset = await DslExtendedToolkitRouter.queryExtendedToolkit(
        'pictureEq',
        'reset',
        const {},
        Dio(),
      ) as Map;
      expect(reset['brightness'], 0);
      expect(reset['saturation'], 0);
    });

    test('支持从远程 index.js.md5 订阅链接下载 .gz / index.config.js、校验 MD5 并入库', () async {
      final jsBytes = utf8.encode(_mockCatVodIndexJs);
      final gzBytes = gzip.encode(jsBytes);
      final configBytes = utf8.encode('module.exports = { site: "demo" };');
      final md5Hex = md5.convert(jsBytes).toString();

      final summary = await LocalResourceImportService.importCatVodUrl(
        'https://example.com/cat/index.js.md5',
        customTitle: '远程猫源订阅',
        sandboxBaseOverride: tempDir.path,
        fetcher: (uri) async {
          switch (uri.toString()) {
            case 'https://example.com/cat/index.js.md5':
              return utf8.encode('$md5Hex\n');
            case 'https://example.com/cat/index.js.gz':
              return gzBytes;
            case 'https://example.com/cat/index.config.js':
              return configBytes;
            default:
              return null;
          }
        },
      );
      expect(summary.importedResources, 1);

      final allSources = await DslResourceSourceStore.loadAll(kindFilter: 'tvbox_cat');
      final catEntry = allSources.firstWhere((e) => e.title == '远程猫源订阅');
      expect(File(p.join(catEntry.baseUrl, 'index.js')).existsSync(), isTrue);
      expect(File(p.join(catEntry.baseUrl, 'index.config.js')).existsSync(), isTrue);
      expect(File(p.join(catEntry.baseUrl, '.subscription.json')).existsSync(), isTrue);
    });

    test('远程 index.js.md5 在 .gz 不可用时回退 index.js，且 MD5 不匹配时阻断导入', () async {
      final jsBytes = utf8.encode(_mockCatVodIndexJs);
      final md5Hex = md5.convert(jsBytes).toString();

      final okSummary = await LocalResourceImportService.importCatVodUrl(
        'https://example.com/fallback/index.js.md5',
        sandboxBaseOverride: tempDir.path,
        fetcher: (uri) async {
          if (uri.toString().endsWith('.md5')) return utf8.encode(md5Hex);
          if (uri.toString().endsWith('index.js')) return jsBytes;
          return null;
        },
      );
      expect(okSummary.importedResources, 1);

      await expectLater(
        LocalResourceImportService.importCatVodUrl(
          'https://example.com/bad/index.js.md5',
          sandboxBaseOverride: tempDir.path,
          fetcher: (uri) async {
            if (uri.toString().endsWith('.md5')) return utf8.encode('00000000000000000000000000000000');
            if (uri.toString().endsWith('index.js')) return jsBytes;
            return null;
          },
        ),
        throwsA(isA<StateError>()),
      );
    });
  });
}
