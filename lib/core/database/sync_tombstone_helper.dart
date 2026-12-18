import 'package:sqflite/sqflite.dart';
import 'sync_timestamp_helper.dart';

/// 跨全量快照 / 增量变更 / 备份导入复用的统一墓碑同步辅助器
class SyncTombstoneHelper {
  SyncTombstoneHelper._();

  static Future<List<Map<String, dynamic>>> exportAllTombstones(
    DatabaseExecutor db,
  ) async {
    try {
      final rows = await db.query('hk_sync_tombstones', orderBy: 'deleted_at DESC');
      final deduped = <String, Map<String, dynamic>>{};
      for (final row in rows) {
        final table = row['table_name']?.toString().trim() ?? '';
        final rawEntity = row['entity_id']?.toString().trim() ?? '';
        final entityId = normalizeEntityId(table, rawEntity);
        if (table.isEmpty || entityId.isEmpty) continue;
        final key = '$table|$entityId';
        final ts = (row['deleted_at'] as num?)?.toInt() ?? 0;
        final prev = deduped[key];
        final prevTs = prev != null ? ((prev['deleted_at'] as num?)?.toInt() ?? 0) : -1;
        if (prev == null || ts > prevTs) {
          deduped[key] = {
            ...row,
            'id': '${table}_$entityId',
            'entity_id': entityId,
          };
        }
      }
      return deduped.values.toList();
    } catch (_) {
      return const [];
    }
  }

  static Future<void> clearTombstonesForRule(
    DatabaseExecutor db,
    String ruleId,
    String title,
  ) =>
      clearTombstonesForIds(
        db,
        'hk_rules',
        [if (ruleId.trim().isNotEmpty) ruleId.trim()],
        titles: [if (title.trim().isNotEmpty) title.trim()],
      );

  /// 清理指定表实体在重导入/重建时残余的同步墓碑，防止后台同步误删新导入记录
  static Future<void> clearTombstonesForIds(
    DatabaseExecutor db,
    String tableName,
    Iterable<String> entityIds, {
    Iterable<String> titles = const [],
  }) async {
    final ids = entityIds.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    final titleSet = titles.map((e) => e.trim()).where((e) => e.isNotEmpty).toSet();
    if (ids.isEmpty && titleSet.isEmpty) return;
    try {
      for (final id in ids) {
        await db.delete(
          'hk_sync_tombstones',
          where: 'table_name = ? AND (entity_id = ? OR entity_title = ?)',
          whereArgs: [tableName, id, id],
        );
      }
      for (final t in titleSet) {
        await db.delete(
          'hk_sync_tombstones',
          where: 'table_name = ? AND (entity_id = ? OR entity_title = ?)',
          whereArgs: [tableName, t, t],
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
    final byTitle = cleanTitle.isNotEmpty &&
        (table == 'hk_rules' || table == 'hk_favorites' || table == 'hk_history' || table == 'hk_rule_sources');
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

  static String normalizeEntityId(String table, String rawId) {
    var current = rawId.trim();
    if (current.isEmpty) return '';
    final pattern = RegExp('^${RegExp.escape(table)}_(.+)_(\\d{13,})\$');
    while (true) {
      final m = pattern.firstMatch(current);
      if (m == null) break;
      final inner = m.group(1)?.trim() ?? '';
      if (inner.isEmpty || inner == current) break;
      current = inner;
    }
    return current;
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
      // 优先读取 entity_id，避免把 exportAllTombstones() 导出的墓碑记录主键 id 当成目标实体 ID 反复套娃
      final rawId = del['entity_id']?.toString().trim();
      final fallbackId = del['id']?.toString().trim();
      final entityId = normalizeEntityId(
        table,
        (rawId != null && rawId.isNotEmpty) ? rawId : (fallbackId ?? ''),
      );
      final entityTitle = (del['entity_title']?.toString().trim().isNotEmpty == true)
          ? del['entity_title']!.toString().trim()
          : (del['title']?.toString().trim() ?? '');
      if (entityId.isEmpty && entityTitle.isEmpty) continue;
      final deletedAt = (del['deleted_at'] as num?)?.toInt() ?? now;

      if (table == 'hk_rules' && checkLocalTimestamp) {
        final existing = await _findMatchingRules(txn, entityId, entityTitle);
        for (final row in existing) {
          final localUpdated = SyncTimestampHelper.pickTimestamp(row, const ['updated_at', 'create_time']);
          if (localUpdated > 0 && (deletedAt <= 0 || localUpdated > deletedAt)) continue;
          merged += await txn.delete('hk_rules', where: 'id = ?', whereArgs: [row['id']]);
        }
      } else {
        merged += await _deleteMatchingRows(txn, table, entityId, entityTitle);
      }

      if (recordTomb) {
        final stableKey = entityId.isNotEmpty ? entityId : entityTitle;
        await txn.delete(
          'hk_sync_tombstones',
          where: 'table_name = ? AND entity_id = ? AND deleted_at <= ?',
          whereArgs: [table, stableKey, deletedAt],
        );
        await txn.insert(
          'hk_sync_tombstones',
          {
            'id': '${table}_$stableKey',
            'table_name': table,
            'entity_id': stableKey,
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
    const cols = ['id', 'updated_at', 'create_time'];
    if (entityId.isNotEmpty && entityTitle.isNotEmpty) {
      return txn.query('hk_rules', columns: cols, where: 'id = ? OR title = ?', whereArgs: [entityId, entityTitle]);
    }
    if (entityId.isNotEmpty) {
      return txn.query('hk_rules', columns: cols, where: 'id = ?', whereArgs: [entityId]);
    }
    return txn.query('hk_rules', columns: cols, where: 'title = ?', whereArgs: [entityTitle]);
  }

  static Future<int> _deleteMatchingRows(
    DatabaseExecutor txn,
    String table,
    String entityId,
    String entityTitle,
  ) {
    final key = entityId.isNotEmpty ? entityId : entityTitle;
    if (table == 'hk_rules') {
      if (entityId.isNotEmpty && entityTitle.isNotEmpty) {
        return txn.delete(table, where: 'id = ? OR title = ?', whereArgs: [entityId, entityTitle]);
      }
      if (entityId.isNotEmpty) {
        return txn.delete(table, where: 'id = ?', whereArgs: [entityId]);
      }
      return txn.delete(table, where: 'title = ?', whereArgs: [entityTitle]);
    }
    if (table == 'hk_favorites') {
      if (entityId.isNotEmpty && entityTitle.isNotEmpty) {
        return txn.delete(table, where: 'id = ? OR detail_url = ? OR detail_url = ?', whereArgs: [entityId, entityId, entityTitle]);
      }
      return txn.delete(table, where: 'id = ? OR detail_url = ?', whereArgs: [key, key]);
    }
    if (table == 'hk_history') {
      return txn.delete(table, where: 'detail_url = ? OR id = ?', whereArgs: [key, key]);
    }
    if (table == 'dsl_resource_sources' || table == 'dsl_resource_packs') {
      return Future.value(0);
    }
    return txn.delete(table, where: 'id = ?', whereArgs: [key]);
  }
}
