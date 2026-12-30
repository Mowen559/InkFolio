import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_warm_pool.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('删除规则时清理规则作用域变量与内存/暖池状态', () {
    late Directory tempDir;
    late Database testDb;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('dc_rule_delete_cleanup_');
      testDb = await databaseFactoryFfi.openDatabase(
        p.join(tempDir.path, 'cleanup_test.db'),
        options: OpenDatabaseOptions(
          version: 9,
          singleInstance: false,
          onCreate: DatabaseSchemaMigrator.createDB,
          onOpen: DatabaseSchemaMigrator.onOpen,
        ),
      );
      AppDatabase.instance.setDatabaseForTesting(testDb);
      HikerStorageBridge.clearMemoryCache();
      HikerIsolateWarmPool.instance.clear();
    });

    tearDown(() async {
      HikerStorageBridge.clearMemoryCache();
      HikerIsolateWarmPool.instance.clear();
      AppDatabase.instance.setDatabaseForTesting(null);
      await testDb.close();
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    });

    test('deleteRule 清理 avtoday@url 等作用域变量、内存与 config，保留其他规则变量', () async {
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(id: 'r_avtoday', title: 'avtoday', url: 'hiker://empty##https://avtoday.io/##fypage'),
      );
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(id: 'r_other', title: 'other_rule', url: 'https://other.example'),
      );
      await AppDatabase.instance.putVar('avtoday@url', 'https://avtoday.io/search?s=test');
      await AppDatabase.instance.putVar('avtoday@page', '3');
      await AppDatabase.instance.putVar('my:avtoday:state', 'v1');
      await AppDatabase.instance.putVar('storage0:my:avtoday:state', 'v2');
      await AppDatabase.instance.putVar('__rule_config__:avtoday', '{"host":"https://avtoday.io"}');
      await AppDatabase.instance.putVar('__subrules__:avtoday', '["sub"]');
      await AppDatabase.instance.putVar('other_rule@url', 'https://other.example/home');
      HikerStorageBridge.updateVarMemoryCache('url', 'https://avtoday.io/search?s=test', 'avtoday');
      HikerStorageBridge.updateVarMemoryCache('url', 'https://other.example/home', 'other_rule');

      final deleted = await AppDatabase.instance.deleteRule('r_avtoday');
      expect(deleted, 1);

      expect(await AppDatabase.instance.getVar('avtoday@url'), isNull);
      expect(await AppDatabase.instance.getVar('avtoday@page'), isNull);
      expect(await AppDatabase.instance.getVar('my:avtoday:state'), isNull);
      expect(await AppDatabase.instance.getVar('storage0:my:avtoday:state'), isNull);
      expect(await AppDatabase.instance.getVar('__rule_config__:avtoday'), isNull);
      expect(await AppDatabase.instance.getVar('__subrules__:avtoday'), isNull);
      expect(HikerStorageBridge.getMyVar('url', 'MISSING', 'avtoday'), 'MISSING');
      expect(HikerStorageBridge.scopedSnapshot('avtoday').containsKey('avtoday@url'), isFalse);

      // 不同规则的同名键不受影响
      expect(await AppDatabase.instance.getVar('other_rule@url'), 'https://other.example/home');
      expect(HikerStorageBridge.getMyVar('url', '', 'other_rule'), 'https://other.example/home');
    });

    test('deleteRules 批量删除同样清理各规则作用域变量与内存缓存', () async {
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(id: 'r_batch_1', title: 'batch_one', url: 'https://one.example'),
      );
      await AppDatabase.instance.insertOrUpdateRule(
        HikerRule(id: 'r_batch_2', title: 'batch_two', url: 'https://two.example'),
      );
      await AppDatabase.instance.putVar('batch_one@url', 'https://one.example/search?q=1');
      await AppDatabase.instance.putVar('batch_two@url', 'https://two.example/search?q=2');
      HikerStorageBridge.updateVarMemoryCache('url', 'https://one.example/search?q=1', 'batch_one');
      HikerStorageBridge.updateVarMemoryCache('url', 'https://two.example/search?q=2', 'batch_two');

      final deleted = await AppDatabase.instance.deleteRules(['r_batch_1', 'r_batch_2']);
      expect(deleted, 2);
      expect(await AppDatabase.instance.getVar('batch_one@url'), isNull);
      expect(await AppDatabase.instance.getVar('batch_two@url'), isNull);
      expect(HikerStorageBridge.getMyVar('url', 'MISSING', 'batch_one'), 'MISSING');
      expect(HikerStorageBridge.getMyVar('url', 'MISSING', 'batch_two'), 'MISSING');
    });
  });
}
