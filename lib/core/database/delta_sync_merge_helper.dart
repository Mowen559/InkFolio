import 'package:sqflite/sqflite.dart';
import '../history/history_dedupe_helper.dart';
import '../sync/webdav_restore_helper.dart';
import 'sync_timestamp_helper.dart';
import 'sync_tombstone_helper.dart';

/// 多端快照导入与增量合流共享的逐表 LWW + 墓碑归并助手
class DeltaSyncMergeHelper {
  DeltaSyncMergeHelper._();

  static Future<int> upsertRules(
    Transaction txn,
    List<dynamic> rawUpserts, {
    required bool respectTombstones,
    required bool rejectOnTie,
    bool ignoreRowErrors = false,
  }) async {
    if (rawUpserts.isEmpty) return 0;
    var merged = 0;
    final validCols = await WebDavRestoreHelper.getTableColumns(txn, 'hk_rules');
    final queryCols = <String>[
      'id',
      if (validCols.contains('updated_at')) 'updated_at',
      if (validCols.contains('create_time')) 'create_time',
      if (validCols.contains('version')) 'version',
    ];
    for (final raw in rawUpserts) {
      if (raw is! Map) continue;
      final clean = WebDavRestoreHelper.cleanRuleItem(raw, validCols);
      if (clean == null) continue;
      try {
        final ruleId = clean['id']!.toString();
        final title = clean['title']!.toString();
        final remoteUpdated = SyncTimestampHelper.pickTimestamp(raw, const ['updated_at', 'create_time']);
        if (respectTombstones &&
            await SyncTombstoneHelper.isSupersededByTombstone(
              txn,
              'hk_rules',
              ruleId,
              remoteUpdated,
              entityTitle: title,
            )) {
          continue;
        }
        final local = await txn.query(
          'hk_rules',
          columns: queryCols,
          where: 'id = ? OR title = ?',
          whereArgs: [ruleId, title],
          limit: 1,
        );
        if (local.isNotEmpty) {
          final localUpdated = SyncTimestampHelper.pickTimestamp(local.first, const ['updated_at', 'create_time']);
          final localVer = local.first['version']?.toString() ?? '';
          final remoteVer = (clean['version'] ?? raw['version'])?.toString() ?? '';
          if (SyncTimestampHelper.shouldRejectRemoteRule(
            localUpdated: localUpdated,
            remoteUpdated: remoteUpdated,
            localVersion: localVer,
            remoteVersion: remoteVer,
            rejectOnTie: rejectOnTie,
          )) {
            continue;
          }
          clean['id'] = local.first['id'];
        }
        await txn.insert('hk_rules', clean, conflictAlgorithm: ConflictAlgorithm.replace);
        merged++;
      } catch (_) {
        if (!ignoreRowErrors) rethrow;
      }
    }
    return merged;
  }

  static Future<int> upsertStorage(
    Transaction txn,
    List<dynamic> rawUpserts, {
    bool ignoreRowErrors = false,
  }) async {
    if (rawUpserts.isEmpty) return 0;
    var merged = 0;
    final validCols = await WebDavRestoreHelper.getTableColumns(txn, 'hk_storage');
    final storageQueryCols = <String>[
      'storage_key',
      if (validCols.contains('updated_at')) 'updated_at',
      if (validCols.contains('update_time')) 'update_time',
    ];
    for (final raw in rawUpserts) {
      if (raw is! Map) continue;
      final clean = WebDavRestoreHelper.cleanStorageItem(raw, validCols);
      if (clean == null) continue;
      try {
        final key = clean['storage_key']?.toString() ?? '';
        final remoteTs = SyncTimestampHelper.maxTimestamp(raw, const ['updated_at', 'update_time', 'updateTime']);
        final local = await txn.query(
          'hk_storage',
          columns: storageQueryCols,
          where: 'storage_key = ?',
          whereArgs: [key],
          limit: 1,
        );
        if (local.isNotEmpty) {
          final localTs = SyncTimestampHelper.maxTimestamp(local.first, const ['updated_at', 'update_time']);
          if (localTs > 0 && (remoteTs <= 0 || localTs >= remoteTs)) continue;
        }
        await txn.insert('hk_storage', clean, conflictAlgorithm: ConflictAlgorithm.replace);
        merged++;
      } catch (_) {
        if (!ignoreRowErrors) rethrow;
      }
    }
    return merged;
  }

  static Future<int> upsertFavorites(
    Transaction txn,
    List<dynamic> rawUpserts, {
    required bool respectTombstones,
    required bool checkLocalUpdatedAt,
    bool ignoreRowErrors = false,
  }) async {
    if (rawUpserts.isEmpty) return 0;
    var merged = 0;
    final validCols = await WebDavRestoreHelper.getTableColumns(txn, 'hk_favorites');
    for (final raw in rawUpserts) {
      if (raw is! Map) continue;
      final clean = WebDavRestoreHelper.cleanFavoriteItem(raw, validCols);
      if (clean == null) continue;
      try {
        final favId = clean['id']!.toString();
        final detailUrl = clean['detail_url']?.toString() ?? '';
        final remoteUpdated = SyncTimestampHelper.pickTimestamp(raw, const ['updated_at', 'create_time']);
        if (respectTombstones &&
            await SyncTombstoneHelper.isSupersededByTombstone(
              txn,
              'hk_favorites',
              favId,
              remoteUpdated,
              entityTitle: detailUrl,
            )) {
          continue;
        }
        if (checkLocalUpdatedAt) {
          final local = await txn.query(
            'hk_favorites',
            columns: ['id', 'updated_at', 'create_time'],
            where: 'id = ? OR detail_url = ?',
            whereArgs: [favId, detailUrl],
            limit: 1,
          );
          if (local.isNotEmpty) {
            final localUpdated = SyncTimestampHelper.pickTimestamp(local.first, const ['updated_at', 'create_time']);
            if (localUpdated > 0 && (remoteUpdated <= 0 || localUpdated >= remoteUpdated)) continue;
            clean['id'] = local.first['id'];
          }
        }
        await txn.insert('hk_favorites', clean, conflictAlgorithm: ConflictAlgorithm.replace);
        merged++;
      } catch (_) {
        if (!ignoreRowErrors) rethrow;
      }
    }
    return merged;
  }

  static Future<int> upsertHistory(
    Transaction txn,
    List<dynamic> rawUpserts, {
    required bool respectTombstones,
    required bool skipIfOlder,
    required bool preserveForwardProgressWithin12h,
    bool ignoreRowErrors = false,
  }) async {
    if (rawUpserts.isEmpty) return 0;
    var merged = 0;
    final validCols = await WebDavRestoreHelper.getTableColumns(txn, 'hk_history');
    for (final raw in rawUpserts) {
      if (raw is! Map) continue;
      final clean = WebDavRestoreHelper.cleanHistoryItem(raw, validCols);
      if (clean == null) continue;
      try {
        final ruleTitle = clean['rule_title']?.toString() ?? '';
        final detailUrl = clean['detail_url']?.toString() ?? '';
        final seriesTitle = clean['series_title']?.toString() ?? '';
        if (ruleTitle.isEmpty && detailUrl.isEmpty && seriesTitle.isEmpty) continue;
        final remoteUpdated = SyncTimestampHelper.pickTimestamp(clean, const ['updated_at', 'update_time']);
        if (respectTombstones &&
            detailUrl.isNotEmpty &&
            await SyncTombstoneHelper.isSupersededByTombstone(
              txn,
              'hk_history',
              detailUrl,
              remoteUpdated,
              entityTitle: ruleTitle,
            )) {
          continue;
        }
        if (await HistoryDedupeHelper.upsertDeduplicatedHistory(
          txn,
          clean,
          skipIfOlder: skipIfOlder,
          preserveForwardProgressWithin12h: preserveForwardProgressWithin12h,
        )) {
          merged++;
        }
      } catch (_) {
        if (!ignoreRowErrors) rethrow;
      }
    }
    return merged;
  }

  static Future<int> upsertRuleSources(
    Transaction txn,
    List<Map<String, dynamic>> upserts, {
    bool checkUpdatedAt = true,
    bool respectTombstones = true,
  }) async {
    if (upserts.isEmpty) return 0;
    var merged = 0;
    final validCols = await WebDavRestoreHelper.getTableColumns(txn, 'hk_rule_sources');
    final activeRows = await txn.query('hk_rule_sources', columns: ['id'], where: 'is_active = 1', limit: 1);
    var hasLocalActive = activeRows.isNotEmpty;
    for (final s in upserts) {
      final clean = WebDavRestoreHelper.cleanRuleSourceItem(s, validCols);
      if (clean == null) continue;
      final sourceId = clean['id']!.toString();
      final url = clean['url']!.toString();
      final remoteUpdated = SyncTimestampHelper.pickTimestamp(s, const ['updated_at', 'created_at']);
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
        final localUpdated = SyncTimestampHelper.pickTimestamp(local.first, const ['updated_at', 'created_at']);
        if (checkUpdatedAt && localUpdated > 0 && (remoteUpdated <= 0 || localUpdated >= remoteUpdated)) continue;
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
