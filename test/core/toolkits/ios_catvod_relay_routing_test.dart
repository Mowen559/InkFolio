import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/engine/catvod/catvod_node_host_client.dart';
import 'package:deepcloud_mobile/core/engine/catvod/catvod_restricted_fallback_helper.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_toolkit_catalog_router.dart';
import 'package:deepcloud_mobile/core/toolkits/neutral_lan_rpc_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/neutral_worker_runtime_bridge.dart';
import 'package:deepcloud_mobile/core/toolkits/platform_capability_matrix.dart';
import 'package:deepcloud_mobile/core/toolkits/runtime_env_detector_service.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';

const String _simplePureCatJs = r'''
exports.start = async function () {
  const app = globalThis.catServerFactory();
  app.post('/home', async () => ({
    class: [{ type_id: 'tv', type_name: '剧集' }],
    list: [{ vod_id: 'c1', vod_name: '纯JS本地直跑', vod_pic: '' }],
  }));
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
    tempRoot = await Directory.systemTemp.createTemp('ios_catvod_relay_');
    CatVodNodeHostClient.instance.debugIsIosOverride = true;
    await NeutralLanRpcBridge.saveConfig(endpoint: '', token: '');
  });

  tearDown(() async {
    await CatVodNodeHostClient.instance.debugResetForTest();
    CatVodNodeHostClient.instance.debugIsIosOverride = null;
    await NeutralLanRpcBridge.saveConfig(endpoint: '', token: '');
    AppDatabase.instance.setDatabaseForTesting(null);
    await db.close();
    if (await tempRoot.exists()) {
      await tempRoot.delete(recursive: true);
    }
  });

  test('DslToolkitCatalogRouter 在 iOS 上直跑纯 JS 猫源，遇 Node 原生模块自动走局域网协同或引导', () async {
    final pureDir = Directory(p.join(tempRoot.path, 'pure'))..createSync();
    File(p.join(pureDir.path, 'index.js')).writeAsStringSync(_simplePureCatJs);

    final nativeDir = Directory(p.join(tempRoot.path, 'native'))..createSync();
    File(p.join(nativeDir.path, 'index.js')).writeAsStringSync(
      "const { spawn } = require('child_process'); exports.start = async () => {};",
    );

    final pureEntry = ToolkitResourceEntry(id: 'cat_pure', kind: 'tvbox_cat', title: '纯JS猫源', baseUrl: pureDir.path);
    final nativeEntry = ToolkitResourceEntry(id: 'cat_native', kind: 'tvbox_cat', title: '原生猫源', baseUrl: nativeDir.path);
    await DslResourceSourceStore.upsertAll([pureEntry, nativeEntry]);

    final dio = Dio();
    addTearDown(() => dio.close(force: true));

    // 1. 纯 JS 猫源无需协同节点即可在 iOS 直接返回数据
    final localItems = await DslToolkitCatalogRouter.handleCatalogStage(
      pureEntry,
      stage: 'list',
      step: {'sourceId': pureEntry.id},
      dio: dio,
    ) as List;
    expect(localItems.first['title'], '纯JS本地直跑');

    // 2. 依赖 child_process 且未配对协同节点 -> 返回结构化 iOS 引导卡片（非未检测到 Node 报错）
    final guidance = await DslToolkitCatalogRouter.handleCatalogStage(
      nativeEntry,
      stage: 'list',
      step: {'sourceId': nativeEntry.id},
      dio: dio,
    ) as List;
    expect('${guidance.first['title']}', contains('child_process'));
    expect(guidance.any((m) => '${m['title']}'.contains('局域网协同') || '${m['badge'] ?? ''}'.contains('同步')), isTrue);

    // 3. 配对局域网协同服务端后 -> 自动将原生猫源转发给桌面/Android 节点执行
    final mockRelayServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => mockRelayServer.close(force: true));
    unawaited(mockRelayServer.forEach((req) async {
      final raw = await utf8.decoder.bind(req).join();
      final body = jsonDecode(raw) as Map<String, dynamic>;
      expect(req.uri.path, '/dsl/invoke');
      expect(req.headers.value('x-lan-token'), '888666');
      expect(body['params']['entry']['id'], 'cat_native');
      final stageReq = '${body['params']['stage'] ?? ''}';
      req.response.statusCode = 200;
      req.response.headers.contentType = ContentType.json;
      req.response.write(jsonEncode({
        'ok': true,
        'data': stageReq == 'categories'
            ? [
                const {'label': '推荐首页', 'value': ''},
                const {'label': '电影', 'value': 'movie'},
              ]
            : [
                {'id': 'lan_1', 'title': '局域网协同返回片源', 'sourceId': 'cat_native', 'sourceKind': 'tvbox_cat'},
              ],
      }));
      await req.response.close();
    }));

    await NeutralLanRpcBridge.saveConfig(
      endpoint: 'http://127.0.0.1:${mockRelayServer.port}',
      token: '888666',
    );
    final relayedItems = await DslToolkitCatalogRouter.handleCatalogStage(
      nativeEntry,
      stage: 'list',
      step: {'sourceId': nativeEntry.id},
      dio: dio,
    ) as List;
    expect(relayedItems.length, 1);
    expect(relayedItems.first['title'], '局域网协同返回片源');

    final probeRelayed = await CatVodRestrictedFallbackHelper.probeWithRelay(nativeEntry.id, nativeDir.path, dio);
    expect(probeRelayed['ok'], isTrue);
    expect(probeRelayed['relayed'], isTrue);
  });

  test('NeutralWorkerRuntimeBridge checkSupport/probe 与 iOS 环境探针、能力矩阵准确反映双层支持', () async {
    final dio = Dio();
    addTearDown(() => dio.close(force: true));

    final support = await NeutralWorkerRuntimeBridge.executeNodeWorker({'action': 'checkSupport'}, dio) as Map;
    expect(support['supported'], isTrue);

    final iosProbe = await RuntimeEnvDetectorService.probeNode(platformOverride: 'ios');
    expect(iosProbe.available, isTrue);
    expect(iosProbe.binaryPath, 'javascriptcore-inprocess');
    expect(iosProbe.capabilitySummary, contains('JavaScriptCore'));

    final report = PlatformCapabilityMatrix.buildFromReport(
      platform: 'ios',
      envReport: RuntimeEnvReport(platform: 'ios', checkedAtMs: 1, items: [iosProbe]),
    );
    final nodeCap = report.byId('node_extension');
    expect(nodeCap?.level, CapabilitySupportLevel.degradedFallback);
    expect(nodeCap?.summary, contains('JavaScriptCore'));
  });
}
