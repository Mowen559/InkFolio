import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_contract_guard.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/market/market_service.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/core/market/rule_merge_strategy.dart';
import 'package:deepcloud_mobile/core/toolkits/neutral_lan_rpc_bridge.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

class _SingleJsonHttpAdapter implements HttpClientAdapter {
  final Map<String, String> responses;
  _SingleJsonHttpAdapter(this.responses);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final url = options.uri.toString();
    for (final e in responses.entries) {
      if (url.contains(e.key)) {
        return ResponseBody.fromString(e.value, 200, headers: {'content-type': ['application/json']});
      }
    }
    return ResponseBody.fromString('not found', 404);
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> _buildSampleDeepApp({required int version, required String roleName}) => {
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'app': {'id': 'test-hot-sync-app', 'name': '热更新测试应用', 'version': version},
      'entryPage': 'home',
      'roles': [roleName],
      'pipelines': {
        'loadHome': {'steps': [{'op': 'hostQuery', 'target': 'static', 'value': [{'title': 'v$version'}]}]},
      },
      'pages': {
        'home': {
          'title': '首页',
          'onLoad': [{'type': 'fetchPipeline', 'pipeline': 'loadHome', 'assignTo': 'state.items'}],
          'root': {'type': 'Page', 'children': []},
        },
      },
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  late Database db;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    DslIsolateExecutor.evictAllForTest();
    ContributionRegistry.instance.resetAllForTest();
    db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    await DatabaseSchemaMigrator.ensureTableColumns(db);
    AppDatabase.instance.setDatabaseForTesting(db);
  });

  tearDown(() async {
    MarketService.instance.setDioForTesting(null);
    AppDatabase.instance.setDatabaseForTesting(null);
    await NeutralLanRpcBridge.stopServer();
    await db.close();
  });

  test('RuleImportService DeepApp update overwrites stale sys_deep_dsl_apps_v1 and refreshes ContributionRegistry', () async {
    final v1 = _buildSampleDeepApp(version: 1, roleName: 'old-role');
    await DslAppRepository.saveRawPackageJson(v1);
    final staleResolved = await DslAppRepository.resolveAppById('test-hot-sync-app');
    expect(staleResolved?.version, 1);
    expect(staleResolved?.roles, ['old-role']);

    final v2 = _buildSampleDeepApp(version: 2, roleName: 'new-role');
    final importRes = await RuleImportService.instance.parseAndImport(jsonEncode(v2));
    expect(importRes.success, isTrue);

    final updatedResolved = await DslAppRepository.resolveAppById('test-hot-sync-app');
    expect(updatedResolved?.version, 2);
    expect(updatedResolved?.roles, ['new-role']);

    final regBundle = ContributionRegistry.instance.bundleFor('test-hot-sync-app');
    expect(regBundle?.packageVersion, '2');
  });

  test('MarketService installOrUpdateRule refreshes ContributionRegistry and HikerRule fingerprint tracks sourceJson', () async {
    final v1 = _buildSampleDeepApp(version: 1, roleName: 'market-v1');
    final v2 = _buildSampleDeepApp(version: 2, roleName: 'market-v2');

    final r1 = HikerRule.fromJson({...v1, 'source_json': jsonEncode(v1)});
    final r2 = HikerRule.fromJson({...v2, 'source_json': jsonEncode(v2)});
    expect(r1.computeFingerprint(), isNot(equals(r2.computeFingerprint())));
    expect(RuleMergeStrategy.hasDefinitionChanged(r1, r2), isTrue);

    final dio = Dio(BaseOptions(responseType: ResponseType.plain))
      ..httpClientAdapter = _SingleJsonHttpAdapter({'hot-sync-v2.json': jsonEncode(v2)});
    MarketService.instance.setDioForTesting(dio);

    const item = MarketRuleItem(
      id: 'tool:test-hot-sync-app',
      title: '热更新测试应用',
      author: 'DeepCloud',
      version: '2',
      category: '工具',
      rawCategory: 'tool',
      description: 'desc',
      icon: '',
      ruleUrl: 'https://example.com/hot-sync-v2.json',
    );
    await MarketService.instance.installOrUpdateRule(item);

    final bundle = ContributionRegistry.instance.bundleFor('test-hot-sync-app');
    expect(bundle?.packageVersion, '2');
  });

  test('NeutralLanRpcBridge /ping works zero-config with empty token and enforces explicit token', () async {
    final openPort = await NeutralLanRpcBridge.startServer(port: 0);
    expect(openPort, greaterThan(0));
    final dio = Dio();
    final pingResp = await dio.get<dynamic>('http://127.0.0.1:$openPort/ping');
    expect(pingResp.statusCode, 200);
    final pingData = pingResp.data is String ? jsonDecode(pingResp.data as String) : pingResp.data;
    expect(pingData['ok'], isTrue);

    final securedPort = await NeutralLanRpcBridge.startServer(port: 0, token: '998877');
    final forbiddenResp = await dio.post<dynamic>(
      'http://127.0.0.1:$securedPort/dsl/invoke',
      data: const {'appId': 'missing'},
      options: Options(validateStatus: (_) => true),
    );
    expect(forbiddenResp.statusCode, 403);
    dio.close(force: true);
  });

  test('Upgraded dmghk v11 & toolkit-tvbox-live-hub v13 rules remain valid JSON contracts', () {
    final dmghk = jsonDecode(File('../deepcloud-rules/rules/video/dmghk/rule.json').readAsStringSync()) as Map<String, dynamic>;
    expect(dmghk['version'], 11);
    expect('${dmghk['find_rule']}', contains('banner_carousel'));
    expect('${dmghk['find_rule']}', contains('catSlides'));
    expect('${dmghk['detail_find_rule']}', contains('primaryLines'));

    final rawTvbox = File('../deepcloud-rules/rules/tool/toolkit-tvbox-live-hub/rule.json').readAsStringSync();
    final tvbox = jsonDecode(rawTvbox) as Map<String, dynamic>;
    expect((tvbox['app'] as Map)['version'], 14);
    expect(rawTvbox.contains('"tv_row_env"'), isFalse);
    expect(rawTvbox.contains(r'${state.lanPeers.length}'), isTrue);
    expect(tvbox['roles'], contains('catalog-provider'));
    expect(DeepAppPackage.isValidJson(tvbox), isTrue);

    final pipelines = tvbox['pipelines'] as Map<String, dynamic>;
    expect(pipelines.containsKey('pairLanPeer'), isTrue);
    expect(pipelines.containsKey('unpairLanPeer'), isTrue);
    expect(pipelines.containsKey('resetLanToken'), isTrue);

    final resolveStage = pipelines['resolveCatalogStage'] as Map<String, dynamic>;
    expect('${((resolveStage['steps'] as List).first as Map)['fn']}', 'emptyCatalogFallback');
    final contract = resolveStage['outputContract'];
    expect(DslContractGuard.output(const {'url': '', 'headers': {}, 'error': 'play failed'}, contract), isEmpty);
    expect(DslContractGuard.output(const {'error': 'unsupported'}, contract), isEmpty);

    final compatNode = DeepNodeDefinition.fromJson({
      'id': 'tv_lan_peers_list',
      'type': 'DataList',
      'itemTap': [{'type': 'toast', 'message': 'paired'}],
    });
    expect(compatNode.onClick, isNotEmpty);
  });

  test('NeutralLanRpcBridge server & /dsl/invoke are immune to disposed UI Zone CancelToken', () async {
    final pkg = _buildSampleDeepApp(version: 3, roleName: 'catalog-provider');
    await DslAppRepository.saveRawPackageJson(pkg);
    NeutralLanRpcBridge.capabilityPromptHandler = (_, __, ___) async => true;
    addTearDown(() => NeutralLanRpcBridge.capabilityPromptHandler = null);

    final uiToken = CancelToken();
    final port = await DslCapabilityPolicy(prompt: (_, __, ___) async => true)
        .run('test-hot-sync-app', () => NeutralLanRpcBridge.startServer(port: 0), token: uiToken);
    uiToken.cancel('page disposed');

    final dio = Dio();
    final res = await dio.post<dynamic>(
      'http://127.0.0.1:$port/dsl/invoke',
      data: const {'appId': 'test-hot-sync-app', 'pipeline': 'loadHome', 'params': {}},
    );
    expect(res.statusCode, 200);
    final data = res.data is String ? jsonDecode(res.data as String) : res.data;
    expect(data['ok'], isTrue);
    expect((data['data'] as List).first['title'], 'v3');
    dio.close(force: true);
  });
}
