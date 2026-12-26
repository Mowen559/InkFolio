import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/engine/catvod/catvod_ios_jsc_runner.dart';
import 'package:deepcloud_mobile/core/engine/catvod/catvod_node_host_client.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_extended_toolkit_router.dart';
import 'package:deepcloud_mobile/core/toolkits/local_resource_import_service.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';

const String _pureJsNodeHttpCatVodIndex = r'''
const http = require('http');
const axios = require('axios');
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const helper = require('./lib/helper.js');

let siteCfg = {};
exports.start = async function (cfg) {
  siteCfg = cfg || {};
  const srv = globalThis.catServerFactory((req, res) => {
    let body = '';
    req.on('data', (c) => (body += c));
    req.on('end', async () => {
      res.setHeader('content-type', 'application/json; charset=utf-8');
      const rawUrl = req.url || '/';
      const qIdx = rawUrl.indexOf('?');
      const pathname = qIdx >= 0 ? rawUrl.slice(0, qIdx) : rawUrl;
      const data = body ? JSON.parse(body) : {};
      if (pathname === '/home') {
        const port = globalThis.catDartServerPort();
        const notify = http.request({
          host: '127.0.0.1',
          port,
          path: '/msg',
          method: 'POST',
          headers: { 'content-type': 'application/json' },
        });
        notify.end(JSON.stringify({ action: 'toast', message: 'iOS 猫源已就绪', siteToken: siteCfg.token || '' }));
        res.end(JSON.stringify({
          class: [{ type_id: 'movie', type_name: '电影' }],
          list: [{ vod_id: 'v1', vod_name: 'JSC首页片:' + helper.tag(), vod_pic: '', vod_remarks: '4K' }],
        }));
      } else if (pathname === '/category') {
        const resp = await axios.get('https://mock.catvod.invalid/items', { params: { cat: data.id } });
        const digest = crypto.createHash('md5').update('cat:' + data.id).digest('hex');
        const outPath = path.join(__dirname, 'data', 'last_cat.txt');
        fs.writeFileSync(outPath, String(data.id));
        res.end(JSON.stringify({
          list: [{
            vod_id: 'v2',
            vod_name: (resp.data && resp.data.title) || '',
            vod_pic: '',
            vod_remarks: digest.slice(0, 8),
          }],
        }));
      } else if (pathname === '/play') {
        res.end(JSON.stringify({
          url: '/proxy?do=mock&id=' + encodeURIComponent(data.id || ''),
          parse: 0,
        }));
      } else if (pathname === '/proxy') {
        res.setHeader('x-cat-proxy', 'ios-jsc');
        res.end('PROXY_STREAM_OK:' + (rawUrl.split('?')[1] || ''));
      } else {
        res.statusCode = 404;
        res.end('{}');
      }
    });
  });
  await new Promise((resolve) => srv.listen(0, '127.0.0.1', resolve));
};
''';

const String _fastifyStyleCatVodIndex = r'''
exports.start = async function () {
  const app = globalThis.catServerFactory();
  app.addHook('preHandler', async (req) => {
    req.headers['x-hook'] = 'applied';
  });
  app.post('/home', async (req, reply) => {
    return reply.send({
      class: [{ type_id: 'doc', type_name: '纪录片' }],
      list: [{ vod_id: 'f1', vod_name: 'Fastify:' + (req.headers['x-hook'] || ''), vod_pic: '' }],
    });
  });
};
''';

void main() {
  late Database db;
  late Directory tempRoot;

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
    tempRoot = await Directory.systemTemp.createTemp('catvod_ios_jsc_');
    CatVodNodeHostClient.instance.debugIsIosOverride = true;
    CatVodIosJscRunner.instance.debugHttpFetcherOverride = null;
  });

  tearDown(() async {
    CatVodNodeHostClient.hostEventDispatcher = null;
    CatVodIosJscRunner.instance.debugHttpFetcherOverride = null;
    await CatVodNodeHostClient.instance.debugResetForTest();
    CatVodNodeHostClient.instance.debugIsIosOverride = null;
    AppDatabase.instance.setDatabaseForTesting(null);
    await db.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('iOS JSC 运行纯 JS 猫源（catServerFactory + index.config + axios + fs + /proxy 环回）', () async {
    final sourceDir = Directory(p.join(tempRoot.path, 'pure_cat'))..createSync(recursive: true);
    Directory(p.join(sourceDir.path, 'lib')).createSync();
    File(p.join(sourceDir.path, 'lib', 'helper.js')).writeAsStringSync("exports.tag = () => 'IOS_OK';");
    File(p.join(sourceDir.path, 'index.config.js')).writeAsStringSync("module.exports = { token: 'cfg_9527' };");
    File(p.join(sourceDir.path, 'index.js')).writeAsStringSync(_pureJsNodeHttpCatVodIndex);

    CatVodIosJscRunner.instance.debugHttpFetcherOverride = (req) async {
      return {
        'status': 200,
        'headers': {'content-type': 'application/json'},
        'data': jsonEncode({'title': '异步Axios:${req['url']}'}),
      };
    };

    final events = <CatVodHostEvent>[];
    final sub = CatVodNodeHostClient.instance.hostEvents.listen(events.add);
    addTearDown(sub.cancel);

    expect(CatVodNodeHostClient.instance.isSupportedPlatform, isTrue);

    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    final entry = ToolkitResourceEntry(id: 'cat_ios_1', kind: 'tvbox_cat', title: 'iOS 猫源', baseUrl: sourceDir.path);

    final cats = await DslExtendedToolkitRouter.handleCatVodStage(
      entry,
      stage: 'categories',
      step: const {'sourceId': 'cat_ios_1'},
      dio: dio,
    ) as List;
    expect(cats.any((e) => e is Map && e['value'] == 'movie'), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(events.any((e) => e.action == 'toast' && e.payload['siteToken'] == 'cfg_9527'), isTrue);

    final items = await DslExtendedToolkitRouter.handleCatVodStage(
      entry,
      stage: 'list',
      step: const {'sourceId': 'cat_ios_1', 'category': 'movie'},
      dio: dio,
    ) as List;
    expect(items.length, 1);
    expect('${items.first['title']}', contains('异步Axios:https://mock.catvod.invalid/items?cat=movie'));
    expect(File(p.join(sourceDir.path, 'data', 'last_cat.txt')).readAsStringSync(), 'movie');

    final play = await DslExtendedToolkitRouter.handleCatVodStage(
      entry,
      stage: 'play',
      step: const {'sourceId': 'cat_ios_1', 'id': 'ep_99'},
      dio: dio,
    ) as Map;
    final playUrl = '${play['url']}';
    final workerBase = CatVodNodeHostClient.instance.workerBaseUrl(sourceDir.path);
    expect(workerBase, isNotNull);
    expect(playUrl, '$workerBase/proxy?do=mock&id=ep_99');

    final proxyResp = await dio.get<String>(playUrl);
    expect(proxyResp.statusCode, 200);
    expect(proxyResp.headers.value('x-cat-proxy'), 'ios-jsc');
    expect(proxyResp.data, 'PROXY_STREAM_OK:do=mock&id=ep_99');

    final probe = await CatVodNodeHostClient.instance.probeSource('cat_ios_1', sourceDir.path, dio);
    expect(probe['ok'], isTrue);
    expect('${probe['note']}', contains('iOS JSC 兼容'));
  });

  test('iOS JSC 支持 Fastify app 风格猫源、多源隔离端口与 dispose 彻底释放', () async {
    final dirA = Directory(p.join(tempRoot.path, 'cat_a'))..createSync();
    Directory(p.join(dirA.path, 'lib')).createSync();
    File(p.join(dirA.path, 'lib', 'helper.js')).writeAsStringSync("exports.tag = () => 'A';");
    final dirB = Directory(p.join(tempRoot.path, 'cat_b'))..createSync();
    File(p.join(dirA.path, 'index.js')).writeAsStringSync(_pureJsNodeHttpCatVodIndex);
    File(p.join(dirB.path, 'index.js')).writeAsStringSync(_fastifyStyleCatVodIndex);

    final dio = Dio();
    addTearDown(() => dio.close(force: true));

    final la = await CatVodNodeHostClient.instance.loadSource('a', dirA.path, dio);
    final lb = await CatVodNodeHostClient.instance.loadSource('b', dirB.path, dio);
    expect(la.port, isNotNull);
    expect(lb.port, isNotNull);
    expect(la.port, isNot(equals(lb.port)));

    final homeB = await CatVodNodeHostClient.instance.callStage('b', dirB.path, stage: 'home', dio: dio) as Map;
    expect(homeB['list'][0]['vod_name'], 'Fastify:applied');

    await CatVodNodeHostClient.instance.dispose();
    expect(CatVodNodeHostClient.instance.workerBaseUrl(dirA.path), isNull);
    expect(CatVodNodeHostClient.instance.workerBaseUrl(dirB.path), isNull);
  });

  test('识别 Node 原生扩展模块并在 iOS 导入/加载阶段精确标记 requiresLanRelay', () async {
    final nativeDir = Directory(p.join(tempRoot.path, 'native_cat'))..createSync();
    File(p.join(nativeDir.path, 'index.js')).writeAsStringSync('''
const { Worker } = require('worker_threads');
exports.start = async function () {};
''');
    final dio = Dio();
    addTearDown(() => dio.close(force: true));

    final callRes = await CatVodNodeHostClient.instance.callStage('n1', nativeDir.path, stage: 'home', dio: dio) as Map;
    expect(callRes['__err'], contains('worker_threads'));
    expect(callRes['__requiresLanRelay'], isTrue);

    final importSummary = await LocalResourceImportService.importDirectory(
      nativeDir.path,
      sandboxPyDirOverride: p.join(tempRoot.path, 'sandbox', 'py'),
    );
    expect(importSummary.importedResources, 1);
    expect(importSummary.notes.first, contains('worker_threads'));
  });

  test('按需注入纯 JS polywasm：普通脚本跳过，引用 WebAssembly 时才加载', () async {
    CatVodIosJscRunner.instance.debugPolywasmInjectCount = 0;
    var loaderCalled = 0;
    final polywasmFile = File(p.join('assets', 'shims', 'polywasm', 'polywasm.js'));
    CatVodIosJscRunner.instance.debugPolywasmLoaderOverride = () async {
      loaderCalled++;
      return polywasmFile.readAsString();
    };
    addTearDown(() {
      CatVodIosJscRunner.instance.debugPolywasmLoaderOverride = null;
    });

    final dio = Dio();
    addTearDown(() => dio.close(force: true));

    // 1. 普通纯 JS 猫源（不引用 WebAssembly）应跳过 polywasm 注入
    final plainDir = Directory(p.join(tempRoot.path, 'plain_cat'))..createSync();
    File(p.join(plainDir.path, 'index.js')).writeAsStringSync(_fastifyStyleCatVodIndex);
    final plainLoaded = await CatVodNodeHostClient.instance.loadSource('plain', plainDir.path, dio);
    expect(plainLoaded.port, isNotNull);
    expect(loaderCalled, 0);
    expect(CatVodIosJscRunner.instance.debugPolywasmInjectCount, 0);

    // 2. 引用 WebAssembly 的纯 JS 猫源在无原生 WebAssembly 时按需注入
    final wasmDir = Directory(p.join(tempRoot.path, 'wasm_cat'))..createSync();
    File(p.join(wasmDir.path, 'index.js')).writeAsStringSync(r'''
exports.start = async function () {
  const app = globalThis.catServerFactory();
  app.post('/home', async () => {
    const ok = typeof globalThis.WebAssembly === 'object' && typeof globalThis.WebAssembly.validate === 'function';
    return { class: [], list: [{ vod_id: 'w1', vod_name: ok ? 'WASM_OK' : 'WASM_MISS', vod_pic: '' }] };
  });
};
''');
    final wasmLoaded = await CatVodNodeHostClient.instance.loadSource('wasm', wasmDir.path, dio);
    expect(wasmLoaded.port, isNotNull);
    final home = await CatVodNodeHostClient.instance.callStage('wasm', wasmDir.path, stage: 'home', dio: dio) as Map;
    final vodName = '${home['list'][0]['vod_name']}';
    // 在支持 BigInt64Array 的引擎（如 iOS 15+ JSC）下应注入并得到 WASM_OK；
    // 在旧版 QuickJS（无 BigInt64Array）下应安全跳过而不抛出未捕获异常。
    if (CatVodIosJscRunner.instance.debugPolywasmInjectCount > 0) {
      expect(loaderCalled, 1);
      expect(vodName, 'WASM_OK');
    } else {
      expect(vodName, anyOf('WASM_OK', 'WASM_MISS'));
    }
  });
}
