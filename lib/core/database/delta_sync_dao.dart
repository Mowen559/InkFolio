import 'package:sqflite/sqflite.dart';
import '../../domain/models/rule.dart';
import '../history/history_dedupe_helper.dart';
import '../sync/sync_models.dart';
import '../sync/sync_storage_filter.dart';
import '../sync/webdav_restore_helper.dart';
import 'resilient_table_loader.dart';
import 'rule_dao_resilient_loader.dart';
import 'sync_rule_payload_optimizer.dart';
import 'sync_tombstone_helper.dart';

/// 多端全量快照与增量变更集 (DeltaChangeSet + 墓碑机制) 数据访问对象
class DeltaSyncDao {
  final Future<Database> Function() _getDb;
  final Future<String?> Function(String key) _getVar;
  final Future<void> Function(String key, String value) _putVar;

  static String? _cachedDeviceId;

  static void clearCachedDeviceId() {
    _cachedDeviceId = null;
  }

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
    final ruleCols = await WebDavRestoreHelper.getTableColumns(db, 'hk_rules');
    final hasIsDeleted = ruleCols.contains('is_deleted');
    List<Map<String, dynamic>> rules;
    try {
      rules = await RuleDaoResilientLoader.queryRulesBatched(
        db,
        where: hasIsDeleted ? 'is_deleted = 0 OR is_deleted IS NULL' : null,
      );
    } catch (e) {
      if (!RuleDaoResilientLoader.isCursorWindowOrTooBigError(e)) rethrow;
      final loaded = await RuleDaoResilientLoader.loadRowByRowWithChunkFallback(
        db,
        readWholeRowById: (id) async {
          final rows = await db.query('hk_rules', where: 'id = ?', whereArgs: [id], limit: 1);
          return rows.isNotEmpty ? HikerRule.fromMap(rows.first) : null;
        },
        normalizeAndCache: (_, r) async => r,
      );
      final activeIds = hasIsDeleted
          ? (await db.query('hk_rules', columns: ['id'], where: 'is_deleted = 0 OR is_deleted IS NULL'))
              .map((r) => r['id']?.toString())
              .whereType<String>()
              .toSet()
          : null;
      rules = loaded.rules
          .where((r) => activeIds == null || activeIds.contains(r.id))
          .map((r) => r.toMap())
          .toList();
    }
    final ruleSources = await db.query(
      'hk_rule_sources',
      where: 'is_deleted = 0 OR is_deleted IS NULL',
    );
    final rawStorage = await ResilientTableLoader.queryStorageSafe(db);
    final storage = rawStorage
        .where((row) => !SyncStorageFilter.isLocalOnlyStorageKey(row['storage_key']?.toString() ?? ''))
        .toList();
    final history = await ResilientTableLoader.queryHistorySafe(db, orderBy: 'update_time DESC', limit: 200);
    final favorites = await ResilientTableLoader.queryFavoritesSafe(db);
    final tombstones = await SyncTombstoneHelper.exportAllTombstones(db);

    return {
      'version': 1,
      'exported_at': DateTime.now().millisecondsSinceEpoch,
      'rules': rules.map((r) => SyncRulePayloadOptimizer.compactOutgoingRule(r)).toList(),
      'rule_sources': ruleSources,
      'storage': storage,
      'history': history,
      'favorites': favorites,
      'tombstones': tombstones,
    };
  }

  /// 导入数据快照并执行鲁棒合并 (具备字段别名清洗、多余列剥离、墓碑过滤与播放历史智能合并)
  Future<void> importSnapshot(Map<String, dynamic> snapshot, {bool respectTombstones = true}) async {
    final db = await _getDb();
    final ruleCols = await WebDavRestoreHelper.getTableColumns(db, 'hk_rules');
    final storageCols = await WebDavRestoreHelper.getTableColumns(db, 'hk_storage');
    final favCols = await WebDavRestoreHelper.getTableColumns(db, 'hk_favorites');
    final historyCols = await WebDavRestoreHelper.getTableColumns(db, 'hk_history');

    await db.transaction((txn) async {
      if (respectTombstones && snapshot['tombstones'] is List) {
        await SyncTombstoneHelper.applySnapshotTombstones(txn, snapshot['tombstones'] as List);
      }

      if (snapshot['rules'] is List) {
        for (final r in snapshot['rules']) {
          if (r is Map) {
            final clean = WebDavRestoreHelper.cleanRuleItem(r, ruleCols);
            if (clean != null) {
              try {
                final rId = clean['id']?.toString() ?? '';
                final rTitle = clean['title']?.toString() ?? '';
                final remoteUpdated = (r['updated_at'] as num?)?.toInt() ?? (r['create_time'] as num?)?.toInt() ?? 0;
                if (respectTombstones && await SyncTombstoneHelper.isSupersededByTombstone(txn, 'hk_rules', rId, remoteUpdated, entityTitle: rTitle)) {
                  continue;
                }
                final queryCols = <String>[
                  'id',
                  if (ruleCols.contains('updated_at')) 'updated_at',
                  if (ruleCols.contains('create_time')) 'create_time',
                ];
                final local = await txn.query('hk_rules', columns: queryCols, where: 'id = ? OR title = ?', whereArgs: [rId, rTitle], limit: 1);
                if (local.isNotEmpty) {
                  final localUpdated = (local.first['updated_at'] as num?)?.toInt() ?? (local.first['create_time'] as num?)?.toInt() ?? 0;
                  if (localUpdated > remoteUpdated && remoteUpdated > 0) continue;
                  clean['id'] = local.first['id'];
                }
                await txn.insert('hk_rules', clean, conflictAlgorithm: ConflictAlgorithm.replace);
              } catch (_) {}
            }
          }
        }
      }

      if (snapshot['storage'] is List) {
        for (final s in snapshot['storage']) {
          if (s is Map) {
            final clean = WebDavRestoreHelper.cleanStorageItem(s, storageCols);
            if (clean != null) {
              try {
                await txn.insert('hk_storage', clean, conflictAlgorithm: ConflictAlgorithm.replace);
              } catch (_) {}
            }
          }
        }
      }

      if (snapshot['favorites'] is List) {
        for (final f in snapshot['favorites']) {
          if (f is Map) {
            final clean = WebDavRestoreHelper.cleanFavoriteItem(f, favCols);
            if (clean != null) {
              try {
                final fId = clean['id']?.toString() ?? '';
                final detailUrl = clean['detail_url']?.toString() ?? '';
                final remoteUpdated = (f['updated_at'] as num?)?.toInt() ?? (f['create_time'] as num?)?.toInt() ?? 0;
                if (respectTombstones &&
                    await SyncTombstoneHelper.isSupersededByTombstone(
                      txn,
                      'hk_favorites',
                      fId,
                      remoteUpdated,
                      entityTitle: detailUrl,
                    )) {
                  continue;
                }
                await txn.insert('hk_favorites', clean, conflictAlgorithm: ConflictAlgorithm.replace);
              } catch (_) {}
            }
          }
        }
      }

      final rawSources = snapshot['rule_sources'] ?? snapshot['ruleSources'];
      if (rawSources is List) {
        await _upsertRuleSources(
          txn,
          rawSources.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
          checkUpdatedAt: false,
          respectTombstones: respectTombstones,
        );
      }

      if (snapshot['history'] is List) {
        for (final h in snapshot['history']) {
          if (h is Map) {
            final clean = WebDavRestoreHelper.cleanHistoryItem(h, historyCols);
            if (clean != null) {
              try {
                final rTitle = clean['rule_title']?.toString() ?? '';
                final dUrl = clean['detail_url']?.toString() ?? '';
                final remoteUpdated = (clean['updated_at'] as num?)?.toInt() ?? (clean['update_time'] as num?)?.toInt() ?? 0;
                if (respectTombstones &&
                    dUrl.isNotEmpty &&
                    await SyncTombstoneHelper.isSupersededByTombstone(txn, 'hk_history', dUrl, remoteUpdated, entityTitle: rTitle)) {
                  continue;
                }
                await HistoryDedupeHelper.upsertDeduplicatedHistory(txn, clean, skipIfOlder: true);
              } catch (_) {}
            }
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

    List<Map<String, dynamic>> rawRules;
    try {
      rawRules = await RuleDaoResilientLoader.queryRulesBatched(
        db,
        where: '(updated_at > ? OR (updated_at = 0 AND create_time > ?)) AND (is_deleted = 0 OR is_deleted IS NULL)',
        whereArgs: [sinceTimestamp, sinceTimestamp],
      );
    } catch (e) {
      if (!RuleDaoResilientLoader.isCursorWindowOrTooBigError(e)) rethrow;
      final loaded = await RuleDaoResilientLoader.loadRowByRowWithChunkFallback(
        db,
        readWholeRowById: (id) async {
          final rows = await db.query('hk_rules', where: 'id = ?', whereArgs: [id], limit: 1);
          return rows.isNotEmpty ? HikerRule.fromMap(rows.first) : null;
        },
        normalizeAndCache: (_, r) async => r,
      );
      final targetIds = (await db.query(
        'hk_rules',
        columns: ['id'],
        where: '(updated_at > ? OR (updated_at = 0 AND create_time > ?)) AND (is_deleted = 0 OR is_deleted IS NULL)',
        whereArgs: [sinceTimestamp, sinceTimestamp],
      ))
          .map((r) => r['id']?.toString())
          .whereType<String>()
          .toSet();
      rawRules = loaded.rules.where((r) => targetIds.contains(r.id)).map((r) => r.toMap()).toList();
    }
    final outgoingRules = rawRules
        .map((r) => SyncRulePayloadOptimizer.compactOutgoingRule(r, includeLegacyAliases: true))
        .toList();
    final ruleDeletes = await _queryTombstones(db, 'hk_rules', sinceTimestamp, includeTitle: true);

    final rawHistory = await ResilientTableLoader.queryHistorySafe(db,
        where: '(updated_at > ? OR (updated_at = 0 AND update_time > ?)) AND (is_deleted = 0 OR is_deleted IS NULL)',
        whereArgs: [sinceTimestamp, sinceTimestamp], orderBy: 'update_time DESC', limit: 100);
    final historyDeletes = await _queryTombstones(db, 'hk_history', sinceTimestamp);

    final rawFavorites = await ResilientTableLoader.queryFavoritesSafe(db,
        where: '(updated_at > ? OR (updated_at = 0 AND create_time > ?)) AND (is_deleted = 0 OR is_deleted IS NULL)',
        whereArgs: [sinceTimestamp, sinceTimestamp]);
    final favDeletes = await _queryTombstones(db, 'hk_favorites', sinceTimestamp);

    final rawStorage = await ResilientTableLoader.queryStorageSafe(db,
        where: 'updated_at > ? OR (updated_at = 0 AND update_time > ?)',
        whereArgs: [sinceTimestamp, sinceTimestamp]);
    final filteredStorage = rawStorage
        .where((row) => !SyncStorageFilter.isLocalOnlyStorageKey(row['storage_key']?.toString() ?? ''))
        .toList();

    final rawRuleSources = await db.query(
      'hk_rule_sources',
      where: '(updated_at > ? OR (updated_at = 0 AND created_at > ?)) AND (is_deleted = 0 OR is_deleted IS NULL)',
      whereArgs: [sinceTimestamp, sinceTimestamp],
    );
    final ruleSourceDeletes = await _queryTombstones(db, 'hk_rule_sources', sinceTimestamp, includeTitle: true);

    return DeltaChangeSet(
      schemaVersion: 2,
      deviceId: devId,
      clientType: 'mobile',
      sinceTimestamp: sinceTimestamp,
      timestamp: now,
      rules: DeltaEntityGroup(upserts: outgoingRules, deletes: ruleDeletes),
      ruleSources: DeltaEntityGroup(upserts: rawRuleSources, deletes: ruleSourceDeletes),
      history: DeltaEntityGroup(upserts: rawHistory, deletes: historyDeletes),
      favorites: DeltaEntityGroup(upserts: rawFavorites, deletes: favDeletes),
      storage: DeltaEntityGroup(upserts: filteredStorage, deletes: const []),
    );
  }

  Future<List<Map<String, dynamic>>> _queryTombstones(Database db, String tableName, int sinceTimestamp, {bool includeTitle = false}) async {
    final rows = await db.query('hk_sync_tombstones', where: 'table_name = ? AND deleted_at > ?', whereArgs: [tableName, sinceTimestamp]);
    return rows.map((r) => {'id': r['entity_id'], if (includeTitle) 'title': r['entity_title'], 'deleted_at': r['deleted_at']}).toList();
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
      mergedCount += await SyncTombstoneHelper.applyDeletes(txn, 'hk_rules', delta.rules.deletes, delta.deviceId, now, recordTomb: true);
      mergedCount += await SyncTombstoneHelper.applyDeletes(txn, 'hk_rule_sources', delta.ruleSources.deletes, delta.deviceId, now, recordTomb: true);
      mergedCount += await SyncTombstoneHelper.applyDeletes(txn, 'hk_favorites', delta.favorites.deletes, delta.deviceId, now, recordTomb: true);
      mergedCount += await SyncTombstoneHelper.applyDeletes(txn, 'hk_history', delta.history.deletes, delta.deviceId, now, recordTomb: true);
      mergedCount += await _upsertRules(txn, delta.rules.upserts);
      mergedCount += await _upsertRuleSources(txn, delta.ruleSources.upserts);
      mergedCount += await _upsertFavorites(txn, delta.favorites.upserts);
      mergedCount += await _upsertHistory(txn, delta.history.upserts);
      mergedCount += await _upsertStorage(txn, delta.storage.upserts);
    });
    return mergedCount;
  }

  Future<int> _upsertRules(Transaction txn, List<Map<String, dynamic>> upserts) async {
    int merged = 0;
    final validCols = await WebDavRestoreHelper.getTableColumns(txn, 'hk_rules');
    for (final r in upserts) {
      final clean = WebDavRestoreHelper.cleanRuleItem(r, validCols);
      if (clean == null) continue;
      final ruleId = clean['id']!.toString();
      final title = clean['title']!.toString();
      final remoteUpdated = (r['updated_at'] as num?)?.toInt() ?? (r['create_time'] as num?)?.toInt() ?? 0;
      if (await SyncTombstoneHelper.isSupersededByTombstone(txn, 'hk_rules', ruleId, remoteUpdated, entityTitle: title)) continue;

      final local = await txn.query(
        'hk_rules',
        columns: ['id', 'updated_at', 'create_time'],
        where: 'id = ? OR title = ?',
        whereArgs: [ruleId, title],
        limit: 1,
      );
      if (local.isNotEmpty) {
        final localUpdated = (local.first['updated_at'] as num?)?.toInt() ?? (local.first['create_time'] as num?)?.toInt() ?? 0;
        if (localUpdated >= remoteUpdated && remoteUpdated > 0) continue;
        clean['id'] = local.first['id'];
      }

      await txn.insert('hk_rules', clean, conflictAlgorithm: ConflictAlgorithm.replace);
      merged++;
    }
    return merged;
  }

  Future<int> _upsertFavorites(Transaction txn, List<Map<String, dynamic>> upserts) async {
    int merged = 0;
    final validCols = await WebDavRestoreHelper.getTableColumns(txn, 'hk_favorites');
    for (final f in upserts) {
      final clean = WebDavRestoreHelper.cleanFavoriteItem(f, validCols);
      if (clean == null) continue;
      final favId = clean['id']!.toString();
      final detailUrl = clean['detail_url']?.toString() ?? '';
      final remoteUpdated = (f['updated_at'] as num?)?.toInt() ?? (f['create_time'] as num?)?.toInt() ?? 0;
      if (await SyncTombstoneHelper.isSupersededByTombstone(
        txn,
        'hk_favorites',
        favId,
        remoteUpdated,
        entityTitle: detailUrl,
      )) continue;

      final local = await txn.query(
        'hk_favorites',
        columns: ['id', 'updated_at', 'create_time'],
        where: 'id = ? OR detail_url = ?',
        whereArgs: [favId, detailUrl],
        limit: 1,
      );
      if (local.isNotEmpty) {
        final localUpdated = (local.first['updated_at'] as num?)?.toInt() ?? (local.first['create_time'] as num?)?.toInt() ?? 0;
        if (localUpdated >= remoteUpdated && remoteUpdated > 0) continue;
        clean['id'] = local.first['id'];
      }

      await txn.insert('hk_favorites', clean, conflictAlgorithm: ConflictAlgorithm.replace);
      merged++;
    }
    return merged;
  }

  Future<int> _upsertHistory(Transaction txn, List<Map<String, dynamic>> upserts) async {
    int merged = 0;
    final validCols = await WebDavRestoreHelper.getTableColumns(txn, 'hk_history');
    for (final h in upserts) {
      final clean = WebDavRestoreHelper.cleanHistoryItem(h, validCols);
      if (clean == null) continue;
      final ruleTitle = clean['rule_title']?.toString() ?? '';
      final detailUrl = clean['detail_url']?.toString() ?? '';
      final seriesTitle = clean['series_title']?.toString() ?? '';
      if (ruleTitle.isEmpty && detailUrl.isEmpty && seriesTitle.isEmpty) continue;
      if (await HistoryDedupeHelper.upsertDeduplicatedHistory(txn, clean, preserveForwardProgressWithin12h: true)) {
        merged++;
      }
    }
    return merged;
  }

  Future<int> _upsertStorage(Transaction txn, List<Map<String, dynamic>> upserts) async {
    int merged = 0;
    final validCols = await WebDavRestoreHelper.getTableColumns(txn, 'hk_storage');
    for (final s in upserts) {
      final clean = WebDavRestoreHelper.cleanStorageItem(s, validCols);
      if (clean == null) continue;
      await txn.insert('hk_storage', clean, conflictAlgorithm: ConflictAlgorithm.replace);
      merged++;
    }
    return merged;
  }

  Future<int> _upsertRuleSources(
    Transaction txn,
    List<Map<String, dynamic>> upserts, {
    bool checkUpdatedAt = true,
    bool respectTombstones = true,
  }) async {
    if (upserts.isEmpty) return 0;
    int merged = 0;
    final validCols = await WebDavRestoreHelper.getTableColumns(txn, 'hk_rule_sources');
    final activeRows = await txn.query('hk_rule_sources', columns: ['id'], where: 'is_active = 1', limit: 1);
    bool hasLocalActive = activeRows.isNotEmpty;
    for (final s in upserts) {
      final clean = WebDavRestoreHelper.cleanRuleSourceItem(s, validCols);
      if (clean == null) continue;
      final sourceId = clean['id']!.toString();
      final url = clean['url']!.toString();
      final remoteUpdated = (s['updated_at'] as num?)?.toInt() ?? (s['created_at'] as num?)?.toInt() ?? 0;
      if (respectTombstones &&
          await SyncTombstoneHelper.isSupersededByTombstone(txn, 'hk_rule_sources', sourceId, remoteUpdated)) {
        continue;
      }

      final local = await txn.query(
        'hk_rule_sources',
        columns: ['id', 'is_active', 'updated_at', 'created_at'],
        where: 'id = ? OR url = ?',
        whereArgs: [sourceId, url],
        limit: 1,
      );
      if (local.isNotEmpty) {
        final localUpdated = (local.first['updated_at'] as num?)?.toInt() ?? (local.first['created_at'] as num?)?.toInt() ?? 0;
        if (checkUpdatedAt && localUpdated >= remoteUpdated && remoteUpdated > 0) continue;
        clean['id'] = local.first['id'];
        if (local.first['is_active'] == 1) clean['is_active'] = 1;
      } else if (hasLocalActive) {
        clean['is_active'] = 0;
      } else if (clean['is_active'] == 1) {
        hasLocalActive = true;
      }
      await txn.insert('hk_rule_sources', clean, conflictAlgorithm: ConflictAlgorithm.replace);
      merged++;
    }
    return merged;
  }
}
