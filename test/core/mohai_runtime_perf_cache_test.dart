import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/database/variable_dao.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_capability_policy.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_host_bridge.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_isolate_executor.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_resource_source_store.dart';
import 'package:deepcloud_mobile/core/toolkits/dsl_source_projection_service.dart';
import 'package:deepcloud_mobile/core/toolkits/tmdb_toolkit_service.dart';
import 'package:deepcloud_mobile/core/toolkits/toolkit_models.dart';
import 'package:deepcloud_mobile/core/toolkits/widget_models.dart';
import 'package:deepcloud_mobile/core/toolkits/widget_repository_store.dart';
import 'package:deepcloud_mobile/core/toolkits/yingke_live_state_store.dart';
import 'package:deepcloud_mobile/domain/dsl/deep_page_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

Future<Database> _openTempDb(Directory dir, String name) {
  return databaseFactoryFfi.openDatabase(
    p.join(dir.path, name),
    options: OpenDatabaseOptions(
      version: 9,
      singleInstance: false,
      onCreate: DatabaseSchemaMigrator.createDB,
      onOpen: DatabaseSchemaMigrator.onOpen,
    ),
  );
}

String _sampleDeepAppJson({
  required String id,
  required int version,
}) {
  return jsonEncode({
    'kind': 'DeepApp',
    'schemaVersion': '1.0',
    'engine': 'deep-dsl-v1',
    'app': {
      'id': id,
      'name': '测试应用_$id',
      'version': version,
      'entryPage': 'home',
    },
    'pages': {
      'home': {
        'title': '首页',
        'root': {'type': 'Container', 'props': {}},
      },
    },
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('墨海运行时 Epoch 缓存与无效序列化跳过回归测试', () {
    late Directory tempDir;
    late Database db1;
    final List<Database> extraDbs = [];

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('mohai_perf_');
      db1 = await _openTempDb(tempDir, 'db1.db');
      AppDatabase.instance.setDatabaseForTesting(db1);
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      if (db1.isOpen) await db1.close();
      for (final d in extraDbs) {
        if (d.isOpen) await d.close();
      }
      extraDbs.clear();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('DslResourceSourceStore.loadAll 命中缓存并在 upsert/putVar/切库时失效', () async {
      const entry1 = ToolkitResourceEntry(
        id: 'src_a',
        title: '测试源A',
        kind: 'tvbox_cms',
        domain: 'video',
        baseUrl: 'https://vod-a.example/api.php/provide/vod/',
        enabled: true,
      );
      await DslResourceSourceStore.upsert(entry1);

      final first = await DslResourceSourceStore.loadAll();
      expect(first.map((e) => e.id).toList(), ['src_a']);

      // 绕过 putVar 直接改写底层 SQLite，验证期间命中内存缓存
      await db1.insert(
        'hk_storage',
        {
          'storage_key': DslResourceSourceStore.storageKey,
          'storage_value': '[]',
          'update_time': 1,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      final cached = await DslResourceSourceStore.loadAll();
      expect(cached.map((e) => e.id).toList(), ['src_a']);

      // putVar 触发 kvMutationEpoch 自增 + 清理 VariableDao 读缓存后立即生效
      VariableDao.invalidateReadCache(DslResourceSourceStore.storageKey);
      await AppDatabase.instance.putVar('unrelated_kv_bump', '1');
      final afterInvalidation = await DslResourceSourceStore.loadAll();
      expect(afterInvalidation, isEmpty);

      // 切到新库触发 dbInstanceEpoch 自增，两个库互不串库
      await DslResourceSourceStore.upsert(entry1);
      expect((await DslResourceSourceStore.loadAll()).length, 1);
      final db2 = await _openTempDb(tempDir, 'db2.db');
      extraDbs.add(db2);
      AppDatabase.instance.setDatabaseForTesting(db2);
      expect(await DslResourceSourceStore.loadAll(), isEmpty);
    });

    test('DslAppRepository.resolveAppById 使用轻量元数据按 id 解析并按 Epoch 缓存', () async {
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(
          id: 'non_deep_app_noise',
          title: '普通海阔规则',
          url: 'https://noise.example',
          type: 'video',
          findRule: 'js:var a = 1;',
        ),
      );
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(
          id: 'demo-shell',
          title: '演示壳应用',
          url: 'deepapp://demo-shell',
          type: 'deep_app',
          sourceJson: _sampleDeepAppJson(id: 'demo-shell', version: 2),
        ),
      );

      final resolvedV2 = await DslAppRepository.resolveAppById('demo-shell');
      expect(resolvedV2, isNotNull);
      expect(resolvedV2!.version, 2);

      // 绕过 RuleDao 直接改库为 version 5，未清 ruleCacheEpoch 前命中缓存仍返回 2
      await db1.update(
        'hk_rules',
        {'source_json': _sampleDeepAppJson(id: 'demo-shell', version: 5)},
        where: 'id = ?',
        whereArgs: ['demo-shell'],
      );
      final cachedV2 = await DslAppRepository.resolveAppById('demo-shell');
      expect(cachedV2?.version, 2);

      // 清规则缓存后立即看到 version 5，切库后回到 null
      AppDatabase.clearMemoryRuleCache();
      final refreshedV5 = await DslAppRepository.resolveAppById('demo-shell');
      expect(refreshedV5?.version, 5);

      final db2 = await _openTempDb(tempDir, 'db2_app.db');
      extraDbs.add(db2);
      AppDatabase.instance.setDatabaseForTesting(db2);
      expect(await DslAppRepository.resolveAppById('demo-shell'), isNull);
    });

    test('DslHostBridge.loadAppPrefs 与 saveAppPrefs 保持 Epoch 缓存一致', () async {
      expect(await DslHostBridge.loadAppPrefs('yingke'), isEmpty);
      await DslHostBridge.saveAppPrefs('yingke', {'activeSourceId': 'src_1'});
      expect(
        (await DslHostBridge.loadAppPrefs('yingke'))['activeSourceId'],
        'src_1',
      );

      // 绕过 saveAppPrefs 直接改库，命中缓存仍读出 src_1
      await db1.insert(
        'hk_storage',
        {
          'storage_key': DslHostBridge.prefStorageKey('yingke'),
          'storage_value': '{"activeSourceId":"raw"}',
          'update_time': 1,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      expect(
        (await DslHostBridge.loadAppPrefs('yingke'))['activeSourceId'],
        'src_1',
      );

      // 走 saveAppPrefs 写入后缓存实时同步更新
      await DslHostBridge.saveAppPrefs('yingke', {'activeSourceId': 'src_2'});
      expect(
        (await DslHostBridge.loadAppPrefs('yingke'))['activeSourceId'],
        'src_2',
      );
    });

    test('DslSourceProjectionService.loadProjectedSources 缓存源列表并在资源变更后失效', () async {
      await DslResourceSourceStore.upsert(
        const ToolkitResourceEntry(
          id: 'vod_1',
          title: '影视源一',
          kind: 'tvbox_cms',
          domain: 'video',
          baseUrl: 'https://vod1.example/api.php/provide/vod/',
          enabled: true,
        ),
      );

      final p1 = await DslSourceProjectionService.loadProjectedSources(
        'biecuile-shell-template',
        activeSourceId: 'vod_1',
      );
      final vodIds1 = p1.map((e) => e['id']).toList();
      expect(vodIds1, contains('vod_1'));

      // 再次同 Epoch 查询返回一致结果
      final p2 = await DslSourceProjectionService.loadProjectedSources(
        'biecuile-shell-template',
        activeSourceId: 'vod_1',
      );
      expect(p2.map((e) => e['id']).toList(), vodIds1);

      // 新增资源后 changeEpoch / kvMutationEpoch 自增，立即投影出新源
      await DslResourceSourceStore.upsert(
        const ToolkitResourceEntry(
          id: 'vod_2',
          title: '影视源二',
          kind: 'tvbox_cms',
          domain: 'video',
          baseUrl: 'https://vod2.example/api.php/provide/vod/',
          enabled: true,
        ),
      );
      final p3 = await DslSourceProjectionService.loadProjectedSources(
        'biecuile-shell-template',
        activeSourceId: 'vod_2',
      );
      expect(p3.map((e) => e['id']).toList(), containsAll(['vod_1', 'vod_2']));
    });

    test('DslIsolateExecutor 在 skipLocalStateCache 场景下实时执行并跳过失效序列化', () async {
      await DslResourceSourceStore.upsert(
        const ToolkitResourceEntry(
          id: 'live_1',
          title: '直播源一',
          kind: 'live_playlist',
          domain: 'video',
          baseUrl: 'https://live1.example/iptv.m3u',
          enabled: true,
        ),
      );

      final pkg = DeepAppPackage.fromJson({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'biecuile-shell-template', 'name': 'Perf', 'version': 1},
        'pipelines': {
          'loadLive': {
            'cachePolicy': 'network-only',
            'steps': [
              {'op': 'hostQuery', 'target': 'installedRules'},
            ],
          },
        },
        'pages': {
          'home': {
            'title': '首页',
            'root': {'type': 'Container', 'props': {}},
          },
        },
      });

      final executor = DslIsolateExecutor(
        capabilityPolicy: DslCapabilityPolicy(
          prompt: (_, __, ___) async => true,
        ),
      );
      final r1 = await executor.execute(pkg, 'loadLive', const {});
      expect((r1.data as List).length, 1);

      await DslResourceSourceStore.upsert(
        const ToolkitResourceEntry(
          id: 'live_2',
          title: '直播源二',
          kind: 'live_playlist',
          domain: 'video',
          baseUrl: 'https://live2.example/iptv.m3u',
          enabled: true,
        ),
      );
      final r2 = await executor.execute(pkg, 'loadLive', const {});
      expect((r2.data as List).length, 2);
    });

    test('SQLite idx_hk_rules_type 索引、set/getActiveRuleId 与多源辅助 Store Epoch 缓存生效', () async {
      final idxRows = await db1.rawQuery(
        "SELECT name FROM sqlite_master WHERE type = 'index' AND name = 'idx_hk_rules_type'",
      );
      expect(idxRows.map((r) => r['name']).toList(), ['idx_hk_rules_type']);

      await AppDatabase.instance.setActiveRuleId('demo-rule-id');
      expect(await AppDatabase.instance.getActiveRuleId(), 'demo-rule-id');

      await YingkeLiveStateStore.recordSourceLoad('yingke', 'live_a', 12, 'ready');
      final l1 = await YingkeLiveStateStore.load('yingke');
      expect((l1['sources'] as Map)['live_a']['channelCount'], 12);

      // 绕过 save 直接改底层表，验证期间命中 Epoch 缓存
      await db1.insert(
        'hk_storage',
        {
          'storage_key': YingkeLiveStateStore.storageKey('yingke'),
          'storage_value': '{}',
          'update_time': 2,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      expect(
        ((await YingkeLiveStateStore.load('yingke'))['sources'] as Map)['live_a']['channelCount'],
        12,
      );

      await WidgetRepositoryStore.upsertWidget(
        const ForwardWidgetEntry(
          id: 'w1',
          title: '组件一',
          sourceUrl: 'https://w.example/1.js',
          scriptCode: 'module.exports = {};',
        ),
      );
      expect((await WidgetRepositoryStore.loadWidgets()).map((e) => e.id).toList(), ['w1']);

      await TmdbToolkitService.saveConfig(const TmdbConfig(apiKey: 'demo_key_v1'));
      expect((await TmdbToolkitService.loadConfig()).apiKey, 'demo_key_v1');

      // 切换数据库后所有 Epoch 缓存自动失效回空
      final db2 = await _openTempDb(tempDir, 'db2_extra.db');
      extraDbs.add(db2);
      AppDatabase.instance.setDatabaseForTesting(db2);
      expect(((await YingkeLiveStateStore.load('yingke'))['sources'] as Map), isEmpty);
      expect(await WidgetRepositoryStore.loadWidgets(), isEmpty);
      expect((await TmdbToolkitService.loadConfig()).apiKey, isEmpty);
    });
  });
}
