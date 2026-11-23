import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('真实复现并捕获解耦规则在 HikerJsEngine QuickJS 中的报错', () async {
    final testDb = await databaseFactory.openDatabase(inMemoryDatabasePath);
    AppDatabase.instance.setDatabaseForTesting(testDb);

    await testDb.execute('''
      CREATE TABLE IF NOT EXISTS hk_rules (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL UNIQUE,
        author TEXT,
        version TEXT,
        url TEXT,
        col_type TEXT,
        type TEXT,
        class_name TEXT,
        class_url TEXT,
        find_rule TEXT,
        search_url TEXT,
        search_find TEXT,
        detail_find_rule TEXT,
        sdetail_find_rule TEXT,
        preRule TEXT,
        pages TEXT,
        icon TEXT,
        rule_group TEXT DEFAULT '默认',
        ua TEXT,
        source_json TEXT,
        create_time INTEGER
      )
    ''');
    await testDb.execute('''
      CREATE TABLE IF NOT EXISTS hk_storage (
        storage_key TEXT PRIMARY KEY,
        storage_value TEXT,
        update_time INTEGER
      )
    ''');

    const command = '云口令：聚阅接口￥XdfGQdw+1AZe6ajgwIxRJVbuFMpv2A9jf8lDxT8Vl+vor1EXpBBJ+RPJxM3wHQ/9￥共47条(云6)@import=js:\\\$.require("hiker://page/import?rule=聚阅");';
    final importService = RuleImportService.instance;
    final res = await importService.parseAndImport(command);
    print('Import result: success=${res.success}, msg=${res.message}');

    final allRules = await AppDatabase.instance.getAllRules();
    print('Total rules in DB: ${allRules.length}');
    for (final r in allRules.take(5)) {
      print('  Rule in DB: [${r.group}] ${r.title} colType=${r.colType}');
    }

    // 挑选其中一个规则（例如播剧网或剧下饭）在真实的 HikerJsEngine 中跑首页
    final targetRule = allRules.firstWhere((r) => r.title.contains('播剧网') || r.title.contains('剧下饭'));
    print('\nTesting runtime execution of rule: ${targetRule.title}');
    print('Rule find_rule length: ${targetRule.findRule?.length}');

    final engine = HikerJsEngine(rule: targetRule);
    await engine.initSandbox(currentUrl: targetRule.url);

    try {
      print('\n--- Evaluating find_rule ---');
      final result = await engine.executeCode(targetRule.findRule!);
      print('executeCode returned: $result');
    } catch (e, stack) {
      print('CRASH during find_rule execution: $e');
      print(stack);
    } finally {
      engine.dispose();
    }

    await testDb.close();
    AppDatabase.instance.setDatabaseForTesting(null);
  });
}
