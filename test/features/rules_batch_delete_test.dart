import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('小程序批量删除与分组级彻底物理删除测试套件', () {
    late AppDatabase appDb;

    setUp(() async {
      AppDatabase.clearMemoryRuleCache();
      appDb = AppDatabase.instance;
      final db = await appDb.database;
      await db.delete('hk_rules');
      await db.delete('hk_sync_tombstones');
    });

    test('1. deleteRules 极速批量删除多个规则并清理内存缓存', () async {
      // 写入 5 个测试规则
      final rules = List.generate(
        5,
        (i) => HikerRule(
          id: 'test_rule_$i',
          title: '测试规则_$i',
          author: '作者',
          version: '1.0',
          group: '聚阅',
          url: 'hiker://empty',
        ),
      );

      for (final r in rules) {
        await appDb.insertOrUpdateRule(r);
      }

      final beforeCount = (await appDb.getAllRules()).length;
      expect(beforeCount, 5);

      // 批量删除前 3 个
      final deleted = await appDb.deleteRules(['test_rule_0', 'test_rule_1', 'test_rule_2']);
      expect(deleted, 3);

      final remaining = await appDb.getAllRules();
      expect(remaining.length, 2);
      expect(remaining.map((r) => r.id).toSet(), equals({'test_rule_3', 'test_rule_4'}));
    });

    test('2. deleteCustomRuleGroup 支持 deleteRules: true 彻底清空组内所有小程序', () async {
      await appDb.addCustomRuleGroup('聚阅');

      // 写入属于聚阅分组的 4 个规则
      for (int i = 0; i < 4; i++) {
        await appDb.insertOrUpdateRule(
          HikerRule(
            id: 'juyue_rule_$i',
            title: '聚阅 · 源$i',
            group: '聚阅',
            url: 'hiker://empty',
          ),
        );
      }

      // 另外写入一个默认分组规则
      await appDb.insertOrUpdateRule(
        HikerRule(
          id: 'other_rule',
          title: '其他规则',
          group: '默认',
          url: 'hiker://empty',
        ),
      );

      expect((await appDb.getAllRules()).length, 5);

      // 删除聚阅分组，并指定 deleteRules: true
      final success = await appDb.deleteCustomRuleGroup('聚阅', deleteRules: true);
      expect(success, isTrue);

      final after = await appDb.getAllRules();
      expect(after.length, 1);
      expect(after.first.id, 'other_rule');
    });

    test('3. deleteRule 单条删除支持按 ID 与标题兜底删除，并正确记录 tombstone 墓碑', () async {
      await appDb.insertOrUpdateRule(
        HikerRule(
          id: 'single_test_id',
          title: '单条测试规则',
          url: 'hiker://empty',
        ),
      );

      final rulesBefore = await appDb.getAllRules();
      expect(rulesBefore.any((r) => r.id == 'single_test_id'), isTrue);

      // 执行单条删除
      final deleted = await appDb.deleteRule('single_test_id');
      expect(deleted, 1);

      final rulesAfter = await appDb.getAllRules();
      expect(rulesAfter.any((r) => r.id == 'single_test_id'), isFalse);

      // 验证 tombstone 墓碑是否写入
      final db = await appDb.database;
      final tombstones = await db.query(
        'hk_sync_tombstones',
        where: 'table_name = ? AND entity_id = ?',
        whereArgs: ['hk_rules', 'single_test_id'],
      );
      expect(tombstones.isNotEmpty, isTrue);
      expect(tombstones.first['entity_title'], '单条测试规则');
    });

    test('4. deleteRule 支持按 title 容错兜底删除', () async {
      await appDb.insertOrUpdateRule(
        HikerRule(
          id: 'rule_with_diff_id',
          title: '按标题兜底删除的目标规则',
          url: 'hiker://empty',
        ),
      );

      expect((await appDb.getAllRules()).any((r) => r.title == '按标题兜底删除的目标规则'), isTrue);

      // 传入 title 进行删除
      final deleted = await appDb.deleteRule('按标题兜底删除的目标规则');
      expect(deleted, 1);

      expect((await appDb.getAllRules()).any((r) => r.title == '按标题兜底删除的目标规则'), isFalse);
    });
  });
}
