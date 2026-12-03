import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  tearDown(() {
    AppDatabase.instance.setDatabaseForTesting(null);
  });

  test('未初始化数据库时调用 checkpointWal 不应触发冷建库', () async {
    AppDatabase.instance.setDatabaseForTesting(null);
    expect(AppDatabase.isInitialized, isFalse);
    await AppDatabase.instance.checkpointWal(truncate: true);
    expect(AppDatabase.isInitialized, isFalse);
  });

  test('内存库批量导入与 checkpointWal 应安全降级不抛异常', () async {
    final memDb = await openDatabase(
      inMemoryDatabasePath,
      version: 9,
      onCreate: DatabaseSchemaMigrator.createDB,
      onOpen: DatabaseSchemaMigrator.onOpen,
    );
    AppDatabase.instance.setDatabaseForTesting(memDb);

    final rules = List.generate(
      5,
      (i) => HikerRule(
        id: 'mem_rule_$i',
        title: '内存规则_$i',
        author: 'Tester',
        version: '1',
        url: 'https://example.com/$i',
        colType: 'movie_1',
      ),
    );
    final inserted = await AppDatabase.instance.insertOrUpdateRulesBatch(rules);
    expect(inserted, 5);
    await AppDatabase.instance.checkpointWal(truncate: true);

    final loaded = await AppDatabase.instance.getAllRules();
    expect(loaded.length, 5);
    await memDb.close();
  });

  test('真实文件库 WAL 写入经 checkpointWal(truncate: true) 后即使移除 -wal 数据仍完整保留', () async {
    final tempDir = await Directory.systemTemp.createTemp('dc_wal_durability_');
    final dbPath = p.join(tempDir.path, 'deepcloud_test.db');
    Database? fileDb;
    try {
      fileDb = await openDatabase(
        dbPath,
        version: 9,
        onCreate: DatabaseSchemaMigrator.createDB,
        onOpen: DatabaseSchemaMigrator.onOpen,
      );
      AppDatabase.instance.setDatabaseForTesting(fileDb);

      final rules = List.generate(
        10,
        (i) => HikerRule(
          id: 'wal_rule_$i',
          title: 'WAL持久化规则_$i',
          author: 'Tester',
          version: '1',
          url: 'https://example.com/wal/$i',
          colType: 'movie_1',
        ),
      );
      await AppDatabase.instance.insertOrUpdateRulesBatch(rules);
      await AppDatabase.instance.checkpointWal(truncate: true);

      await fileDb.close();
      fileDb = null;
      AppDatabase.instance.setDatabaseForTesting(null);

      // 模拟极端情况下仅主 .db 文件留存（-wal/-shm 被外部清理或未备份）
      final walFile = File('$dbPath-wal');
      final shmFile = File('$dbPath-shm');
      if (walFile.existsSync()) walFile.deleteSync();
      if (shmFile.existsSync()) shmFile.deleteSync();

      final reopened = await openDatabase(
        dbPath,
        version: 9,
        onCreate: DatabaseSchemaMigrator.createDB,
        onOpen: DatabaseSchemaMigrator.onOpen,
      );
      AppDatabase.instance.setDatabaseForTesting(reopened);
      final restored = await AppDatabase.instance.getAllRules();
      expect(restored.length, 10);
      await reopened.close();
    } finally {
      if (fileDb != null && fileDb.isOpen) {
        await fileDb.close();
      }
      AppDatabase.instance.setDatabaseForTesting(null);
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    }
  });
}
