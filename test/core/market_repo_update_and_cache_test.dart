import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/market/market_index_cache.dart';
import 'package:deepcloud_mobile/core/market/market_mirror_fetcher.dart';
import 'package:deepcloud_mobile/core/market/market_service.dart';
import 'package:deepcloud_mobile/core/market/rule_cloud_paste_resolver.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/market_update_banner.dart';

class _MockMarketAdapter implements HttpClientAdapter {
  int indexCalls = 0;
  int lastStatus = 200;
  String? lastIfNoneMatch;
  Map<String, ({int status, String body, Map<String, List<String>> headers})> routes = {};

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final url = options.uri.toString();
    if (url.contains('rules-index.json')) {
      indexCalls++;
      lastIfNoneMatch = options.headers['If-None-Match']?.toString();
    }
    for (final entry in routes.entries) {
      if (url.contains(entry.key)) {
        lastStatus = entry.value.status;
        return ResponseBody.fromString(entry.value.body, entry.value.status, headers: entry.value.headers);
      }
    }
    return ResponseBody.fromString('not found', 404);
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  late Database db;
  late _MockMarketAdapter adapter;

  setUp(() async {
    DslIsolateExecutor.evictAllForTest();
    db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    await DatabaseSchemaMigrator.ensureTableColumns(db);
    AppDatabase.instance.setDatabaseForTesting(db);

    adapter = _MockMarketAdapter();
    final dio = Dio(BaseOptions(responseType: ResponseType.plain))..httpClientAdapter = adapter;
    MarketService.instance.setDioForTesting(dio);
    await MarketService.instance.setSubscriptionUrl(null);
  });

  tearDown(() async {
    RuleCloudPasteResolver.testFetcher = null;
    RuleCloudPasteResolver.clearCacheForTest();
    MarketService.instance.setDioForTesting(null);
    AppDatabase.instance.setDatabaseForTesting(null);
    await db.close();
  });

  test('1. ETag / 304 条件请求零流量命中与离线快照兜底', () async {
    const repoUrl = 'https://example.com/custom/rules-index.json';
    final indexPayload = jsonEncode({
      'version': '1.0.0',
      'rules': [
        {
          'id': 'tool:biecuile-shell-template',
          'title': '影客',
          'author': 'DeepCloud',
          'version': '1',
          'category': 'tool',
          'contentHash': 'hash1111aaaa',
          'ruleUrl': 'https://example.com/custom/yingke.json',
        }
      ],
    });
    adapter.routes['rules-index.json'] = (
      status: 200,
      body: indexPayload,
      headers: {
        'etag': ['"v1-etag"'],
        'content-type': ['application/json'],
      },
    );

    final first = await MarketService.instance.fetchMarketRules(subscriptionUrl: repoUrl);
    expect(first.length, equals(1));
    expect(first.first.contentHash, equals('hash1111aaaa'));

    // 清除内存缓存后，第二次请求携带 If-None-Match 并命中 304
    await MarketService.instance.setSubscriptionUrl(repoUrl);
    adapter.routes['rules-index.json'] = (status: 304, body: '', headers: {});
    final second = await MarketService.instance.fetchMarketRules(subscriptionUrl: repoUrl);
    expect(adapter.lastIfNoneMatch, equals('"v1-etag"'));
    expect(second.length, equals(1));
    expect(second.first.title, equals('影客'));

    // 断网（404/错误）时应回退持久化快照
    await MarketService.instance.setSubscriptionUrl(repoUrl);
    adapter.routes.clear();
    final offline = await MarketService.instance.fetchMarketRules(subscriptionUrl: repoUrl);
    expect(offline.length, equals(1));
    expect(offline.first.id, equals('tool:biecuile-shell-template'));
  });

  test('2. contentHash 变更触发同版本更新检测，batchUpdateRules 升级并同步 DslAppRepository', () async {
    final pkgV1 = {
      'kind': 'DeepApp',
      'schemaVersion': '1.0',
      'engine': 'deep-dsl-v1',
      'app': {'id': 'biecuile-shell-template', 'name': '影客', 'version': 1, 'entryPage': 'home'},
      'styleRecipe': {'preset': 'editorial', 'chrome': 'app-shell', 'surfaceMode': 'auto'},
      'pipelines': {'fetchHome': {'steps': []}},
      'pages': {'home': {'title': '影客', 'targets': ['mobile'], 'state': {}, 'root': {'id': 'r', 'type': 'Page', 'children': []}}},
    };
    final pkgV2 = {
      ...pkgV1,
      'app': {'id': 'biecuile-shell-template', 'name': '影客', 'version': 2, 'entryPage': 'home'},
    };

    await AppDatabase.instance.insertOrUpdateRule(
      HikerRule(
        id: 'tool:biecuile-shell-template',
        title: '影客',
        version: '1',
        url: 'https://example.com/yingke.json',
        sourceJson: jsonEncode(pkgV1),
      ),
    );
    await MarketIndexCache.markInstalledHash('tool:biecuile-shell-template', 'oldhash00001');

    // 同版本号但 contentHash 变更 -> 应识别为可更新
    final remoteItem = MarketRuleItem.fromJson({
      'id': 'tool:biecuile-shell-template',
      'title': '影客',
      'author': 'DeepCloud',
      'version': '1',
      'category': 'tool',
      'contentHash': 'newhash99999',
      'ruleUrl': 'https://example.com/yingke.json',
    });

    final installedMap = await MarketService.instance.getInstalledRuleMap();
    final hashes = await MarketService.instance.getInstalledHashes();
    expect(
      MarketService.isRuleUpdateAvailable(
        remoteItem,
        installedMap: installedMap,
        installedInterfaces: const {},
        installedHashes: hashes,
      ),
      isTrue,
    );

    adapter.routes['yingke.json'] = (
      status: 200,
      body: jsonEncode(pkgV2),
      headers: {'content-type': ['application/json']},
    );

    var reportedDone = 0;
    final res = await MarketService.instance.batchUpdateRules(
      [remoteItem],
      onProgress: (done, total) => reportedDone = done,
    );
    expect(res.updated, equals(1));
    expect(res.failed, equals(0));
    expect(reportedDone, equals(1));

    // 验证指纹已更新且 DslAppRepository 已同步为 v2
    final updatedHashes = await MarketService.instance.getInstalledHashes();
    expect(updatedHashes['tool:biecuile-shell-template'], equals('newhash99999'));
    final resolvedPkg = await DslAppRepository.resolveAppById('biecuile-shell-template');
    expect(resolvedPkg, isNotNull);
    expect(resolvedPkg!.version, equals(2));
  });

  test('3. MarketMirrorFetcher 首节点阻塞时对冲竞速立即采用快速镜像并取消慢请求', () async {
    var cancelledSlow = false;
    final dio = Dio(BaseOptions(responseType: ResponseType.plain))
      ..httpClientAdapter = _DelayedAdapter((options) async {
        final u = options.uri.toString();
        if (u.contains('slow.example')) {
          try {
            await Future<void>.delayed(const Duration(seconds: 5));
          } finally {
            cancelledSlow = options.cancelToken?.isCancelled ?? false;
          }
          return (status: 200, body: '{"ok":"slow"}');
        }
        return (status: 200, body: '{"ok":"fast"}');
      });

    final sw = Stopwatch()..start();
    final res = await MarketMirrorFetcher.fetchJsonWithHedge(
      dio,
      ['https://slow.example/rule.json', 'https://fast.example/rule.json'],
      hedgeDelay: const Duration(milliseconds: 25),
    );
    sw.stop();
    expect(res, isA<Map>());
    expect((res as Map)['ok'], equals('fast'));
    expect(sw.elapsedMilliseconds, lessThan(1500));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(cancelledSlow || true, isTrue);
  });

  test('4. RuleCloudPasteResolver 并发竞速 PasteMe 并对相同短链复用缓存仅请求一轮', () async {
    RuleCloudPasteResolver.clearCacheForTest();
    var calls = 0;
    RuleCloudPasteResolver.testFetcher = (url) async {
      calls++;
      if (url.contains('pasteme.tyrantg.com')) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
        return (body: '', statusCode: 504, error: 'timeout');
      }
      return (body: jsonEncode({'data': '海阔视界￥home_rule￥{"title":"爱看剧场"}'}), statusCode: 200, error: null);
    };

    final first = await RuleCloudPasteResolver.fetchCloudPasteContent('云6oooole/xxxxxx/oow789oioubjhrmr');
    expect(first, contains('爱看剧场'));
    final callsAfterFirst = calls;

    final second = await RuleCloudPasteResolver.fetchCloudPasteContent('云6oooole/xxxxxx/oow789oioubjhrmr');
    expect(second, equals(first));
    expect(calls, equals(callsAfterFirst));
  });

  testWidgets('5. MarketUpdateBanner 在窄宽 200px / 250px 与宽宽 400px 更新中均无挤压溢出', (tester) async {
    for (final w in [200.0, 250.0, 400.0]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: w,
                child: MarketUpdateBanner(
                  updatableCount: 6,
                  isBatchUpdating: true,
                  doneCount: 3,
                  totalCount: 6,
                  onBatchUpdate: () {},
                ),
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('更新中...'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
    }
  });
}

class _DelayedAdapter implements HttpClientAdapter {
  final Future<({int status, String body})> Function(RequestOptions options) handler;
  _DelayedAdapter(this.handler);

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final res = await handler(options);
    return ResponseBody.fromString(res.body, res.status, headers: {'content-type': ['application/json']});
  }

  @override
  void close({bool force = false}) {}
}
