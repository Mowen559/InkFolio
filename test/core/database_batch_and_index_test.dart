import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/database/rule_batch_upsert_helper.dart';
import 'package:deepcloud_mobile/core/database/rule_dao_resilient_loader.dart';
import 'package:deepcloud_mobile/core/database/sync_rule_payload_optimizer.dart';
import 'package:deepcloud_mobile/core/database/sync_tombstone_helper.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('二级索引创建、单事务批量导入与轻量列墓碑同步验证', () async {
    final db = await openDatabase(
      inMemoryDatabasePath,
      version: 9,
      onCreate: DatabaseSchemaMigrator.createDB,
      onOpen: DatabaseSchemaMigrator.onOpen,
    );

    final indexRows = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_hk_%'",
    );
    final indexNames = indexRows.map((r) => r['name']?.toString()).toSet();
    expect(indexNames, containsAll([
      'idx_hk_rules_create_time',
      'idx_hk_rules_group',
      'idx_hk_rules_sync_state',
      'idx_hk_rule_cache_title',
      'idx_hk_history_rule_time',
    ]));

    final rules = List.generate(
      20,
      (i) => HikerRule(
        id: 'batch_rule_$i',
        title: '批量规则_$i',
        author: 'DeepCloud',
        version: '1',
        url: 'https://example.com/$i',
        colType: 'movie_1',
        group: i.isEven ? '影视' : '工具',
      ),
    );

    final written = await RuleBatchUpsertHelper.upsertBatch(
      db,
      rules,
      ensureTableColumns: DatabaseSchemaMigrator.ensureTableColumns,
    );
    expect(written, 20);

    final countRow = await db.rawQuery('SELECT COUNT(*) AS cnt FROM hk_rules');
    expect((countRow.first['cnt'] as num).toInt(), 20);

    // 验证轻元数据投影查询不拉取 findRule / pages / sourceJson 等大字段
    final metas = await RuleDaoResilientLoader.loadAllRuleMetadata(db);
    expect(metas.length, 20);
    expect(metas.first.findRule, isNull);
    expect(metas.first.pages, isNull);
    expect(metas.first.sourceJson, isNull);

    // 验证墓碑清理轻量查询（不走 SELECT *）
    final now = DateTime.now().millisecondsSinceEpoch;
    final deleted = await db.transaction((txn) => SyncTombstoneHelper.applyDeletes(
      txn,
      'hk_rules',
      [
        {
          'entity_id': 'batch_rule_0',
          'entity_title': '批量规则_0',
          'deleted_at': now + 60000,
        }
      ],
      'test_dev',
      now,
      recordTomb: true,
      checkLocalTimestamp: true,
    ));
    expect(deleted, 1);

    await db.close();
  });

  test('SyncRulePayloadOptimizer 剥离普通规则冗余 source_json 并保留 DeepApp source_json 与 content_hash', () {
    final normal = SyncRulePayloadOptimizer.compactOutgoingRule({
      'id': 'r1',
      'title': '普通规则',
      'url': 'https://example.com',
      'find_rule': 'js://a',
      'source_json': '{"huge":"payload"}',
    });
    expect(normal.containsKey('source_json'), isFalse);
    expect((normal['content_hash'] as String).length, 16);

    final deepApp = SyncRulePayloadOptimizer.compactOutgoingRule({
      'id': 'r2',
      'title': 'DeepApp规则',
      'type': 'deep_app',
      'url': 'deepapp://r2',
      'source_json': '{"pages":{}}',
    });
    expect(deepApp['source_json'], '{"pages":{}}');
    expect((deepApp['content_hash'] as String).length, 16);
  });
}
