import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_action_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_models.dart';
import 'package:deepcloud_mobile/core/kernel/contribution_registry.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_widget_tmdb_router.dart';
import 'package:deepcloud_mobile/core/toolkits/tmdb_cache_store.dart';
import 'package:deepcloud_mobile/core/toolkits/tmdb_toolkit_service.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    TmdbToolkitService.clearCacheForTest();
    ContributionRegistry.instance.resetAllForTest();
  });

  group('TMDB 持久化缓存历史与跨应用直接 callRole 引用', () {
    test('TmdbCacheStore 持久化详情/刮削快照并维护去重倒序缓存历史与离线检索', () async {
      await TmdbCacheStore.putCachedDetail('tv', '2001', {
        'id': '2001',
        'tmdbId': 2001,
        'mediaType': 'tv',
        'title': '九门',
        'cover': 'https://image.tmdb.org/t/p/w500/jiu.jpg',
        'year': '2026',
        'rating': '8.6',
      });

      await TmdbCacheStore.putCachedScrape('老九门', 'tv', null, {
        'matched': {
          'id': '2002',
          'tmdbId': 2002,
          'mediaType': 'tv',
          'title': '老九门',
          'cover': 'https://image.tmdb.org/t/p/w500/old.jpg',
          'year': '2016',
          'rating': '7.4',
        },
        'candidates': const [],
      });

      final detailHit = await TmdbCacheStore.getCachedDetail('tv', '2001');
      expect(detailHit?['title'], equals('九门'));

      final scrapeHit = await TmdbCacheStore.getCachedScrape('老九门', 'tv', null);
      expect((scrapeHit?['matched'] as Map?)?['title'], equals('老九门'));

      final history = await DslWidgetTmdbRouter.queryTmdbToolkit('getHistory', const {}, Dio());
      expect(history, isA<List>());
      expect((history as List).length, equals(2));
      expect(history.first['title'], equals('老九门'));

      final offline = await TmdbCacheStore.searchOfflineHistory('九门');
      expect(offline.length, equals(2));

      final cleared = await DslWidgetTmdbRouter.queryTmdbToolkit('clearHistory', const {}, Dio());
      expect(cleared, isEmpty);
      expect(await TmdbCacheStore.loadHistory(), isEmpty);
    });

    test('其他小程序页面可在 UI 动作直接通过 type: callRole 声明引用 metadata-provider 并传值', () async {
      final callerPkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'caller-app', 'name': '任意影视小程序', 'version': 1, 'entryPage': 'home'},
        'pages': {
          'home': {
            'title': '首页',
            'state': {'meta': <String, dynamic>{}},
            'root': {'id': 'r', 'type': 'Page', 'children': []},
          }
        },
      });

      ContributionRegistry.instance.providers.register(
        ContributedProviderDescriptor(
          id: 'tmdb-enrich-detail',
          providerId: 'toolkit-tmdb-scraper',
          role: 'metadata-provider',
          pipeline: 'enrichDetail',
          priority: 90,
          customInvoker: (params) async => {
            'title': '${params['title'] ?? ''}',
            'cover': 'https://image.tmdb.org/t/p/w500/test.jpg',
            'year': '2026',
            'tmdbMatched': true,
          },
        ),
      );

      final exec = DslIsolateExecutor(dio: Dio());
      final actionExecutor = DslActionExecutor(pipelineExecutor: exec);
      var updatedState = <String, dynamic>{'meta': <String, dynamic>{}};

      await actionExecutor.executeActions(
        actions: [
          {
            'type': 'callRole',
            'role': 'metadata-provider',
            'pipeline': 'enrichDetail',
            'params': {'title': r'${route.title}'},
            'assignTo': 'state.meta',
          },
        ],
        pkg: callerPkg,
        state: updatedState,
        route: const {'title': '九门'},
        form: const {},
        onStateUpdated: (next) => updatedState = next,
        onNavigate: (_, __) {},
      );

      final meta = updatedState['meta'] as Map;
      expect(meta['title'], equals('九门'));
      expect(meta['tmdbMatched'], isTrue);
      expect(meta['cover'], contains('test.jpg'));
    });

    test('toolkit-tmdb-scraper v4 规则搜索绑定 event.keyword 并导出 getHistory/clearHistory 管道', () {
      final file = File('../deepcloud-rules/rules/tool/toolkit-tmdb-scraper/rule.json');
      expect(file.existsSync(), isTrue);
      final map = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      final pkg = DeepAppPackage.fromJson(map);
      expect(pkg.version, equals(4));
      expect(pkg.pipelines.containsKey('getHistory'), isTrue);
      expect(pkg.pipelines.containsKey('clearHistory'), isTrue);
      final raw = file.readAsStringSync();
      expect(raw, contains(r'${event.keyword}'));
      expect(raw, isNot(contains(r'${event.value}')));
    });
  });
}
