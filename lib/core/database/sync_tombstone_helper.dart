import 'package:sqflite/sqflite.dart';

/// 跨全量快照 / 增量变更 / 备份导入复用的统一墓碑同步辅助器
class SyncTombstoneHelper {
  SyncTombstoneHelper._();

  static Future<List<Map<String, dynamic>>> exportAllTombstones(
    DatabaseExecutor db,
  ) async {
    try {
      return await db.query('hk_sync_tombstones', orderBy: 'deleted_at DESC');
    } catch (_) {
      return const [];
    }
  }

  static Future<void> clearTombstonesForRule(
    DatabaseExecutor db,
    String ruleId,
    String title,
  ) async {
    final cleanId = ruleId.trim();
    final cleanTitle = title.trim();
    if (cleanId.isEmpty && cleanTitle.isEmpty) return;
    try {
      if (cleanId.isNotEmpty && cleanTitle.isNotEmpty) {
        await db.delete(
          'hk_sync_tombstones',
          where: "table_name = 'hk_rules' AND (entity_id = ? OR entity_title = ?)",
          whereArgs: [cleanId, cleanTitle],
        );
      } else {
        final key = cleanId.isNotEmpty ? cleanId : cleanTitle;
        await db.delete(
          'hk_sync_tombstones',
          where: "table_name = 'hk_rules' AND (entity_id = ? OR entity_title = ?)",
          whereArgs: [key, key],
        );
      }
    } catch (_) {}
  }

  static Future<bool> isSupersededByTombstone(
    DatabaseExecutor db,
    String table,
    String entityId,
    int remoteUpdated, {
    String entityTitle = '',
  }) async {
    final cleanId = entityId.trim();
    final cleanTitle = entityTitle.trim();
    if (cleanId.isEmpty && cleanTitle.isEmpty) return false;
    final byTitle = table == 'hk_rules' && cleanTitle.isNotEmpty;
    try {
      final rows = await db.query(
        'hk_sync_tombstones',
        where: byTitle
            ? 'table_name = ? AND (entity_id = ? OR entity_title = ?)'
            : 'table_name = ? AND entity_id = ?',
        whereArgs: byTitle ? [table, cleanId, cleanTitle] : [table, cleanId],
        orderBy: 'deleted_at DESC',
        limit: 1,
      );
      if (rows.isEmpty) return false;
      final tombDeletedAt = (rows.first['deleted_at'] as num?)?.toInt() ?? 0;
      return tombDeletedAt >= remoteUpdated;
    } catch (_) {
      return false;
    }
  }

  static Future<int> applyDeletes(
    DatabaseExecutor txn,
    String table,
    List<Map<String, dynamic>> deletes,
    String deviceId,
    int now, {
    required bool recordTomb,
    bool checkLocalTimestamp = false,
  }) async {
    int merged = 0;
    for (final del in deletes) {
      final entityId = del['id']?.toString().trim() ?? del['entity_id']?.toString().trim() ?? '';
      final entityTitle = del['title']?.toString().trim() ?? del['entity_title']?.toString().trim() ?? '';
      if (entityId.isEmpty && entityTitle.isEmpty) continue;
      final deletedAt = (del['deleted_at'] as num?)?.toInt() ?? now;

      if (table == 'hk_rules' && checkLocalTimestamp) {
        final existing = await _findMatchingRules(txn, entityId, entityTitle);
        for (final row in existing) {
          final localUpdated = (row['updated_at'] as num?)?.toInt() ?? (row['create_time'] as num?)?.toInt() ?? 0;
          if (localUpdated > deletedAt && deletedAt > 0) continue;
          merged += await txn.delete('hk_rules', where: 'id = ?', whereArgs: [row['id']]);
        }
      } else {
        merged += await _deleteMatchingRows(txn, table, entityId, entityTitle);
      }

      if (recordTomb) {
        await txn.insert(
          'hk_sync_tombstones',
          {
            'id': '${table}_${entityId.isNotEmpty ? entityId : entityTitle}_$now',
            'table_name': table,
            'entity_id': entityId.isNotEmpty ? entityId : entityTitle,
            'entity_title': entityTitle,
            'deleted_at': deletedAt,
            'device_id': deviceId,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }
    return merged;
  }

  static Future<int> applySnapshotTombstones(
    DatabaseExecutor txn,
    List<dynamic> rawTombstones, {
    String defaultDeviceId = 'remote_snapshot',
  }) async {
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final raw in rawTombstones) {
      if (raw is! Map) continue;
      final map = Map<String, dynamic>.from(raw);
      final table = map['table_name']?.toString().trim() ?? 'hk_rules';
      if (table.isEmpty) continue;
      grouped.putIfAbsent(table, () => []).add(map);
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    var count = 0;
    for (final entry in grouped.entries) {
      count += await applyDeletes(
        txn,
        entry.key,
        entry.value,
        entry.value.first['device_id']?.toString() ?? defaultDeviceId,
        now,
        recordTomb: entry.key != 'hk_history',
        checkLocalTimestamp: entry.key == 'hk_rules',
      );
    }
    return count;
  }

  static Future<List<Map<String, Object?>>> _findMatchingRules(
    DatabaseExecutor txn,
    String entityId,
    String entityTitle,
  ) {
    if (entityId.isNotEmpty && entityTitle.isNotEmpty) {
      return txn.query('hk_rules', where: 'id = ? OR title = ?', whereArgs: [entityId, entityTitle]);
    }
    if (entityId.isNotEmpty) {
      return txn.query('hk_rules', where: 'id = ?', whereArgs: [entityId]);
    }
    return txn.query('hk_rules', where: 'title = ?', whereArgs: [entityTitle]);
  }

  static Future<int> _deleteMatchingRows(
    DatabaseExecutor txn,
    String table,
    String entityId,
    String entityTitle,
  ) {
    if (table == 'hk_rules') {
      if (entityId.isNotEmpty && entityTitle.isNotEmpty) {
        return txn.delete(table, where: 'id = ? OR title = ?', whereArgs: [entityId, entityTitle]);
      }
      if (entityId.isNotEmpty) {
        return txn.delete(table, where: 'id = ?', whereArgs: [entityId]);
      }
      return txn.delete(table, where: 'title = ?', whereArgs: [entityTitle]);
    }
    return txn.delete(table, where: 'id = ?', whereArgs: [entityId.isNotEmpty ? entityId : entityTitle]);
  }
}
