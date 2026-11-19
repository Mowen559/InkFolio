import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('AppDatabase 并发高频读写与 SWR 快照落库互斥测试 (消除 SQLITE_MISUSE 21)', () async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 8,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE hk_storage (
              storage_key TEXT PRIMARY KEY,
              storage_value TEXT,
              update_time INTEGER
            )
          ''');
          await db.execute('''
            CREATE TABLE hk_rule_cache (
              cache_key TEXT PRIMARY KEY,
              rule_title TEXT NOT NULL,
              items_json TEXT NOT NULL,
              updated_at INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE hk_rule_sources (
              id TEXT PRIMARY KEY,
              name TEXT NOT NULL,
              url TEXT NOT NULL,
              description TEXT,
              is_active INTEGER DEFAULT 0,
              created_at INTEGER
            )
          ''');
        },
      ),
    );

    AppDatabase.instance.setDatabaseForTesting(db);

    // 模拟类似《云盘君.简》的 50 次高频 putVar 与 saveRuleCache 同时爆发
    final futures = <Future>[];
    for (int i = 0; i < 50; i++) {
      futures.add(AppDatabase.instance.putVar('test_key_$i', 'val_$i'));
      futures.add(AppDatabase.instance.getVar('test_key_$i'));
      if (i % 5 == 0) {
        futures.add(AppDatabase.instance.saveRuleCache(
          'cache_key_$i',
          '云盘君.简',
          jsonEncode([{'title': 'item_$i'}]),
        ));
      }
    }

    // 全部并行并发执行，验证锁机制彻底消除 SQLITE_MISUSE (21)
    await Future.wait(futures);

    final cache = await AppDatabase.instance.getRuleCache('cache_key_0');
    expect(cache, isNotNull);
    expect(cache!['rule_title'], equals('云盘君.简'));

    final v49 = await AppDatabase.instance.getVar('test_key_49');
    expect(v49, equals('val_49'));

    await db.close();
  });
}
