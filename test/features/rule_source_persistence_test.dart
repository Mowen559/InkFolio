import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/domain/models/rule_source.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('RuleSource 领域模型与序列化测试', () {
    test('RuleSource toMap and fromMap conversion', () {
      final source = RuleSource(
        id: 'source_1',
        name: '官方生态规则库',
        url: 'https://github.com/cloudcache23/rules',
        description: '官方维护的社区规则源',
        isActive: true,
        createdAt: 1700000000000,
      );

      final map = source.toMap();
      expect(map['id'], equals('source_1'));
      expect(map['name'], equals('官方生态规则库'));
      expect(map['is_active'], equals(1));

      final restored = RuleSource.fromMap(map);
      expect(restored.id, equals(source.id));
      expect(restored.name, equals(source.name));
      expect(restored.url, equals(source.url));
      expect(restored.isActive, isTrue);
      expect(restored.createdAt, equals(1700000000000));
    });
  });

  group('AppDatabase hk_rule_sources 内存数据库持久化测试', () {
    late Database db;
    final appDb = AppDatabase.instance;

    setUp(() async {
      db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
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
      appDb.setDatabaseForTesting(db);
    });

    tearDown(() async {
      await db.close();
      appDb.setDatabaseForTesting(null);
    });

    test('默认初始状态下规则源列表为空 (纯白盒中立零内置)', () async {
      final list = await appDb.getRuleSources();
      expect(list, isEmpty);
      final active = await appDb.getActiveRuleSource();
      expect(active, isNull);
    });

    test('添加、激活切换与查询规则仓库持久化', () async {
      final s1 = RuleSource(
        id: 's1',
        name: '源 1',
        url: 'https://source1.com/index.json',
        isActive: true,
        createdAt: 1000,
      );
      final s2 = RuleSource(
        id: 's2',
        name: '源 2',
        url: 'https://source2.com/index.json',
        isActive: false,
        createdAt: 2000,
      );

      await appDb.addRuleSource(s1);
      await appDb.addRuleSource(s2);

      var list = await appDb.getRuleSources();
      expect(list.length, equals(2));
      var active = await appDb.getActiveRuleSource();
      expect(active?.id, equals('s1'));

      // 切换激活源为 s2
      await appDb.setActiveRuleSource('s2');
      active = await appDb.getActiveRuleSource();
      expect(active?.id, equals('s2'));

      // 删除 s1
      await appDb.deleteRuleSource('s1');
      list = await appDb.getRuleSources();
      expect(list.length, equals(1));
      expect(list.first.id, equals('s2'));
    });
  });
}
