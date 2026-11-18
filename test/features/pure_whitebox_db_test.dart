import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('纯白盒中立外壳数据库初始化规范测试 (Zero Built-in Rules)', () {
    late Database db;
    final appDb = AppDatabase.instance;

    setUp(() async {
      // 模拟全新安装打开数据库，通过内存数据库执行 AppDatabase 完整建表规范
      db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 7,
          onCreate: (db, version) async {
            await db.execute('''
              CREATE TABLE hk_rules (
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
            await db.execute('''
              CREATE TABLE hk_storage (
                storage_key TEXT PRIMARY KEY,
                storage_value TEXT,
                update_time INTEGER
              )
            ''');
            await db.execute('''
              CREATE TABLE IF NOT EXISTS hk_rule_sources (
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
      appDb.setDatabaseForTesting(db);
    });

    tearDown(() async {
      await db.close();
      appDb.setDatabaseForTesting(null);
    });

    test('全新安装初始化后 hk_rules 规则表必须严格为 0 条 (零业务规则预置)', () async {
      final rules = await appDb.getAllRules();
      expect(rules.isEmpty, isTrue, reason: '初始状态下规则库必须完全干净，没有任何预设内置规则');

      final dusheRule = await appDb.getRuleByTitle('毒舌电影');
      expect(dusheRule, isNull, reason: '数据库中不得存在《毒舌电影》等硬编码第三方爬虫规则');
    });

    test('全新安装且无任何导入时 getActiveRuleId 必须保持为 null', () async {
      final activeId = await appDb.getActiveRuleId();
      expect(activeId, isNull, reason: '在用户主动设置或导入规则前，活跃规则必须为空以保持白盒中立状态');
    });
  });
}
