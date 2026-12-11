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
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolated_script.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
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

const String _mockCatVodMultiSiteIndexJs = r'''
exports.start = async function () {
  const srv = globalThis.catServerFactory((req, res) => {
    res.setHeader('content-type', 'application/json; charset=utf-8');
    if (req.url === '/config' && req.method === 'GET') {
      res.end(JSON.stringify({
        video: {
          sites: [
            { key: 'nodejs_douban', name: '豆瓣|首页', api: '/spider/douban/3', enable: true },
            { key: 'nodejs_wogg', name: '玩偶|哥哥', api: '/spider/wogg/3', enable: true },
            { key: 'nodejs_biliys', name: '哔哩|影视', api: '/spider/biliys/3', enable: true },
            { key: 'nodejs_baseset', name: '配置|中心', api: '/spider/baseset/3', enable: true },
          ],
        },
      }));
      return;
    }
    if (req.url === '/spider/douban/3/home') {
      res.end(JSON.stringify({
        class: [{ type_id: 'hot', type_name: '豆瓣热门' }],
        list: [{ vod_id: 'db1', vod_name: '豆瓣片单1', vod_pic: '', vod_remarks: '9.0' }],
      }));
      return;
    }
    if (req.url === '/spider/wogg/3/home') {
      res.end(JSON.stringify({
        class: [{ type_id: '4k', type_name: '4K专区' }],
        list: [{ vod_id: 'wg1', vod_name: '玩偶片单1', vod_pic: '', vod_remarks: '4K' }],
      }));
      return;
    }
    if (req.url === '/spider/biliys/3/home') {
      res.end(JSON.stringify({
        class: [{ type_id: '{"cate":"番剧","id":"1"}', type_name: '番剧' }],
        list: [],
      }));
      return;
    }
    if (req.url === '/spider/biliys/3/category') {
      res.end(JSON.stringify({
        list: [{ vod_id: 'bl1', vod_name: '哔哩番剧1', vod_pic: '', vod_remarks: '12集' }],
      }));
      return;
    }
    if (req.url === '/spider/biliys/3/detail') {
      res.end(JSON.stringify({
        list: [{
          vod_id: 'bl1',
          vod_name: '哔哩番剧1',
          vod_play_from: 'B站',
          vod_play_url: '第1话 呼吸$ep1_token#第2话 修行$ep2_token',
        }],
      }));
      return;
    }
    if (req.url === '/spider/biliys/3/play') {
      res.end(JSON.stringify({
        parse: 0,
        url: ['清晰 480P', 'https://cdn.example/480p.mpd', '流畅 360P', 'https://cdn.example/360p.mpd'],
        header: { Referer: 'https://www.bilibili.com' },
      }));
      return;
    }
    res.statusCode = 404;
    res.end(JSON.stringify({ statusCode: 404, error: 'Not Found' }));
  });
  await new Promise((resolve) => srv.listen(0, '127.0.0.1', resolve));
};
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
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
      expect(jarCheck['supported'], isA<bool>());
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

    test('toolkit-catvod-host 工具包：支持远程 .md5/.gz/.js 订阅、多源不覆盖与多站点聚合展开', () async {
      final ruleFile = File(p.join('..', 'deepcloud-rules', 'rules', 'tool', 'toolkit-catvod-host', 'rule.json'));
      if (!ruleFile.existsSync() || !DslIsolatedScript.supported) return;
      final ruleMap = jsonDecode(await ruleFile.readAsString()) as Map<String, dynamic>;
      await AppDatabase.instance.putVar('sys_deep_dsl_apps_v1', jsonEncode([ruleMap]));
      final pkg = DeepAppPackage.fromJson(ruleMap);

      final singleBytes = utf8.encode(_mockCatVodIndexJs);
      final singleGz = gzip.encode(singleBytes);
      final singleMd5 = md5.convert(singleBytes).toString();
      final multiBytes = utf8.encode(_mockCatVodMultiSiteIndexJs);
      final multiMd5 = md5.convert(multiBytes).toString();
      final cfgBytes = utf8.encode('module.exports = { site: "demo" };');

      final srv = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => srv.close(force: true));
      srv.listen((req) async {
        final path = req.uri.path;
        if (path == '/repoA/index.js.md5') {
          req.response.write('$singleMd5\n');
        } else if (path == '/repoA/index.js.gz') {
          req.response.add(singleGz);
        } else if (path == '/repoA/index.config.js') {
          req.response.add(cfgBytes);
        } else if (path == '/repoB/index.js.md5') {
          req.response.write(multiMd5);
        } else if (path == '/repoB/index.js') {
          req.response.add(multiBytes);
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      final dio = Dio();
      final exec = DslIsolateExecutor(dio: dio, appResolver: DslAppRepository.resolveAppById);
      final base = 'http://127.0.0.1:${srv.port}';

      final r1 = (await exec.execute(
        pkg,
        'importSubscription',
        {'params': {'url': '$base/repoA/index.js.md5', 'customName': '源A'}, 'state': const {}, 'route': const {}},
        bypassCache: true,
      )).data as Map;
      expect(r1['imported'], 1);

      final r2 = (await exec.execute(
        pkg,
        'importSubscription',
        {'params': {'url': '$base/repoB/index.js.md5', 'customName': '聚合源B'}, 'state': const {}, 'route': const {}},
        bypassCache: true,
      )).data as Map;
      expect(r2['imported'], 3);

      final all = await DslResourceSourceStore.loadAll(kindFilter: 'tvbox_cat');
      final single = all.firstWhere((e) => e.title == '源A');
      expect(File(p.join(single.baseUrl, 'index.config.js')).existsSync(), isTrue);

      final douban = all.firstWhere((e) => e.title == '聚合源B · 豆瓣|首页');
      final wogg = all.firstWhere((e) => e.title == '聚合源B · 玩偶|哥哥');
      final biliys = all.firstWhere((e) => e.title == '聚合源B · 哔哩|影视');
      expect(douban.ext, '/spider/douban/3');
      expect(wogg.ext, '/spider/wogg/3');
      expect(all.any((e) => e.ext.contains('baseset')), isFalse);

      final doubanHome = await DslToolkitCatalogRouter.handleCatalogStage(
        douban,
        stage: 'home',
        step: const {},
        dio: dio,
      ) as List;
      expect(doubanHome.first['title'], '豆瓣片单1');

      final woggHome = await DslToolkitCatalogRouter.handleCatalogStage(
        wogg,
        stage: 'home',
        step: const {},
        dio: dio,
      ) as List;
      expect(woggHome.first['title'], '玩偶片单1');

      final biliHome = await DslToolkitCatalogRouter.handleCatalogStage(
        biliys,
        stage: 'home',
        step: const {},
        dio: dio,
      ) as List;
      expect(biliHome.first['title'], '哔哩番剧1');
      expect(biliHome.first['sourceId'], biliys.id);

      final biliDet = await DslToolkitCatalogRouter.handleCatalogStage(
        biliys,
        stage: 'detail',
        step: const {'id': 'bl1'},
        dio: dio,
      ) as Map;
      final pls = biliDet['playlists'] as List;
      expect(pls.first['sourceName'], 'B站');
      expect((pls.first['episodes'] as List).first['name'], '第1话 呼吸');

      final biliPlay = await DslToolkitCatalogRouter.handleCatalogStage(
        biliys,
        stage: 'play',
        step: const {'flag': 'B站', 'url': 'ep1_token'},
        dio: dio,
      ) as Map;
      expect(biliPlay['url'], startsWith('https://cdn.example/480p.mpd;'));
      expect((biliPlay['urls'] as List).length, 2);
    });
  });
}
