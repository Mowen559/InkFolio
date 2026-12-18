import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/database/rule_dao.dart';
import 'package:deepcloud_mobile/core/database/rule_dao_resilient_loader.dart';
import 'package:deepcloud_mobile/core/database/sync_tombstone_helper.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/core/sync/sync_manager.dart';
import 'package:deepcloud_mobile/core/sync/sync_models.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('RuleDao 容错加载、CursorWindow 分块恢复与墓碑防套娃测试', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      HttpOverrides.global = null;
      RuleDao.testQueryAllRules = null;
      RuleDao.testReadWholeRowById = null;
      tempDir = await Directory.systemTemp.createTemp('rule_resilience_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'resilience.db'),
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
      RuleDao.testQueryAllRules = null;
      RuleDao.testReadWholeRowById = null;
      await SyncManager.instance.clearLocalWebDavConfig();
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    test('1. 单行坏数据绝不拖垮 getAllRules，正常规则全部保留并生成跳过告警', () async {
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(id: 'good_1', title: '正常影视', url: 'https://good.example', findRule: 'js:setResult([])'),
      );

      RuleDao.testQueryAllRules = (db) async {
        final rows = await db.query('hk_rules', orderBy: 'create_time DESC');
        return [
          {'id': '', 'title': ''}, // 空白毒丸行
          ...rows,
        ];
      };

      final rules = await AppDatabase.instance.getAllRules();
      expect(rules.length, 1);
      expect(rules.first.title, '正常影视');
      expect(AppDatabase.lastRuleLoadWarning, isNotNull);
    });

    test('2. 遇到小写 Cursor window 异常及单行超限 Row too big 时，通过 substr 分块完整恢复含 Emoji/CJK 的大规则', () async {
      final largeScript = List.generate(25000, (i) => '🎬影视片段🔥_${i}_测试脚本').join(';');
      expect(largeScript.length, greaterThan(350000));
      final bigRule = HikerRule(
        id: 'big_rule_1',
        title: '超大型聚合规则🔥',
        url: 'hiker://empty',
        findRule: largeScript,
        pages: jsonEncode([
          {'name': '精选🔥', 'path': 'pick', 'rule': largeScript},
        ]),
        sourceJson: jsonEncode({'title': '超大型聚合规则🔥', 'pages_len': largeScript.length}),
      );
      final smallRule = HikerRule(id: 'small_1', title: '轻量规则', url: 'hiker://empty');

      await AppDatabase.instance.insertOrUpdateRule(smallRule);
      await AppDatabase.instance.insertOrUpdateRule(bigRule);

      // 模拟 Android 抛出小写 "Cursor window allocation..." 与单行 "Row too big to fit into CursorWindow"
      RuleDao.testQueryAllRules = (_) async =>
          throw Exception('DatabaseException(Cursor window allocation of 2048 kb failed)');
      RuleDao.testReadWholeRowById = (db, id) async {
        if (id == bigRule.id) {
          throw Exception('SQLiteBlobTooBigException: Row too big to fit into CursorWindow');
        }
        final rows = await db.query('hk_rules', where: 'id = ?', whereArgs: [id], limit: 1);
        return rows.isNotEmpty ? HikerRule.fromMap(rows.first) : null;
      };

      final loaded = await AppDatabase.instance.getAllRules();
      expect(loaded.map((r) => r.title).toSet(), {'超大型聚合规则🔥', '轻量规则'});

      final recoveredBig = loaded.firstWhere((r) => r.id == bigRule.id);
      expect(recoveredBig.findRule, largeScript);
      expect(recoveredBig.pages, bigRule.pages);
      expect(recoveredBig.sourceJson, bigRule.sourceJson);

      final directById = await AppDatabase.instance.getRuleById(bigRule.id);
      expect(directById, isNotNull);
      expect(directById!.findRule, largeScript);
    });

    test('3. HikerRule.fromMap 遇到损坏 source_json（非合法 JSON 或异常编码）时不抛异常', () {
      final rule = HikerRule.fromMap({
        'id': 'damaged_src',
        'title': '兼容规则',
        'url': 'hiker://empty',
        'source_json': '{not-valid-json',
        'pages': '[{"name":"首页","path":"h","rule":"js:1"}]',
      });
      expect(rule.title, '兼容规则');
      expect(rule.id, 'damaged_src');
      expect(RuleDaoResilientLoader.isCursorWindowOrTooBigError('Cursor window allocation failed'), isTrue);
    });

    test('4. SyncTombstoneHelper 优先提取 entity_id 并清洗嵌套前缀，多次快照重放不膨胀', () async {
      final now = DateTime.now().millisecondsSinceEpoch;
      await AppDatabase.instance.insertOrUpdateRule(HikerRule(id: 'video:4k-author', title: '影探4K', url: 'https://4k.example'));
      await testDb.update('hk_rules', {'updated_at': now - 50000, 'create_time': now - 50000}, where: 'id = ?', whereArgs: ['video:4k-author']);

      // 注入历史遗留的嵌套脏墓碑
      await testDb.insert('hk_sync_tombstones', {
        'id': 'hk_rules_hk_rules_video:4k-author_1795932487378_1795967024051',
        'table_name': 'hk_rules',
        'entity_id': 'hk_rules_video:4k-author_1795932487378',
        'entity_title': '影探4K',
        'deleted_at': now - 1000,
        'device_id': 'dev_a',
      });

      expect(SyncTombstoneHelper.normalizeEntityId('hk_rules', 'hk_rules_hk_rules_video:4k-author_1795932487378_1795967024051'), 'video:4k-author');
      final exported1 = await AppDatabase.instance.exportAllTombstones();
      expect(exported1.length, 1);
      expect(exported1.first['entity_id'], 'video:4k-author');

      await AppDatabase.instance.applySnapshotTombstones(exported1);
      await AppDatabase.instance.applySnapshotTombstones(exported1);

      final rows = await testDb.query('hk_sync_tombstones', where: "entity_title = '影探4K'");
      // 不再按每次时间戳套娃新增重复行
      expect(rows.any((r) => (r['entity_id']?.toString() ?? '') == 'video:4k-author'), isTrue);
      expect(rows.where((r) => (r['entity_id']?.toString() ?? '') == 'video:4k-author').length, 1);
      expect(await AppDatabase.instance.getRuleByTitle('影探4K'), isNull);
    });

    test('5. SyncManager.pullFromWebDav 合并规则后通知 RuleImportService.changeNotifier', () async {
      var notifyCount = 0;
      void listener() => notifyCount++;
      RuleImportService.changeNotifier.addListener(listener);

      final snapshot = {
        'exported_at': DateTime.now().millisecondsSinceEpoch,
        'rules': [
          HikerRule(id: 'cloud_r1', title: '云端规则1', url: 'https://cloud.example').toMap()
            ..['updated_at'] = DateTime.now().millisecondsSinceEpoch,
        ],
        'rule_sources': const [],
        'favorites': const [],
        'history': const [],
        'storage': const [],
        'tombstones': const [],
      };

      final server = await HttpServer.bind('127.0.0.1', 0);
      final sub = server.listen((req) async {
        if (req.uri.path.endsWith('deepcloud_sync_latest.json')) {
          req.response.statusCode = 200;
          req.response.write(jsonEncode(snapshot));
        } else if (req.method == 'PROPFIND') {
          req.response.statusCode = 207;
          req.response.write('<?xml version="1.0" encoding="utf-8"?><D:multistatus xmlns:D="DAV:"/>');
        } else {
          req.response.statusCode = 404;
        }
        await req.response.close();
      });

      try {
        await SyncManager.instance.saveWebDavConfig(
          WebDavConfig(url: 'http://127.0.0.1:${server.port}/dav', username: 'u', password: 'p', remoteDir: '/deepcloud'),
          syncToCloud: false,
        );
        final res = await SyncManager.instance.pullFromWebDav(forceFull: true, includeHikerIngest: false);
        expect(res.success, isTrue);
        expect(notifyCount, greaterThanOrEqualTo(1));
        expect(await AppDatabase.instance.getRuleByTitle('云端规则1'), isNotNull);
      } finally {
        RuleImportService.changeNotifier.removeListener(listener);
        await sub.cancel();
        await server.close(force: true);
      }
    });

    test('6. RuleDaoResilientLoader.queryRulesBatched 对多条中等体量规则分批提取且不丢字段', () async {
      for (var i = 1; i <= 6; i++) {
        await AppDatabase.instance.insertOrUpdateRule(
          HikerRule(
            id: 'batch_rule_$i',
            title: '分批规则$i',
            url: 'https://batch$i.example',
            findRule: 'js:${'A' * 30000}',
          ),
        );
      }

      final rows = await RuleDaoResilientLoader.queryRulesBatched(
        testDb,
        where: "id LIKE 'batch_rule_%'",
        orderBy: 'id ASC',
        maxBatchBytes: 65000,
      );
      expect(rows.length, 6);
      expect(rows.map((r) => r['id']).toList(), [
        'batch_rule_1',
        'batch_rule_2',
        'batch_rule_3',
        'batch_rule_4',
        'batch_rule_5',
        'batch_rule_6',
      ]);
      expect((rows.first['find_rule'] as String).length, 30003);
    });
  });
}
