import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/market/market_service.dart';
import 'package:deepcloud_mobile/domain/models/rule_source.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/rule_sources_subpage.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('MarketService 规则仓库能力测试', () {
    test('MarketRuleItem.fromJson 正确解析 rules-index.json 条目与分类映射', () {
      final item = MarketRuleItem.fromJson({
        'id': 'video:fengye-cinema',
        'name': '枫叶影院',
        'title': '枫叶影院',
        'author': 'WorkBuddy',
        'version': '202611136',
        'category': 'video',
        'description': '枫叶影院影视聚合小程序',
        'ruleUrl': 'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules/video/fengye-cinema/rule.json',
      });

      expect(item.id, 'video:fengye-cinema');
      expect(item.title, '枫叶影院');
      expect(item.author, 'WorkBuddy');
      expect(item.version, '202611136');
      expect(item.category, '影视');
      expect(item.rawCategory, 'video');
      expect(item.ruleUrl, contains('fengye-cinema/rule.json'));

      expect(MarketRuleItem.normalizeCategory('short_drama'), '短剧');
      expect(MarketRuleItem.normalizeCategory('audiobook'), '听书');
    });

    test('compareVersions 正确比较版本号', () {
      expect(MarketService.compareVersions('202611136', '202611121'), greaterThan(0));
      expect(MarketService.compareVersions('1.2.0', '1.1.9'), greaterThan(0));
      expect(MarketService.compareVersions('10', '10'), 0);
      expect(MarketService.compareVersions('1.0.0', '1.0.1'), lessThan(0));
    });

    test('buildMirrorUrls 在 preferFreshOrigin 时优先直连 raw.githubusercontent 与代理，绕开 jsDelivr 边缘陈旧缓存', () {
      const cdnUrl = 'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules-index.json';
      final normal = MarketService.buildMirrorUrls(cdnUrl, preferFreshOrigin: false);
      expect(normal.first, startsWith('https://fastly.jsdelivr.net'));

      final fresh = MarketService.buildMirrorUrls(cdnUrl, preferFreshOrigin: true);
      expect(fresh.first, 'https://raw.githubusercontent.com/cloudcat223/deepcloud-rules/main/rules-index.json');
      expect(fresh[1], startsWith('https://ghproxy.net/'));
      expect(fresh.contains(cdnUrl), isTrue);
    });

    test('未填写规则仓库时 fetchMarketRules 严格返回空列表且不发起任何默认外连请求；仅从激活仓库拉取', () async {
      final db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 9,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(db);

      final requestedUrls = <String>[];
      final dio = Dio(BaseOptions(responseType: ResponseType.plain));
      dio.httpClientAdapter = _CapturingAdapter((options) {
        requestedUrls.add(options.uri.toString());
        return jsonEncode({
          'rules': [
            {
              'id': 'custom:demo',
              'title': '自定义仓库规则',
              'author': 'Tester',
              'version': '1.0.0',
              'category': 'tool',
              'ruleUrl': '',
            },
          ],
        });
      });
      MarketService.instance.setDioForTesting(dio);
      addTearDown(() async {
        MarketService.instance.setDioForTesting(null);
        await MarketService.instance.setSubscriptionUrl(null);
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });

      // 1. 写入残留旧缓存键，但在 hk_rule_sources 为空时必须严格忽略且零请求返回空列表
      await AppDatabase.instance.putVar(
        'market_custom_subscription_url',
        'https://stale.example/old.json',
      );
      final emptyResult = await MarketService.instance.fetchMarketRules(forceRefresh: true);
      expect(emptyResult, isEmpty);
      expect(requestedUrls, isEmpty);

      // 2. 用户填入并激活规则仓库后，严格从填写的地址拉取
      await AppDatabase.instance.addRuleSource(
        const RuleSource(
          id: 'src_user',
          name: '自建仓库',
          url: 'https://my-repo.example/index.json',
          isActive: true,
          createdAt: 1000,
        ),
      );
      final populated = await MarketService.instance.fetchMarketRules(forceRefresh: true);
      expect(populated.length, 1);
      expect(populated.first.title, '自定义仓库规则');
      expect(requestedUrls.single, startsWith('https://my-repo.example/index.json'));

      // 3. 删除仓库后再次拉取立即清空缓存并返回空列表
      await AppDatabase.instance.deleteRuleSource('src_user');
      requestedUrls.clear();
      final afterDelete = await MarketService.instance.fetchMarketRules();
      expect(afterDelete, isEmpty);
      expect(requestedUrls, isEmpty);
    });

    testWidgets('RuleSourcesSubpage 与添加弹窗纯净无示例地址且不展示冗余说教横幅', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: RuleSourcesSubpage(initialSources: [])),
      );
      await tester.pumpAndSettle();

      expect(find.text('暂无规则仓库'), findsOneWidget);
      expect(find.text('添加规则仓库'), findsOneWidget);
      expect(find.textContaining('deepcloud-rules'), findsNothing);
      expect(find.textContaining('第三方规则仓库配置示例'), findsNothing);
      expect(find.textContaining('技术中立原则'), findsNothing);

      await tester.tap(find.text('添加规则仓库'));
      await tester.pumpAndSettle();

      expect(find.text('仓库索引地址'), findsOneWidget);
      expect(find.textContaining('deepcloud-rules'), findsNothing);
      expect(find.textContaining('示例'), findsNothing);
    });

    testWidgets('RuleSourcesSubpage 仅允许单个订阅仓库，已有仓库时不展示添加并支持更换订阅链接', (tester) async {
      late Database db;
      await tester.runAsync(() async {
        db = await databaseFactoryFfi.openDatabase(
          inMemoryDatabasePath,
          options: OpenDatabaseOptions(
            version: 9,
            onCreate: DatabaseSchemaMigrator.createDB,
            onOpen: DatabaseSchemaMigrator.onOpen,
          ),
        );
        AppDatabase.instance.setDatabaseForTesting(db);
      });
      addTearDown(() async {
        await tester.runAsync(() async {
          await MarketService.instance.setSubscriptionUrl(null);
          AppDatabase.instance.setDatabaseForTesting(null);
          await db.close();
        });
      });

      const initial = RuleSource(
        id: 'src_only',
        name: '我的主仓库',
        url: 'https://old.example/rules-index.json',
        isActive: true,
        createdAt: 1000,
      );
      await tester.runAsync(() => AppDatabase.instance.addRuleSource(initial));

      await tester.pumpWidget(
        const MaterialApp(home: RuleSourcesSubpage()),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('rule_source_add_btn')), findsNothing);
      expect(find.byKey(const ValueKey('rule_source_replace_btn')), findsOneWidget);
      expect(find.text('更换订阅链接'), findsOneWidget);
      expect(find.text('https://old.example/rules-index.json'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('rule_source_replace_btn')));
      await tester.pumpAndSettle();
      expect(find.text('更换订阅链接'), findsWidgets);

      final fields = find.byType(TextField);
      await tester.enterText(fields.at(1), 'https://new.example/rules-index.json');
      await tester.tap(find.text('保存'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
      await tester.pumpAndSettle();

      final sources = await tester.runAsync(() => AppDatabase.instance.getRuleSources());
      expect(sources?.length, 1);
      expect(sources?.single.url, 'https://new.example/rules-index.json');
      expect(sources?.single.isActive, isTrue);
      expect(find.text('https://new.example/rules-index.json'), findsOneWidget);
    });
  });
}

class _CapturingAdapter implements HttpClientAdapter {
  final String Function(RequestOptions options) responder;
  _CapturingAdapter(this.responder);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<List<int>>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      responder(options),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}
