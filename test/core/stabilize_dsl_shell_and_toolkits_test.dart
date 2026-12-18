import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/database/rule_dao.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_media_catalog_bridge.dart';
import 'package:deepcloud_mobile/core/engine/python/pyspider_daemon_source.dart';
import 'package:deepcloud_mobile/core/engine/python/python_daemon_client.dart';
import 'package:deepcloud_mobile/core/engine/python/python_runtime_loader.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/emby_jellyfin_client.dart';
import 'package:deepcloud_mobile/core/toolkits/local_resource_import_service.dart';
import 'package:deepcloud_mobile/core/toolkits/netdisk_toolkit_service.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_live_parser.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

class _MockDioAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(RequestOptions options) handler;
  _MockDioAdapter(this.handler);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('DslMediaCatalogBridge HikerRule fyAll 默认分类兜底与条目规范化', () {
    test('提取首个默认分类并清理 @Referer= 封面后缀且保留合法无图可点击条目', () {
      final rule = HikerRule(
        id: 'rule_kuwo_test',
        title: '酷我MV测试',
        url: 'https://m.kuwo.cn/newh5/bang/content?bid=fyAll&pic=',
        className: '热歌榜&飙升榜&',
        classUrl: '16&93&',
      );
      expect(DslMediaCatalogBridge.debugExtractDefaultCategory(rule), '16');

      final items = DslMediaCatalogBridge.debugNormalizeHikerItems([
        RuleItem(
          title: '稻香 - 周杰伦',
          desc: 'MV',
          img: 'https://img.example/mv.jpg@Referer=',
          url: 'https://m.kuwo.cn/mv/123',
          colType: ArticleColType.icon2,
        ),
        RuleItem(
          title: '分界线',
          url: '',
          colType: ArticleColType.lineBlank,
        ),
      ], rule.id);
      expect(items.length, 1);
      expect(items.first['title'], '稻香 - 周杰伦');
      expect(items.first['cover'], 'https://img.example/mv.jpg');
    });
  });

  group('模块化能力工具包内核（TVBox / Live / Emby / WebDAV / ZIP 导入与常驻 Python）', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('tk_unit_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'unit_test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
      EmbyJellyfinClient.resetSessionCacheForTest();
    });

    tearDown(() async {
      RuleDao.testQueryAllRules = null;
      RuleDao.testReadWholeRowById = null;
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('TvBoxLiveParser 支持带注释 TVBox JSON（CMS/Py/Jar/Lives）及 M3U/TXT 解析', () {
      const tvboxRaw = '''
      // 社区配置文件
      {
        "sites": [
          {"key": "cms_1", "name": "示例CMS站", "type": 1, "api": "https://cms.example/api.php/provide/vod/"},
          {"key": "py_1", "name": "示例Python站", "type": 3, "api": "./spider_demo.py", "ext": "abc"},
          {"key": "jar_1", "name": "示例Jar站", "type": 3, "api": "csp_DemoJar"}
        ],
        "lives": [
          {"name": "默认直播", "url": "https://live.example/channels.m3u"}
        ]
      }
      ''';
      final entries = TvBoxLiveParser.parseTvBoxConfigText(
        tvboxRaw,
        sourceLabel: '测试仓',
        localPyFilesByName: {'spider_demo.py': '/sandbox/spider_demo.py'},
      );
      expect(entries.length, 4);
      expect(entries.firstWhere((e) => e.title == '示例Python站').baseUrl,
          '/sandbox/spider_demo.py');
      expect(
          entries
              .firstWhere((e) => e.title == '示例Jar站')
              .isDesktopUnsupportedJar,
          isTrue);

      const m3u =
          '#EXTM3U\n#EXTINF:-1 tvg-logo="https://img.example/c1.png" group-title="央视",CCTV-1\nhttp://stream.example/cctv1.m3u8\n';
      final m3uList = TvBoxLiveParser.parseLivePlaylistText(m3u);
      expect(m3uList.length, 1);
      expect(m3uList.first['group'], '央视');
      expect(m3uList.first['title'], 'CCTV-1');

      const txt =
          '卫视,#genre#\n湖南卫视,http://live.example/hunantv.m3u8#http://bak.example/hunan.m3u8\n';
      final txtList = TvBoxLiveParser.parseLivePlaylistText(txt);
      expect(txtList.length, 1);
      expect(txtList.first['group'], '卫视');
      expect(txtList.first['url'], 'http://live.example/hunantv.m3u8');
    });

    test('明确 sourceId 只读取选中规则并复用目录上下文', () async {
      final body = 'js:setResult([]);${'x' * (24 * 1024)}';
      final rules = [
        ...List.generate(
          60,
          (index) => HikerRule(
            id: 'unused-$index',
            title: '未选规则 $index',
            url: 'https://unused.example/$index',
            findRule: body,
            detailFindRule: body,
            pages: body,
            sourceJson: jsonEncode({'script': body}),
          ),
        ),
        HikerRule(
          id: 'selected-catalog',
          title: '选中目录',
          url: 'https://selected.example/list',
          className: '电影&剧集',
          classUrl: 'movie&series',
        ),
      ];
      await AppDatabase.instance.insertOrUpdateRulesBatch(rules);

      var selectedReads = 0;
      RuleDao.testQueryAllRules = (_) async => throw StateError('不应加载完整规则表');
      RuleDao.testReadWholeRowById = (db, id) async {
        if (id == 'selected-catalog') selectedReads++;
        final rows = await db.query(
          'hk_rules',
          where: 'id = ?',
          whereArgs: [id],
          limit: 1,
        );
        return rows.isEmpty ? null : HikerRule.fromMap(rows.single);
      };

      for (var call = 0; call < 2; call++) {
        final categories = await DslMediaCatalogBridge.queryCatalog(
          const {'stage': 'categories', 'sourceId': 'selected-catalog'},
          hostAppId: 'test-shell',
          dio: Dio(),
        ) as List<Map<String, dynamic>>;
        expect(categories.map((category) => category['label']), ['电影', '剧集']);
      }
      expect(selectedReads, 1);
    });

    test('LocalResourceImportService 支持 ZIP 本地包解包绑定 py 源并入库驱动四段式查询', () async {
      final pySandboxDir = Directory(p.join(tempDir.path, 'py_sandbox'));
      final zipFile = File(p.join(tempDir.path, 'bundle.zip'));
      final archive = Archive()
        ..addFile(
            ArchiveFile.string('sub/demo_tv.py', 'class Spider:\n  pass\n'))
        ..addFile(ArchiveFile.string('sub/live.txt',
            '央视频道,#genre#\nCCTV1,https://live.example/1.m3u8\n'))
        ..addFile(ArchiveFile.string('config.json',
            '{"sites":[{"key":"py","name":"本地ZIP_PY","type":3,"api":"./demo_tv.py"}]}'));
      await zipFile.writeAsBytes(ZipEncoder().encode(archive)!);

      final summary = await LocalResourceImportService.importZipFile(
        zipFile.path,
        sandboxPyDirOverride: pySandboxDir.path,
      );
      expect(summary.importedResources, greaterThanOrEqualTo(2));

      final stored = await DslResourceSourceStore.loadAll();
      final pyEntry = stored.firstWhere((e) => e.title == '本地ZIP_PY');
      expect(File(pyEntry.baseUrl).existsSync(), isTrue);

      final liveEntry = stored.firstWhere((e) => e.kind == 'live_playlist');
      final cats = await DslMediaCatalogBridge.queryCatalog(
        {'stage': 'categories', 'sourceId': liveEntry.id},
        hostAppId: 'biecuile-shell-template',
        dio: Dio(),
      ) as List;
      expect(cats.any((c) => c['value'] == '央视频道'), isTrue);
      final items = await DslMediaCatalogBridge.queryCatalog(
        {'stage': 'list', 'sourceId': liveEntry.id, 'category': '央视频道'},
        hostAppId: 'biecuile-shell-template',
        dio: Dio(),
      ) as List;
      expect(items.first['title'], 'CCTV1');
    });

    test('EmbyJellyfinClient & NetdiskToolkitService 与 toolkit hostQuery 打通',
        () async {
      const embyEntry = ToolkitResourceEntry(
        id: 'emby_demo',
        kind: 'emby',
        title: '家庭Emby',
        baseUrl: 'https://emby.example:8096',
        username: 'alice',
        secret: 'pw',
      );
      await DslResourceSourceStore.upsert(embyEntry);

      final dio = Dio()
        ..httpClientAdapter = _MockDioAdapter((opts) async {
          if (opts.path.endsWith('/Users/AuthenticateByName')) {
            return ResponseBody.fromString(
              jsonEncode({
                'AccessToken': 'tok_123',
                'User': {'Id': 'u_1'}
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json']
              },
            );
          }
          if (opts.path.endsWith('/Users/u_1/Views')) {
            return ResponseBody.fromString(
              jsonEncode({
                'Items': [
                  {'Id': 'v_movie', 'Name': '电影库'}
                ]
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json']
              },
            );
          }
          if (opts.path.endsWith('/Users/u_1/Items')) {
            return ResponseBody.fromString(
              jsonEncode({
                'Items': [
                  {
                    'Id': 'm_9',
                    'Name': '流浪地球',
                    'ProductionYear': 2023,
                    'ImageTags': {'Primary': 't1'}
                  }
                ]
              }),
              200,
              headers: {
                Headers.contentTypeHeader: ['application/json']
              },
            );
          }
          return ResponseBody.fromString('{}', 404);
        });

      final exec = DslIsolateExecutor(
        dio: dio,
        capabilityPolicy:
            DslCapabilityPolicy(prompt: (_, __, ___) async => true),
      );
      final pkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {
          'id': 'toolkit-media-server',
          'name': 'MS',
          'version': 1,
          'entryPage': 'home'
        },
        'pipelines': {
          'cats': {
            'steps': [
              {
                'op': 'hostQuery',
                'target': 'toolkit',
                'toolkit': 'mediaServer',
                'action': 'categories',
                'sourceId': 'emby_demo'
              }
            ]
          },
          'items': {
            'steps': [
              {
                'op': 'hostQuery',
                'target': 'toolkit',
                'toolkit': 'mediaServer',
                'action': 'list',
                'sourceId': 'emby_demo'
              }
            ]
          },
        },
        'pages': {
          'home': {
            'title': 'H',
            'targets': ['desktop', 'mobile'],
            'root': {'id': 'p', 'type': 'Page'}
          }
        },
      });
      final catsOut = await exec.execute(pkg, 'cats', {});
      expect((catsOut.data as List).any((e) => e['label'] == '电影库'), isTrue);
      final itemsOut = await exec.execute(pkg, 'items', {});
      expect((itemsOut.data as List).first['title'], '流浪地球');
      expect(
          EmbyJellyfinClient.buildDirectPlayUrl(
              'https://emby.example:8096', 'm_9', 'tok_123'),
          'https://emby.example:8096/Videos/m_9/stream?static=true&api_key=tok_123');

      const webdavXml = '''<?xml version="1.0" encoding="utf-8"?>
      <D:multistatus xmlns:D="DAV:">
        <D:response><D:href>/dav/</D:href><D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat></D:response>
        <D:response><D:href>/dav/movie.mkv</D:href><D:propstat><D:prop><D:displayname>movie.mkv</D:displayname></D:prop></D:propstat></D:response>
      </D:multistatus>''';
      final davList = NetdiskToolkitService.parseWebdavMultistatusXml(
        const ToolkitResourceEntry(
            id: 'dav_1',
            kind: 'webdav',
            title: 'DAV',
            baseUrl: 'https://nas.example/dav'),
        webdavXml,
      );
      expect(davList.length, 1);
      expect(davList.first['title'], 'movie.mkv');
    });

    test('PythonDaemonClient 常驻守护进程复用 _spiders 与 localProxy 转发（桌面 Python 可用时）',
        () async {
      final hasPy = await Process.run('python', ['--version'])
          .then((r) => r.exitCode == 0)
          .catchError((_) => false);
      if (!hasPy) return;

      final rtDir = PythonRuntimeLoader.getOrInitRuntimeDirectorySync(
          baseFilesDir: tempDir.path)!;
      File(p.join(rtDir.path, 'pyspider_daemon.py'))
          .writeAsStringSync(PySpiderDaemonSource.source);

      final pySpider = File(p.join(tempDir.path, 'stateful_demo.py'));
      pySpider.writeAsStringSync('''
from base.spider import Spider
class DemoSpider(Spider):
    def init(self, extend=""):
        self.count = 0
    def homeContent(self, filter):
        self.count += 1
        return {"class": [{"type_id": "1", "type_name": "测试"}], "list": [{"vod_id": str(self.count), "vod_name": f"hit-{self.count}"}]}
    def localProxy(self, param):
        return [200, "text/plain", b"proxy-ok-" + str(param.get("k", "")).encode(), {"X-Test": "1"}]
''');

      final r1 = await PythonDaemonClient.instance.tryInvoke({
        'key': 'stateful_key',
        'pyPath': pySpider.path,
        'method': 'homeContent',
        'args': [true],
      }, ruleFilesDirectory: tempDir.path);
      expect(r1.handled, isTrue);
      final m1 =
          (r1.data is String ? jsonDecode(r1.data as String) : r1.data) as Map;
      expect(m1['list'][0]['vod_id'], '1');

      final r2 = await PythonDaemonClient.instance.tryInvoke({
        'key': 'stateful_key',
        'pyPath': pySpider.path,
        'method': 'homeContent',
        'args': [true],
      }, ruleFilesDirectory: tempDir.path);
      final m2 =
          (r2.data is String ? jsonDecode(r2.data as String) : r2.data) as Map;
      expect(m2['list'][0]['vod_id'], '2', reason: '常驻守护进程应命中同一 _spiders 缓存实例');

      final px = await PythonDaemonClient.instance
          .proxy({'siteKey': 'stateful_key', 'k': 'ok'});
      expect(px, isNotNull);
      expect(px!['status'], 200);
      expect(utf8.decode(base64Decode(px['body'] as String)), 'proxy-ok-ok');

      await PythonDaemonClient.instance.dispose();
    });
  });
}
