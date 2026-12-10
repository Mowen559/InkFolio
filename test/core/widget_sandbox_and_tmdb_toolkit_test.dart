import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_host_bridge.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_media_catalog_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_widget_tmdb_router.dart';
import 'package:deepcloud_mobile/core/toolkits/tmdb_toolkit_service.dart';
import 'package:deepcloud_mobile/core/toolkits/widget_models.dart';
import 'package:deepcloud_mobile/core/toolkits/widget_repository_store.dart';
import 'package:deepcloud_mobile/core/toolkits/widget_sandbox_runner.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('组件仓库 QuickJS 沙箱、自定义页面与 TMDB 工具包内核回归测试', () {
    late Directory tempDir;
    late Database testDb;
    late HttpServer server;
    late String serverOrigin;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('widget_tmdb_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'widget_tmdb.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
      TmdbToolkitService.clearCacheForTest();

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      serverOrigin = 'http://127.0.0.1:${server.port}';
      server.listen((req) async {
        final path = req.uri.path;
        if (path == '/manifest.json') {
          req.response.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
          req.response.write(jsonEncode({
            'widgets': [
              {'url': '$serverOrigin/demo_widget.js'},
            ],
          }));
        } else if (path == '/demo_widget.js') {
          req.response.headers.contentType = ContentType('application', 'javascript', charset: 'utf-8');
          req.response.write('''
export var WidgetMetadata = {
  id: "community.demo.board",
  title: "社区测试榜单",
  author: "Tester",
  version: "1.0.2",
  modules: [
    {
      title: "热门混合榜单",
      functionName: "loadBoard",
      params: [{ name: "limit", title: "条数", type: "input", value: "2" }]
    }
  ]
};

async function loadBoard(params) {
  Widget.storage.set("lastLimit", String(params.limit || "2"));
  const htmlResp = await Widget.http.get("$serverOrigin/page.html");
  const \$ = Widget.html.load(htmlResp.data);
  const items = [];
  \$("ul.board > li.item").each(function(idx, el) {
    items.push({
      id: "html_" + idx,
      title: \$(el).find("a.title").text().trim(),
      posterPath: \$(el).find("img").attr("data-src"),
      subtitle: Widget.storage.get("lastLimit"),
      url: \$(el).find("a.title").attr("href")
    });
  });
  const tmdbRes = await Widget.tmdb.get("/trending/movie/day");
  if (tmdbRes && Array.isArray(tmdbRes.results) && tmdbRes.results.length > 0) {
    const t = tmdbRes.results[0];
    items.push({
      id: String(t.id),
      type: "tmdb",
      mediaType: "movie",
      title: t.title,
      posterPath: t.poster_path,
      voteAverage: t.vote_average
    });
  }
  return items;
}
''');
        } else if (path == '/page.html') {
          req.response.headers.contentType = ContentType('text', 'html', charset: 'utf-8');
          req.response.write('''
<html><body>
  <ul class="board">
    <li class="item"><a class="title" href="https://example.invalid/1">第一部HTML片单</a><img data-src="https://img.example.invalid/a.jpg" /></li>
    <li class="item"><a class="title" href="https://example.invalid/2">第二部HTML片单</a><img data-src="https://img.example.invalid/b.jpg" /></li>
  </ul>
</body></html>
''');
        } else if (path == '/3/trending/movie/day') {
          req.response.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
          req.response.write(jsonEncode({
            'results': [
              {
                'id': 27205,
                'title': '盗梦空间',
                'poster_path': '/inception.jpg',
                'backdrop_path': '/inception_bg.jpg',
                'vote_average': 8.4,
                'release_date': '2010-07-16',
                'overview': '梦境劫案',
              },
            ],
          }));
        } else if (path == '/3/search/tv') {
          req.response.headers.contentType = ContentType('application', 'json', charset: 'utf-8');
          req.response.write(jsonEncode({
            'results': [
              {
                'id': 95396,
                'name': '人生切割术',
                'poster_path': '/severance.jpg',
                'vote_average': 8.7,
                'first_air_date': '2022-02-18',
                'overview': '记忆分离手术',
              },
            ],
          }));
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      await server.close(force: true);
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('TmdbToolkitService 清洗剧集/电影文件名并支持自定义代理刮削', () async {
      final epParsed = TmdbToolkitService.parseMediaFilename('Severance.S02E03.1080p.WEB-DL.x265.mkv');
      expect(epParsed.type, 'episode');
      expect(epParsed.series, 'Severance');
      expect(epParsed.season, 2);
      expect(epParsed.episode, 3);

      final mvParsed = TmdbToolkitService.parseMediaFilename('Inception (2010) 4K.BluRay.mkv');
      expect(mvParsed.type, 'movie');
      expect(mvParsed.title, 'Inception');
      expect(mvParsed.year, 2010);

      // 未配置 Key 时优雅提示未配置而非伪造或内置 Key
      final unconf = await TmdbToolkitService.scrapeFilename(Dio(), 'Severance.S02E03.mkv');
      expect(unconf['configured'], false);

      // 配置个人 Key 与本地代理后正常刮削与图片地址重写
      await TmdbToolkitService.saveConfig(TmdbConfig(
        apiKey: 'user_demo_v3_key',
        apiProxy: serverOrigin,
        imageProxy: '$serverOrigin/img',
      ));
      final scraped = await TmdbToolkitService.scrapeFilename(Dio(), 'Severance.S02E03.1080p.mkv');
      expect(scraped['configured'], true);
      final matched = scraped['matched'] as Map<String, dynamic>;
      expect(matched['tmdbId'], 95396);
      expect(matched['title'], '人生切割术');
      expect(matched['cover'], '$serverOrigin/img/t/p/w500/severance.jpg');

      final tkOut = await DslWidgetTmdbRouter.queryTmdbToolkit('getConfig', const {}, Dio());
      expect(tkOut['configured'], true);
    });

    test('WidgetSandboxRunner 跨端导入清单并在 QuickJS 内运行 Widget.http / Widget.html / Widget.tmdb / Widget.storage', () async {
      await TmdbToolkitService.saveConfig(TmdbConfig(
        apiKey: 'user_demo_v3_key',
        apiProxy: serverOrigin,
        imageProxy: '$serverOrigin/img',
      ));

      final dio = Dio();
      final imported = await WidgetSandboxRunner.importFromUrl(dio, '$serverOrigin/manifest.json');
      expect(imported.length, 1);
      final w = imported.first;
      expect(w.id, 'community.demo.board');
      expect(w.modules.first.functionName, 'loadBoard');

      final items = await WidgetSandboxRunner.runModule(w, 'loadBoard', dio: dio);
      expect(items.length, 3);
      expect(items[0]['title'], '第一部HTML片单');
      expect(items[0]['subtitle'], '2');
      expect(items[1]['cover'], 'https://img.example.invalid/b.jpg');
      expect(items[2]['title'], '盗梦空间');
      expect(items[2]['cover'], '$serverOrigin/img/t/p/w500/inception.jpg');
      expect(items[2]['sourceType'], 'tmdb');
    });

    test('CustomPageDef 在 DslHostBridge 归入「自定义组件」分组并在换源后通过 DslMediaCatalogBridge 渲染区块', () async {
      final dio = Dio();
      await TmdbToolkitService.saveConfig(TmdbConfig(apiKey: 'user_demo_v3_key', apiProxy: serverOrigin));
      await WidgetSandboxRunner.importFromUrl(dio, '$serverOrigin/demo_widget.js');

      const page = CustomPageDef(
        id: 'custom_home_1',
        title: '周末轮播首页',
        sections: [
          CustomPageSection(
            id: 'sec_hero',
            title: '焦点轮播',
            style: CustomSectionStyles.carousel,
            sourceKind: 'widget',
            widgetId: 'community.demo.board',
            moduleFunction: 'loadBoard',
            maxItems: 5,
          ),
        ],
      );
      expect(page.summaryText, '1 个组件 · 轮播图');
      await WidgetRepositoryStore.upsertCustomPage(page);

      final sources = await DslCapabilityPolicy(prompt: (_, __, ___) async => true).run(
        'biecuile-shell-template',
        () => DslHostBridge.executeHostQuery(
          const {'target': 'installedRules'},
          const {},
          appId: 'biecuile-shell-template',
          dio: dio,
        ),
      ) as List;

      final customEntry = sources.whereType<Map>().firstWhere(
            (m) => m['id'] == 'custom_page:custom_home_1',
            orElse: () => const {},
          );
      expect(customEntry['group'], '自定义组件');
      expect(customEntry['title'], '周末轮播首页');

      final cats = await DslMediaCatalogBridge.queryCatalog(
        const {'stage': 'categories', 'sourceId': 'custom_page:custom_home_1'},
        hostAppId: 'biecuile-shell-template',
        dio: dio,
      ) as List;
      expect(cats.any((c) => '${(c as Map)['label']}'.contains('轮播图')), true);

      final list = await DslMediaCatalogBridge.queryCatalog(
        const {'stage': 'list', 'sourceId': 'custom_page:custom_home_1'},
        hostAppId: 'biecuile-shell-template',
        dio: dio,
      ) as List;
      expect(list.length, 3);
      expect((list.last as Map)['title'], '盗梦空间');
    });
  });
}
