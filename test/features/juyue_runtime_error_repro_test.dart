import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_crypto_bridge.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('方案A（单体聚阅模式）：接口口令不自动拆分生成子规则，全量入库母体且清理历史碎片', () async {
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
    await testDb.execute('''
      CREATE TABLE IF NOT EXISTS hk_rule_cache (
        cache_key TEXT PRIMARY KEY,
        rule_title TEXT,
        content TEXT,
        create_time INTEGER,
        expire_time INTEGER
      )
    ''');

    // 构造离线加密的聚阅子接口测试包
    final testSources = [
      {
        'id': 'source_001',
        'name': '播剧网',
        'type': '影视',
        'host': 'https://boju.tv',
        'code': 'var parse = { "主页": function() { return []; } };',
      },
      {
        'id': 'source_002',
        'name': '听友fm',
        'type': '音频',
        'host': 'https://tingyou.fm',
        'code': 'var parse = { "主页": function() { return []; } };',
      }
    ];
    final testJsonStr = jsonEncode(testSources);
    final encryptedCipher = HikerCryptoBridge.hikerAesEncode('Juyue', testJsonStr);
    final command = '云口令：聚阅接口￥$encryptedCipher￥共2条@import=js:\$.require("hiker://page/import?rule=聚阅");';

    final importService = RuleImportService.instance;

    // 1. 无母体时导入：精准拦截并引导，不创建假中枢，不拆分几十个规则
    final resWithoutMother = await importService.parseAndImport(command);
    expect(resWithoutMother.success, isFalse);
    expect(resWithoutMother.message.contains('此接口依赖母体小程序「聚阅」'), isTrue);
    final emptyRules = await AppDatabase.instance.getAllRules();
    expect(emptyRules.length, 0);

    // 2. 预置单体「聚阅」规则与历史拆分残留的孤儿子规则
    final mother = HikerRule(
      id: HikerRule.generateStableId('聚阅'),
      title: '聚阅',
      author: '原生作者',
      version: '1.0.0',
      group: '常用',
      url: 'hiker://empty',
      colType: 'movie_3',
      findRule: 'js:setResult([{ title: "原生单体聚阅" }]);',
    );
    await AppDatabase.instance.insertOrUpdateRule(mother);

    // 模拟之前拆分残留的碎片孤儿规则
    final orphanRule1 = HikerRule(
      id: HikerRule.generateStableId('聚阅 · 播剧网'),
      title: '聚阅 · 播剧网',
      author: '聚阅模板',
      group: '聚阅',
      url: 'hiker://empty',
    );
    final orphanRule2 = HikerRule(
      id: HikerRule.generateStableId('聚阅 · 听友fm'),
      title: '聚阅 · 听友fm',
      author: '聚阅模板',
      group: '聚阅',
      url: 'hiker://empty',
    );
    await AppDatabase.instance.insertOrUpdateRule(orphanRule1);
    await AppDatabase.instance.insertOrUpdateRule(orphanRule2);

    final beforeImportRules = await AppDatabase.instance.getAllRules();
    expect(beforeImportRules.length, 3);

    // 3. 方案A：导入接口口令，全量入库单体母体，清理历史孤儿碎片，且绝不拆分生成子规则
    final resWithMother = await importService.parseAndImport(command);
    expect(resWithMother.success, isTrue);
    expect(resWithMother.message.contains('成功导入'), isTrue);
    expect(resWithMother.message.contains('单体「聚阅」'), isTrue);

    // 验证规则库：碎片孤儿规则被自动清理，规则总数严格维持为 1（仅母体「聚阅」）
    final afterImportRules = await AppDatabase.instance.getAllRules();
    expect(afterImportRules.length, 1);
    expect(afterImportRules.first.title, '聚阅');

    // 验证母体聚阅的 jkdatalist 存储已写入全部站源
    final jkdatalistStr = await AppDatabase.instance.getVar('storage0:my:聚阅:jkdatalist');
    expect(jkdatalistStr, isNotNull);
    final jkdatalist = jsonDecode(jkdatalistStr!) as List;
    expect(jkdatalist.length, 2);
    expect(jkdatalist.any((s) => s['name'] == '播剧网'), isTrue);
    expect(jkdatalist.any((s) => s['name'] == '听友fm'), isTrue);

    await testDb.close();
    AppDatabase.instance.setDatabaseForTesting(null);
  });
}
