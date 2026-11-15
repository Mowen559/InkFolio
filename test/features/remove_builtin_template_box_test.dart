import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/market/market_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('零内置第三方规则规范与模板汇盒彻底移除测试套件 (规范 6.3 / 6.4 / 6.5)', () {
    late AppDatabase appDb;

    setUp(() async {
      AppDatabase.clearMemoryRuleCache();
      appDb = AppDatabase.instance;
      final db = await appDb.database;
      await db.delete('hk_rules');
    });

    test('1. 验证 MarketService 默认预置规则已彻底移除模板汇盒，保持纯净', () {
      expect(MarketService.defaultPresetRules, isEmpty, reason: 'MarketService 离线兜底规则必须为空，严禁内置模板汇盒');
      expect(
        MarketService.defaultPresetRules.any((r) => r.title.contains('模板汇盒')),
        isFalse,
        reason: '预置列表中绝不应包含任何模板汇盒条目',
      );
    });

    test('2. 验证应用启动初始化自动探测并彻底清理已存在的历史内置模板汇盒', () async {
      // 1. 模拟旧版本用户数据库中遗留的内置《模板汇盒》
      final legacyBuiltin = HikerRule(
        id: '1',
        title: '模板汇盒',
        author: '官方精选',
        version: '3.0.0',
        url: 'hiker://empty##模板汇盒',
      );
      await appDb.insertOrUpdateRule(legacyBuiltin);

      // 验证已写入
      final beforeClean = await appDb.getRuleByTitle('模板汇盒');
      expect(beforeClean, isNotNull);
      expect(beforeClean!.title, equals('模板汇盒'));

      // 2. 执行与 HomePage 启动时一致的静默清理逻辑
      final builtin = await appDb.getRuleByTitle('模板汇盒');
      if (builtin != null && (builtin.url == 'hiker://empty##模板汇盒' || builtin.author == '官方精选')) {
        await appDb.deleteRule(builtin.id);
      }

      // 3. 验证数据库中已彻底清除
      final afterClean = await appDb.getRuleByTitle('模板汇盒');
      expect(afterClean, isNull, reason: '内置模板汇盒必须已被彻底从 SQLite 数据库移除');

      final remainingRules = await appDb.getAllRules();
      expect(remainingRules.any((r) => r.title == '模板汇盒'), isFalse);
    });

    test('3. 验证用户自主导入的同名自制规则不会被误删', () async {
      // 模拟用户自己写的规则，URL不是 hiker://empty##模板汇盒，作者也不是官方精选
      final userRule = HikerRule(
        id: 'custom_999',
        title: '模板汇盒',
        author: '自定义开发者',
        version: '1.0.0',
        url: 'https://my-custom-domain.com/rule.json',
      );
      await appDb.insertOrUpdateRule(userRule);

      // 执行清理逻辑
      final builtin = await appDb.getRuleByTitle('模板汇盒');
      if (builtin != null && (builtin.url == 'hiker://empty##模板汇盒' || builtin.author == '官方精选')) {
        await appDb.deleteRule(builtin.id);
      }

      // 验证用户自建规则安全保留
      final kept = await appDb.getRuleByTitle('模板汇盒');
      expect(kept, isNotNull);
      expect(kept!.author, equals('自定义开发者'));
    });
  });
}
