import 'package:sqflite/sqflite.dart';
import '../../domain/models/rule.dart';
import 'database_schema_migrator.dart';
import 'sync_tombstone_helper.dart';

/// 规则批量单事务写入助手：消除逐条导入的 N 次独立事务与重复 Schema 探测开销
class RuleBatchUpsertHelper {
  RuleBatchUpsertHelper._();

  static Future<Set<String>> resolveRuleColumns(
    Database db,
    Future<void> Function(Database db) ensureTableColumns,
  ) async {
    if (DatabaseSchemaMigrator.cachedRuleColumns == null ||
        DatabaseSchemaMigrator.cachedRuleColumns!.isEmpty) {
      await ensureTableColumns(db);
    }
    final cached = DatabaseSchemaMigrator.cachedRuleColumns;
    if (cached != null && cached.isNotEmpty) return cached;
    final cols = (await db.rawQuery('PRAGMA table_info(hk_rules)'))
        .map((c) => c['name']?.toString())
        .whereType<String>()
        .toSet();
    DatabaseSchemaMigrator.cachedRuleColumns = cols;
    return cols;
  }

  static Map<String, dynamic> buildCleanRowMap(
    HikerRule rule,
    Set<String> colNames,
    int now,
  ) {
    final map = rule.toMap();
    map['create_time'] = now;
    map['updated_at'] = now;
    map['is_deleted'] = 0;

    final cleanMap = <String, dynamic>{};
    for (final col in colNames) {
      if (map.containsKey(col)) {
        cleanMap[col] = map[col];
      } else {
        final lower = col.toLowerCase();
        for (final entry in map.entries) {
          if (entry.key.toLowerCase() == lower) {
            cleanMap[col] = entry.value;
            break;
          }
        }
      }
    }
    return cleanMap;
  }

  static Future<int> upsertBatch(
    Database db,
    List<HikerRule> rules, {
    required Future<void> Function(Database db) ensureTableColumns,
  }) async {
    if (rules.isEmpty) return 0;
    final colNames = await resolveRuleColumns(db, ensureTableColumns);
    final now = DateTime.now().millisecondsSinceEpoch;
    var count = 0;

    await db.transaction((txn) async {
      for (final rule in rules) {
        final cleanMap = buildCleanRowMap(rule, colNames, now);
        await txn.insert('hk_rules', cleanMap, conflictAlgorithm: ConflictAlgorithm.replace);
        await SyncTombstoneHelper.clearTombstonesForRule(txn, rule.id, rule.title);
        count++;
      }
    });
    return count;
  }
}
