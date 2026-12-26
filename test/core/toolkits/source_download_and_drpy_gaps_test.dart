import 'dart:io';
import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/engine/drpy/drpy_local_runner.dart';
import 'package:deepcloud_mobile/core/engine/drpy/drpy_storage_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/local_resource_import_service.dart';
import 'package:deepcloud_mobile/core/toolkits/neutral_drpy_local_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/subscription_url_classifier.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/tvbox_py_cms_catalog_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/unified_source_ingestor.dart';

void main() {
  late Database db;
  late Directory tempRoot;
  late HttpServer server;
  late String baseUrl;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    await DatabaseSchemaMigrator.ensureTableColumns(db);
    AppDatabase.instance.setDatabaseForTesting(db);
    tempRoot = await Directory.systemTemp.createTemp('dl_gaps_');

    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    baseUrl = 'http://127.0.0.1:${server.port}';
    server.listen((req) async {
      switch (req.uri.path) {
        case '/404.json':
          req.response.statusCode = 404;
          req.response.write('<!DOCTYPE html><html><title>404 Not Found</title></html>');
        case '/html.py':
          req.response.statusCode = 200;
          req.response.write('<!DOCTYPE html><html><body>blocked</body></html>');
        case '/ok.py':
          req.response.statusCode = 200;
          req.response.write('class Spider:\n    pass\n');
        case '/html.js':
          req.response.statusCode = 200;
          req.response.write('<!doctype html><html><body>cf</body></html>');
        case '/ok.js':
          req.response.statusCode = 200;
          req.response.write('export default { home() { return { class: [], list: [] }; }, category() { return { list: [] }; } };');
        case '/huge.json':
          req.response.statusCode = 200;
          req.response.bufferOutput = false;
          final mbChunk = List<int>.filled(1024 * 1024, 0x61);
          try {
            for (var i = 0; i < 12; i++) {
              req.response.add(mbChunk);
              await req.response.flush();
            }
          } catch (_) {}
        case '/index.js.md5':
          req.response.statusCode = 404;
          req.response.write('not found');
        default:
          req.response.statusCode = 404;
      }
      await req.response.close();
    });
  });

  tearDown(() async {
    DrpyStorageHelper.onPersist = null;
    DrpyStorageHelper.clearAll();
    DrpyLocalRunner.instance.debugLoadCount = 0;
    await DrpyLocalRunner.instance.dispose();
    await server.close(force: true);
    if (tempRoot.existsSync()) tempRoot.deleteSync(recursive: true);
    await db.close();
  });

  test('SubscriptionUrlClassifier 拦截 404、HTML 错误页、超 10MB 载荷与死链校验文件', () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));

    final r404 = await SubscriptionUrlClassifier.fetchAndClassify('$baseUrl/404.json', dio);
    expect(r404.mode, 'unsupported');
    expect(r404.summary, contains('404'));

    final rHuge = await SubscriptionUrlClassifier.fetchAndClassify('$baseUrl/huge.json', dio);
    expect(rHuge.mode, 'unsupported');
    expect(rHuge.summary, contains('10MB'));

    final rHtmlJs = await SubscriptionUrlClassifier.fetchAndClassify('$baseUrl/html.js', dio);
    expect(rHtmlJs.mode, 'unsupported');
    expect(rHtmlJs.summary, contains('HTML'));

    final rDeadMd5 = await SubscriptionUrlClassifier.fetchAndClassify('$baseUrl/index.js.md5', dio);
    expect(rDeadMd5.mode, 'unsupported');
    expect(rDeadMd5.summary, contains('404'));
  });

  test('远程 .py 与 .js 原子缓存：拒存 HTML 错误页并支持合法脚本落盘', () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));

    final badPy = await TvboxPyCmsCatalogHelper.resolveExecutablePyPath(
      ToolkitResourceEntry(id: 'p1', kind: 'tvbox_py', title: 'bad', baseUrl: '$baseUrl/html.py'),
      dio,
      sandboxRootOverride: tempRoot.path,
    );
    expect(badPy.pyPath, isNull);
    expect(badPy.error, contains('HTML'));

    final okPy = await TvboxPyCmsCatalogHelper.resolveExecutablePyPath(
      ToolkitResourceEntry(id: 'p2', kind: 'tvbox_py', title: 'ok', baseUrl: '$baseUrl/ok.py'),
      dio,
      sandboxRootOverride: tempRoot.path,
    );
    expect(okPy.pyPath, isNotNull);
    expect(File(okPy.pyPath!).existsSync(), isTrue);
    expect(File('${okPy.pyPath!}.tmp').existsSync(), isFalse);

    final badJs = await NeutralDrpyLocalHelper.fetchAndCacheRemoteJs(
      '$baseUrl/html.js',
      dio: dio,
      sandboxRootOverride: tempRoot.path,
    );
    expect(badJs.code, isNull);
    expect(badJs.error, contains('HTML'));

    final okJs = await NeutralDrpyLocalHelper.fetchAndCacheRemoteJs(
      '$baseUrl/ok.js',
      dio: dio,
      sandboxRootOverride: tempRoot.path,
    );
    expect(okJs.code, contains('export default'));
    expect(File('${okJs.filePath!}.tmp').existsSync(), isFalse);
  });

  test('ZIP 导入补解 .js 视频源并正确累加 importedResources；persist:false 不双写', () async {
    final archive = Archive();
    final jsBytes = 'export default { home() {}, category() {}, play() {} };'.codeUnits;
    archive.addFile(ArchiveFile('demo_vod.js', jsBytes.length, jsBytes));
    final zipPath = p.join(tempRoot.path, 'js_bundle.zip');
    File(zipPath).writeAsBytesSync(ZipEncoder().encode(archive)!);

    final summary = await LocalResourceImportService.importPaths(
      [zipPath],
      sandboxPyDirOverride: p.join(tempRoot.path, 'py'),
    );
    expect(summary.importedResources, 1);

    final unpersisted = await UnifiedSourceIngestor.tryImportVideoJsSource(
      '/tmp/test_no_dup.js',
      'export default { home() {}, category() {} };',
      persist: false,
    );
    expect(unpersisted, isNotNull);
    final found = await DslResourceSourceStore.findById(unpersisted!.id);
    expect(found, isNull);
  });

  test('DrpyLocalRunner 会话复用、DrpyStorageHelper 持久化钩子与 var rule 明确诊断', () async {
    final persisted = <String, String?>{};
    DrpyStorageHelper.onPersist = (k, v) => persisted[k] = v;
    DrpyStorageHelper.hydrate({'s1::r1::k0': 'PRELOADED'});
    expect(DrpyStorageHelper.get('s1', 'r1', 'k0'), 'PRELOADED');
    DrpyStorageHelper.set('s1', 'r1', 'k1', 'V1');
    expect(persisted['s1::r1::k1'], 'V1');

    const code = 'export default { home() { return { class: [], list: [] }; }, category() { return { list: [] }; } };';
    DrpyLocalRunner.instance.debugLoadCount = 0;
    final l1 = await DrpyLocalRunner.instance.loadSource(sourceId: 'reuse_1', sourceCodeOverride: code);
    expect(l1['ok'], isTrue);
    final l2 = await DrpyLocalRunner.instance.loadSource(sourceId: 'reuse_1', sourceCodeOverride: code);
    expect(l2['ok'], isTrue);
    expect(l2['reused'], isTrue);
    expect(DrpyLocalRunner.instance.debugLoadCount, 1);

    final ruleOnly = await DrpyLocalRunner.instance.loadSource(
      sourceId: 'rule_only',
      sourceCodeOverride: "var rule = { title: '测试', host: 'https://demo.invalid', 一级: '.item' };",
    );
    expect(ruleOnly['ok'], isFalse);
    expect('${ruleOnly['error']}', contains('drpy2 运行库'));
  });
}
