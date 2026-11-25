import 'package:sqflite/sqflite.dart';
import '../sync/sync_models.dart';

/// 多端全量快照与增量变更集 (DeltaChangeSet + 墓碑机制) 数据访问对象
class DeltaSyncDao {
  final Future<Database> Function() _getDb;
  final Future<String?> Function(String key) _getVar;
  final Future<void> Function(String key, String value) _putVar;

  static String? _cachedDeviceId;

  const DeltaSyncDao(
    this._getDb, {
    required Future<String?> Function(String key) getVar,
    required Future<void> Function(String key, String value) putVar,
  })  : _getVar = getVar,
        _putVar = putVar;

  /// 获取或生成本地唯一稳定设备指纹 ID
  Future<String> getDeviceId() async {
    if (_cachedDeviceId != null && _cachedDeviceId!.isNotEmpty) {
      return _cachedDeviceId!;
    }
    final cached = await _getVar('sys_device_id');
    if (cached != null && cached.isNotEmpty) {
      _cachedDeviceId = cached;
      return cached;
    }
    final newId =
        'dev_${DateTime.now().millisecondsSinceEpoch}_${1000 + (DateTime.now().microsecond % 9000)}';
    await _putVar('sys_device_id', newId);
    _cachedDeviceId = newId;
    return newId;
  }

  /// 记录实体删除墓碑
  Future<void> recordTombstone(
    String tableName,
    String entityId, {
    String entityTitle = '',
    DatabaseExecutor? executor,
    String? deviceId,
  }) async {
    try {
      final now = DateTime.now().millisecondsSinceEpoch;
      final devId = deviceId ?? await getDeviceId();
      final exec = executor ?? await _getDb();
      await exec.insert(
        'hk_sync_tombstones',
        {
          'id': '${tableName}_${entityId}_$now',
          'table_name': tableName,
          'entity_id': entityId,
          'entity_title': entityTitle,
          'deleted_at': now,
          'device_id': devId,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {}
  }

  /// 导出全量数据快照 (用于 WebDAV 同步或局域网直连互传)
  Future<Map<String, dynamic>> exportSnapshot() async {
    final db = await _getDb();
    final rules = await db.query('hk_rules');
    final storage = await db.query('hk_storage');
    final history = await db.query('hk_history', orderBy: 'update_time DESC', limit: 200);
    final favorites = await db.query('hk_favorites');

    return {
      'version': 1,
      'exported_at': DateTime.now().millisecondsSinceEpoch,
      'rules': rules,
      'storage': storage,
      'history': history,
      'favorites': favorites,
    };
  }

  /// 导入数据快照并执行合并
  Future<void> importSnapshot(Map<String, dynamic> snapshot) async {
    final db = await _getDb();

    await db.transaction((txn) async {
      if (snapshot['rules'] is List) {
        for (final r in snapshot['rules']) {
          if (r is Map) {
            await txn.insert(
              'hk_rules',
              Map<String, dynamic>.from(r),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      }

      if (snapshot['storage'] is List) {
        for (final s in snapshot['storage']) {
          if (s is Map && s['storage_key'] != null) {
            await txn.insert(
              'hk_storage',
              Map<String, dynamic>.from(s),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      }

      if (snapshot['favorites'] is List) {
        for (final f in snapshot['favorites']) {
          if (f is Map && f['id'] != null) {
            await txn.insert(
              'hk_favorites',
              Map<String, dynamic>.from(f),
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        }
      }

      if (snapshot['history'] is List) {
        for (final h in snapshot['history']) {
          if (h is Map) {
            await txn.insert(
              'hk_history',
              Map<String, dynamic>.from(h),
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }
      }
    });
  }

  /// 导出自 sinceTimestamp 以来的增量变更集
  Future<DeltaChangeSet> exportDelta({required int sinceTimestamp}) async {
    final db = await _getDb();
    final now = DateTime.now().millisecondsSinceEpoch;
    final devId = await getDeviceId();

    final rawRules = await db.query(
      'hk_rules',
      where: '(updated_at > ? OR (updated_at = 0 AND create_time > ?)) AND (is_deleted = 0 OR is_deleted IS NULL)',
      whereArgs: [sinceTimestamp, sinceTimestamp],
    );
    final ruleDeletes = await _queryTombstones(db, 'hk_rules', sinceTimestamp, includeTitle: true);

    final rawHistory = await db.query(
      'hk_history',
      where: '(updated_at > ? OR (updated_at = 0 AND update_time > ?)) AND (is_deleted = 0 OR is_deleted IS NULL)',
      whereArgs: [sinceTimestamp, sinceTimestamp],
      orderBy: 'update_time DESC',
      limit: 100,
    );
    final historyDeletes = await _queryTombstones(db, 'hk_history', sinceTimestamp);

    final rawFavorites = await db.query(
      'hk_favorites',
      where: '(updated_at > ? OR (updated_at = 0 AND create_time > ?)) AND (is_deleted = 0 OR is_deleted IS NULL)',
      whereArgs: [sinceTimestamp, sinceTimestamp],
    );
    final favDeletes = await _queryTombstones(db, 'hk_favorites', sinceTimestamp);

    final rawStorage = await db.query(
      'hk_storage',
      where: 'updated_at > ? OR (updated_at = 0 AND update_time > ?)',
      whereArgs: [sinceTimestamp, sinceTimestamp],
    );

    return DeltaChangeSet(
      schemaVersion: 2,
      deviceId: devId,
      clientType: 'mobile',
      sinceTimestamp: sinceTimestamp,
      timestamp: now,
      rules: DeltaEntityGroup(upserts: rawRules, deletes: ruleDeletes),
      history: DeltaEntityGroup(upserts: rawHistory, deletes: historyDeletes),
      favorites: DeltaEntityGroup(upserts: rawFavorites, deletes: favDeletes),
      storage: DeltaEntityGroup(upserts: rawStorage, deletes: const []),
    );
  }

  Future<List<Map<String, dynamic>>> _queryTombstones(
    Database db,
    String tableName,
    int sinceTimestamp, {
    bool includeTitle = false,
  }) async {
    final rows = await db.query(
      'hk_sync_tombstones',
      where: 'table_name = ? AND deleted_at > ?',
      whereArgs: [tableName, sinceTimestamp],
    );
    return rows.map((r) {
      return <String, dynamic>{
        'id': r['entity_id'],
        if (includeTitle) 'title': r['entity_title'],
        'deleted_at': r['deleted_at'],
      };
    }).toList();
  }

  /// 应用外部增量变更包 (LWW 时间戳仲裁 + 墓碑物理删除 + 播放进度防倒退)
  Future<int> applyDelta(DeltaChangeSet delta) async {
    final myDeviceId = await getDeviceId();
    if (delta.deviceId.isNotEmpty && delta.deviceId == myDeviceId) {
      return 0;
    }

    final db = await _getDb();
    int mergedCount = 0;

    await db.transaction((txn) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      mergedCount += await _applyDeletes(txn, 'hk_rules', delta.rules.deletes, delta.deviceId, now, recordTomb: true);
      mergedCount += await _applyDeletes(txn, 'hk_favorites', delta.favorites.deletes, delta.deviceId, now, recordTomb: true);
      mergedCount += await _applyDeletes(txn, 'hk_history', delta.history.deletes, delta.deviceId, now, recordTomb: false);
      mergedCount += await _upsertRules(txn, delta.rules.upserts);
      mergedCount += await _upsertFavorites(txn, delta.favorites.upserts);
      mergedCount += await _upsertHistory(txn, delta.history.upserts);
      mergedCount += await _upsertStorage(txn, delta.storage.upserts);
    });

    return mergedCount;
  }

  Future<int> _applyDeletes(
    Transaction txn,
    String table,
    List<Map<String, dynamic>> deletes,
    String deviceId,
    int now, {
    required bool recordTomb,
  }) async {
    int merged = 0;
    for (final del in deletes) {
      final entityId = del['id']?.toString();
      if (entityId == null || entityId.isEmpty) continue;
      final count = await txn.delete(table, where: 'id = ?', whereArgs: [entityId]);
      if (count > 0) merged += count;
      if (recordTomb) {
        await txn.insert(
          'hk_sync_tombstones',
          {
            'id': '${table}_${entityId}_$now',
            'table_name': table,
            'entity_id': entityId,
            'entity_title': del['title']?.toString() ?? '',
            'deleted_at': (del['deleted_at'] as num?)?.toInt() ?? now,
            'device_id': deviceId,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    }
    return merged;
  }

  Future<int> _upsertRules(Transaction txn, List<Map<String, dynamic>> upserts) async {
    int merged = 0;
    for (final r in upserts) {
      final ruleId = r['id']?.toString();
      if (ruleId == null || ruleId.isEmpty) continue;
      final remoteUpdated = (r['updated_at'] as num?)?.toInt() ?? (r['create_time'] as num?)?.toInt() ?? 0;
      if (await _isSupersededByTombstone(txn, 'hk_rules', ruleId, remoteUpdated)) continue;

      final local = await txn.query(
        'hk_rules',
        columns: ['id', 'updated_at', 'create_time'],
        where: 'id = ?',
        whereArgs: [ruleId],
        limit: 1,
      );
      if (local.isNotEmpty) {
        final localUpdated = (local.first['updated_at'] as num?)?.toInt() ?? (local.first['create_time'] as num?)?.toInt() ?? 0;
        if (localUpdated >= remoteUpdated && remoteUpdated > 0) continue;
      }

      await txn.insert('hk_rules', Map<String, dynamic>.from(r), conflictAlgorithm: ConflictAlgorithm.replace);
      merged++;
    }
    return merged;
  }

  Future<int> _upsertFavorites(Transaction txn, List<Map<String, dynamic>> upserts) async {
    int merged = 0;
    for (final f in upserts) {
      final favId = f['id']?.toString();
      if (favId == null || favId.isEmpty) continue;
      final remoteUpdated = (f['updated_at'] as num?)?.toInt() ?? (f['create_time'] as num?)?.toInt() ?? 0;
      if (await _isSupersededByTombstone(txn, 'hk_favorites', favId, remoteUpdated)) continue;

      await txn.insert('hk_favorites', Map<String, dynamic>.from(f), conflictAlgorithm: ConflictAlgorithm.replace);
      merged++;
    }
    return merged;
  }

  Future<bool> _isSupersededByTombstone(
    Transaction txn,
    String table,
    String entityId,
    int remoteUpdated,
  ) async {
    final tombstones = await txn.query(
      'hk_sync_tombstones',
      where: 'table_name = ? AND entity_id = ?',
      whereArgs: [table, entityId],
      orderBy: 'deleted_at DESC',
      limit: 1,
    );
    if (tombstones.isEmpty) return false;
    final tombDeletedAt = (tombstones.first['deleted_at'] as num?)?.toInt() ?? 0;
    return tombDeletedAt >= remoteUpdated;
  }

  Future<int> _upsertHistory(Transaction txn, List<Map<String, dynamic>> upserts) async {
    int merged = 0;
    for (final h in upserts) {
      final ruleTitle = h['rule_title']?.toString() ?? '';
      final detailUrl = h['detail_url']?.toString() ?? '';
      if (ruleTitle.isEmpty || detailUrl.isEmpty) continue;

      final remoteProgress = (h['progress'] as num?)?.toInt() ?? 0;
      final remoteUpdated = (h['updated_at'] as num?)?.toInt() ?? (h['update_time'] as num?)?.toInt() ?? 0;

      final existing = await txn.query(
        'hk_history',
        where: 'rule_title = ? AND detail_url = ?',
        whereArgs: [ruleTitle, detailUrl],
        limit: 1,
      );

      final rowToWrite = Map<String, dynamic>.from(h);
      if (existing.isNotEmpty) {
        final localProgress = (existing.first['progress'] as num?)?.toInt() ?? 0;
        final localUpdated = (existing.first['updated_at'] as num?)?.toInt() ?? (existing.first['update_time'] as num?)?.toInt() ?? 0;
        if (localProgress > remoteProgress && (remoteUpdated - localUpdated).abs() < 12 * 3600 * 1000) {
          rowToWrite['progress'] = localProgress;
        }
      }

      await txn.delete('hk_history', where: 'rule_title = ? AND detail_url = ?', whereArgs: [ruleTitle, detailUrl]);
      await txn.insert('hk_history', rowToWrite, conflictAlgorithm: ConflictAlgorithm.replace);
      merged++;
    }
    return merged;
  }

  Future<int> _upsertStorage(Transaction txn, List<Map<String, dynamic>> upserts) async {
    int merged = 0;
    for (final s in upserts) {
      final key = s['storage_key']?.toString();
      if (key == null || key.isEmpty) continue;
      await txn.insert('hk_storage', Map<String, dynamic>.from(s), conflictAlgorithm: ConflictAlgorithm.replace);
      merged++;
    }
    return merged;
  }
}
