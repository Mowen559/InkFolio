import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_action_executor.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_host_bridge.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_hiker_catalog_normalizer.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_source_projection_service.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';
import 'package:deepcloud_mobile/presentation/dsl/dsl_freeform_lists_and_bars.dart';
import 'package:deepcloud_mobile/presentation/toolkits/dsl_resource_manage_sheet.dart';
import 'package:deepcloud_mobile/presentation/toolkits/dsl_source_card_actions.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('影客资源管理、首页选中持久化与图片防盗链回归测试', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('dsl_reg_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'reg_test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('1. DslSourceCard 「...」按钮可打开管理菜单并支持编辑保存与列表刷新', (tester) async {
      await tester.runAsync(
        () => DslResourceSourceStore.upsert(
          const ToolkitResourceEntry(
            id: 'tk_demo_1',
            kind: 'cms-json',
            title: '测试演示源A',
            baseUrl: 'https://demo-a.example.test/api.php/provide/vod/',
            group: '演示组',
          ),
        ),
      );

      var refreshCount = 0;
      final node = DeepNodeDefinition.fromJson({
        'id': 'card_1',
        'type': 'SourceCard',
        'onClick': [
          {'type': 'toast', 'message': 'activated'},
        ],
      });
      final record = {
        'id': 'tk_demo_1',
        'title': '测试演示源A',
        'badge': 'CMS',
        'statusText': '可用',
        'url': 'https://demo-a.example.test/api.php/provide/vod/',
        'active': true,
      };

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DslSourceMutationScope(
              appId: 'app-yingke-test',
              onSourcesChanged: () => refreshCount += 1,
              child: SizedBox(
                width: 320,
                height: 150,
                child: DslSourceCard(
                  node: node,
                  props: const {},
                  record: record,
                  index: 0,
                  onTrigger: (_, {item, index, event}) {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.more_horiz_rounded));
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      expect(find.text('设为当前使用'), findsOneWidget);
      expect(find.text('编辑资源配置'), findsOneWidget);
      expect(find.text('连接测速与探测'), findsOneWidget);
      expect(find.text('删除此资源'), findsOneWidget);

      await tester.tap(find.text('编辑资源配置'));
      await tester.pumpAndSettle();

      expect(find.textContaining('编辑'), findsWidgets);
      await tester.enterText(find.byType(TextField).first, '测试演示源A-已修改');
      await tester.tap(find.text('保存修改'));
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      final saved = await tester.runAsync(() => DslResourceSourceStore.findById('tk_demo_1'));
      expect(saved, isNotNull);
      expect(saved!.title, '测试演示源A-已修改');
      expect(refreshCount, 1);
    });

    testWidgets('2. DslResourceManageSheet 为每条资源展示编辑按钮并可独立编辑保存', (tester) async {
      await tester.runAsync(
        () => DslResourceSourceStore.upsert(
          const ToolkitResourceEntry(
            id: 'tk_demo_sheet',
            kind: 'tvbox-py',
            title: '批管条目',
            baseUrl: 'https://sheet.example.test/spider.py',
          ),
        ),
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: DslResourceManageSheet(),
          ),
        ),
      );
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      expect(find.text('批管条目'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.edit_outlined).first);
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField).first, '批管条目-重命名');
      await tester.tap(find.text('保存修改'));
      await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();

      final updated = await tester.runAsync(() => DslResourceSourceStore.findById('tk_demo_sheet'));
      expect(updated?.title, '批管条目-重命名');
    });

    test('3. setState 修改 activeSourceId 与 category 自动持久化并在重进时通过 prefs 恢复选中状态', () async {
      await DslResourceSourceStore.upsert(
        const ToolkitResourceEntry(
          id: 'tk_src_1',
          kind: 'cms-json',
          title: '源一',
          baseUrl: 'https://s1.example.test/api',
        ),
      );
      await DslResourceSourceStore.upsert(
        const ToolkitResourceEntry(
          id: 'tk_src_2',
          kind: 'cms-json',
          title: '源二',
          baseUrl: 'https://s2.example.test/api',
        ),
      );

      final pkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {'id': 'app-persist-test', 'name': '持久化测试', 'version': 1, 'entryPage': 'home'},
        'pages': {
          'home': {
            'title': '首页',
            'root': {'id': 'p1', 'type': 'Page'},
          },
        },
      });
      final executor = DslActionExecutor(pipelineExecutor: DslIsolateExecutor());
      var state = <String, dynamic>{'activeSourceId': 'tk_src_1', 'category': '1'};

      await executor.executeActions(
        actions: const [
          {
            'type': 'setState',
            'patch': {'activeSourceId': 'tk_src_2', 'category': '99'},
          },
        ],
        pkg: pkg,
        state: state,
        route: const {},
        form: const {},
        onNavigate: (_, __) {},
        onStateUpdated: (next) => state = next,
      );

      var prefs = await DslHostBridge.loadAppPrefs(pkg.id);
      expect(prefs['activeSourceId'], 'tk_src_2');
      expect(prefs['category'], '99');

      // 切换新源且未传入新分类时，旧分类偏好应被自动清空避免跨源串类
      await executor.executeActions(
        actions: const [
          {
            'type': 'setState',
            'patch': {'activeSourceId': 'tk_src_1'},
          },
        ],
        pkg: pkg,
        state: state,
        route: const {},
        form: const {},
        onNavigate: (_, __) {},
        onStateUpdated: (next) => state = next,
      );

      prefs = await DslHostBridge.loadAppPrefs(pkg.id);
      expect(prefs['activeSourceId'], 'tk_src_1');
      expect(prefs['category'], '');

      // DslSourceProjectionService 在外部传入 default/'auto' 时也应回读 prefs['activeSourceId']
      final projected = await DslSourceProjectionService.loadProjectedSources(pkg.id, activeSourceId: 'auto');
      final s1 = projected.firstWhere((e) => e['id'] == 'tk_src_1');
      final s2 = projected.firstWhere((e) => e['id'] == 'tk_src_2');
      expect(s1['active'], isTrue);
      expect(s2['active'], isFalse);

      // installedRules 不应命中 90s 过期缓存：新增第 3 个源应立刻在 pipeline hostQuery 中可见
      const hostPkgJson = {
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'app': {'id': 'app-persist-test', 'name': '持久化测试', 'version': 1, 'entryPage': 'home'},
        'pipelines': {
          'getSources': [
            {'op': 'hostQuery', 'target': 'installedRules'},
          ],
        },
        'pages': {
          'home': {
            'title': '首页',
            'root': {'id': 'p1', 'type': 'Page'},
          },
        },
      };
      final isoPkg = DeepAppPackage.fromJson(hostPkgJson);
      final iso = DslIsolateExecutor();
      final out1 = await iso.execute(isoPkg, 'getSources', const {});
      expect((out1.data as List).any((e) => e['id'] == 'tk_src_3'), isFalse);

      await DslResourceSourceStore.upsert(
        const ToolkitResourceEntry(
          id: 'tk_src_3',
          kind: 'cms-json',
          title: '源三',
          baseUrl: 'https://s3.example.test/api',
        ),
      );
      final out2 = await iso.execute(isoPkg, 'getSources', const {});
      expect((out2.data as List).any((e) => e['id'] == 'tk_src_3'), isTrue);
    });

    test('4. cleanCoverUrl / promoteToUltraHd / HikerImageUrl 防盗链与相对路径保留完整链路', () {
      const baseSite = 'https://vod-origin.example.test/index.php/vod/type';
      expect(
        DslHikerCatalogNormalizer.cleanCoverUrl('/upload/vod/cover.jpg@Referer=https://cdn-ref.example.test/', baseUrl: baseSite),
        'https://vod-origin.example.test/upload/vod/cover.jpg@Referer=https://cdn-ref.example.test/',
      );
      expect(
        DslHikerCatalogNormalizer.cleanCoverUrl('//cdn.example.test/a.webp@Headers={"Referer":"https://r.example.test/"}', baseUrl: baseSite),
        'https://cdn.example.test/a.webp@Headers={"Referer":"https://r.example.test/"}',
      );
      expect(
        DslHikerCatalogNormalizer.cleanCoverUrl('https://img.example.test/mv.jpg@Referer=', baseUrl: baseSite),
        'https://img.example.test/mv.jpg',
      );

      final normalized = DslHikerCatalogNormalizer.normalizeHikerItems(
        [
          RuleItem(
            title: '测试影片',
            img: '/poster/1.jpg',
            url: 'https://vod-origin.example.test/detail/1',
            colType: ArticleColType.movie3,
          ),
        ],
        'rule_demo',
        sourceUrl: baseSite,
      );
      expect(normalized.single['cover'], 'https://vod-origin.example.test/poster/1.jpg');
      expect(normalized.single['referer'], 'https://vod-origin.example.test/');

      expect(
        HikerImageUrl.promoteToUltraHd('https://img3.doubanio.com/view/photo/s_ratio_poster/public/p1.jpg@Referer=https://movie.douban.com/'),
        'https://img3.doubanio.com/view/photo/l_ratio_poster/public/p1.jpg@Referer=https://movie.douban.com/',
      );

      final parsedWithFallback = HikerImageUrl.parse(
        'https://cdn-unknown.example.test/pic/poster.jpg',
        fallbackReferer: 'https://vod-origin.example.test/',
      );
      expect(parsedWithFallback.headers?['Referer'], 'https://vod-origin.example.test/');
      expect(parsedWithFallback.hasExplicitReferer, isFalse);

      final candidates = HikerImageUrl.buildAntiHotlinkHeaderCandidates(
        parsedWithFallback.url,
        parsedWithFallback.headers,
        explicitReferer: parsedWithFallback.hasExplicitReferer,
      );
      expect(candidates.first['Referer'], 'https://vod-origin.example.test/');
      expect(candidates.any((h) => h['Referer'] == 'https://cdn-unknown.example.test/'), isTrue);
      expect(candidates.any((h) => h['Origin'] == 'https://vod-origin.example.test'), isTrue);
      expect(candidates.any((h) => !h.containsKey('Referer')), isTrue);
    });
  });
}
