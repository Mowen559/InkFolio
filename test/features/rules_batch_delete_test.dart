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
  });
}
