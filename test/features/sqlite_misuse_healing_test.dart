import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('SQLite 底层句柄失效与断线自愈重连机制测试', () {
    test('1. 验证常规写入与读取正常', () async {
      await AppDatabase.instance.putVar('test_key_1', 'val_1');
      final read = await AppDatabase.instance.getVar('test_key_1');
      expect(read, equals('val_1'));
    });

    test('2. 验证当底层数据库连接被外部意外关闭时，runWithDb 自动触发自愈重连并成功完成后续操作', () async {
      // 准备一条测试数据
      await AppDatabase.instance.putVar('self_healing_key', 'healthy_value');

      // 模拟外部意外导致底层连接被关闭/损坏
      final db = await AppDatabase.instance.database;
      await db.close();

      // 在旧连接已关闭的情况下直接发起操作，系统应在捕获异常后自动自愈重连并成功返回
      final val = await AppDatabase.instance.getVar('self_healing_key');
      expect(val, equals('healthy_value'), reason: '自愈机制应自动重连数据库并无缝返回正确数据');

      // 再次写入并读取，验证后续操作 100% 恢复常态
      await AppDatabase.instance.putVar('self_healing_key', 'updated_value');
      final val2 = await AppDatabase.instance.getVar('self_healing_key');
      expect(val2, equals('updated_value'));
    });

    test('3. 验证规则增删改查在连接自愈机制下的健壮性', () async {
      final sampleRule = HikerRule(
        id: 'heal_rule_1',
        title: '自愈测试小程序',
        author: 'AutoHeal',
        version: '1.0',
        url: 'hiker://empty##heal',
        colType: 'movie_3',
      );

      // 模拟连接损坏
      final db = await AppDatabase.instance.database;
      await db.close();

      // 插入规则，应自动自愈重连落库
      final rowCount = await AppDatabase.instance.insertOrUpdateRule(sampleRule);
      expect(rowCount, greaterThan(0));

      final fetched = await AppDatabase.instance.getRuleByTitle('自愈测试小程序');
      expect(fetched, isNotNull);
      expect(fetched!.title, equals('自愈测试小程序'));

      // 再次意外关闭
      final db2 = await AppDatabase.instance.database;
      await db2.close();

      // 查询全部规则，应自动自愈返回
      final allRules = await AppDatabase.instance.getAllRules();
      expect(allRules.any((r) => r.title == '自愈测试小程序'), isTrue);

      // 清理测试数据
      await AppDatabase.instance.deleteRule('heal_rule_1');
    });
  });
}
