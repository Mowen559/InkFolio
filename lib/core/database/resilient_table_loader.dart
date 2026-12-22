import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'rule_dao_resilient_loader.dart';
import 'sqlite_batch_query_helper.dart';

/// `hk_history` / `hk_favorites` / `hk_storage` 抗 SQLite `CursorWindow` 超大行容错查询与裁剪工具
class ResilientTableLoader {
  ResilientTableLoader._();

  static const int maxHistoryExtraJsonBytes = 262144;
  static const int _maxHistoryUrlFieldBytes = 65536;

  static const Map<String, int> _historyBoundedColumns = {
    'extra_json': maxHistoryExtraJsonBytes,
    'pic_url': _maxHistoryUrlFieldBytes,
    'video_url': _maxHistoryUrlFieldBytes,
    'source_url': _maxHistoryUrlFieldBytes,
    'detail_url': _maxHistoryUrlFieldBytes,
  };

  /// 对 `hk_history` 执行按字节预算分批 + 抗 `CursorWindow` 查询：
  /// 常规查询按行字节估算分批提取（防多行累加 OOM），命中 `Row too big` 时降级为裁剪投影与逐行恢复。
  static Future<List<Map<String, dynamic>>> queryHistorySafe(
    DatabaseExecutor db, {
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
    int? limit,
    int maxBatchBytes = SqliteBatchQueryHelper.defaultMaxBatchBytes,
  }) async {
    try {
      return await SqliteBatchQueryHelper.queryTableBatched(
        db,
        table: 'hk_history',
        keyColumn: 'id',
        sizeColumns: const ['extra_json', 'pic_url', 'source_url', 'video_url', 'detail_url'],
        isTooBigError: RuleDaoResilientLoader.isCursorWindowOrTooBigError,
        columns: columns,
        where: where,
        whereArgs: whereArgs,
        orderBy: orderBy,
        limit: limit,
        maxBatchBytes: maxBatchBytes,
      );
    } catch (e) {
      if (!RuleDaoResilientLoader.isCursorWindowOrTooBigError(e)) rethrow;
      debugPrint('[ResilientTableLoader] hk_history 命中 CursorWindow 上限，启动降级读取: $e');
      return _loadHistoryBoundedFallback(
        db,
        where: where,
        whereArgs: whereArgs,
        orderBy: orderBy,
        limit: limit,
      );
    }
  }

  /// 对 `hk_favorites` 执行按字节预算分批 + 抗 `CursorWindow` 查询，防止超长封面或详情字段阻断收藏加载
  static Future<List<Map<String, dynamic>>> queryFavoritesSafe(
    DatabaseExecutor db, {
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
    int maxBatchBytes = SqliteBatchQueryHelper.defaultMaxBatchBytes,
  }) async {
    try {
      return await SqliteBatchQueryHelper.queryTableBatched(
        db,
        table: 'hk_favorites',
        keyColumn: 'id',
        sizeColumns: const ['pic_url', 'detail_url', 'title'],
        isTooBigError: RuleDaoResilientLoader.isCursorWindowOrTooBigError,
        columns: columns,
        where: where,
        whereArgs: whereArgs,
        orderBy: orderBy,
        maxBatchBytes: maxBatchBytes,
      );
    } catch (e) {
      if (!RuleDaoResilientLoader.isCursorWindowOrTooBigError(e)) rethrow;
      debugPrint('[ResilientTableLoader] hk_favorites 命中 CursorWindow 上限，启动安全分页投影: $e');
      final cols = await _resolveTableColumns(db, 'hk_favorites');
      if (cols.isEmpty) return const [];
      final selectSql = cols.map((c) {
        if (c == 'pic_url' || c == 'detail_url') {
          return _boundedTextExpr(c, _maxHistoryUrlFieldBytes);
        }
        return '"$c"';
      }).join(', ');
      return _queryPagedFallback(
        db,
        table: 'hk_favorites',
        selectSql: selectSql,
        where: where,
        whereArgs: whereArgs,
        orderBy: orderBy,
        pageSize: 20,
      );
    }
  }

  /// 对 `hk_storage` 执行按字节预算分批 + 抗 `CursorWindow` 查询：单键超过 2MB 时按主键逐行隔离跳过并保留其余键值
  static Future<List<Map<String, dynamic>>> queryStorageSafe(
    DatabaseExecutor db, {
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    int maxBatchBytes = SqliteBatchQueryHelper.defaultMaxBatchBytes,
  }) async {
    try {
      return await SqliteBatchQueryHelper.queryTableBatched(
        db,
        table: 'hk_storage',
        keyColumn: 'storage_key',
        sizeColumns: const ['storage_value'],
        isTooBigError: RuleDaoResilientLoader.isCursorWindowOrTooBigError,
        columns: columns,
        where: where,
        whereArgs: whereArgs,
        maxBatchBytes: maxBatchBytes,
      );
    } catch (e) {
      if (!RuleDaoResilientLoader.isCursorWindowOrTooBigError(e)) rethrow;
      debugPrint('[ResilientTableLoader] hk_storage 命中 CursorWindow 上限，切换逐键安全加载: $e');
      return _loadStorageKeyByKey(db, where: where, whereArgs: whereArgs);
    }
  }

  /// 限制落库前 `hk_history.extra_json` 体积，防止超大选集/扩展上下文写爆单行 2MB 上限
  static String clampHistoryExtraJson(
    String rawExtra, {
    int maxBytes = maxHistoryExtraJsonBytes,
  }) {
    final trimmed = rawExtra.trim();
    if (trimmed.isEmpty) return '';
    if (utf8.encode(trimmed).length <= maxBytes) return trimmed;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) {
        final compact = <String, dynamic>{};
        for (final key in const ['mediaType', 'episodeIndex', 'sourceUrl']) {
          if (decoded.containsKey(key) && decoded[key] != null) {
            compact[key] = decoded[key];
          }
        }
        final encoded = jsonEncode(compact);
        if (utf8.encode(encoded).length <= maxBytes) return encoded;
      }
    } catch (_) {}
    return '';
  }

  static Future<List<Map<String, dynamic>>> _loadHistoryBoundedFallback(
    DatabaseExecutor db, {
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
    int? limit,
  }) async {
    final cols = await _resolveTableColumns(db, 'hk_history');
    if (cols.isEmpty) return const [];
    final selectSql = cols.map((c) {
      final cap = _historyBoundedColumns[c];
      return cap != null ? _boundedTextExpr(c, cap) : '"$c"';
    }).join(', ');

    try {
      return await _queryPagedFallback(
        db,
        table: 'hk_history',
        selectSql: selectSql,
        where: where,
        whereArgs: whereArgs,
        orderBy: orderBy,
        limit: limit,
        pageSize: 8,
      );
    } catch (e) {
      if (!RuleDaoResilientLoader.isCursorWindowOrTooBigError(e)) rethrow;
      if (!cols.contains('id')) return const [];
      return _loadHistoryRowByRow(
        db,
        selectSql: selectSql,
        where: where,
        whereArgs: whereArgs,
        orderBy: orderBy,
        limit: limit,
      );
    }
  }

  static Future<List<Map<String, dynamic>>> _loadHistoryRowByRow(
    DatabaseExecutor db, {
    required String selectSql,
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
    int? limit,
  }) async {
    final idRows = await db.query(
      'hk_history',
      columns: ['id'],
      where: where,
      whereArgs: whereArgs,
      orderBy: orderBy,
      limit: limit,
    );
    final result = <Map<String, dynamic>>[];
    for (final idRow in idRows) {
      final id = idRow['id'];
      if (id == null) continue;
      try {
        final rows = await db.rawQuery(
          'SELECT $selectSql FROM hk_history WHERE id = ? LIMIT 1',
          [id],
        );
        if (rows.isNotEmpty) result.add(rows.first);
      } catch (e) {
        if (!RuleDaoResilientLoader.isCursorWindowOrTooBigError(e)) rethrow;
        debugPrint('[ResilientTableLoader] 跳过单行仍超限的 hk_history id=$id: $e');
      }
    }
    return result;
  }

  static Future<List<Map<String, dynamic>>> _loadStorageKeyByKey(
    DatabaseExecutor db, {
    String? where,
    List<Object?>? whereArgs,
  }) async {
    final keyRows = await db.query(
      'hk_storage',
      columns: ['storage_key'],
      where: where,
      whereArgs: whereArgs,
    );
    final result = <Map<String, dynamic>>[];
    for (final row in keyRows) {
      final key = row['storage_key']?.toString() ?? '';
      if (key.isEmpty) continue;
      try {
        final items = await db.query(
          'hk_storage',
          where: 'storage_key = ?',
          whereArgs: [key],
          limit: 1,
        );
        if (items.isNotEmpty) result.add(items.first);
      } catch (e) {
        if (!RuleDaoResilientLoader.isCursorWindowOrTooBigError(e)) rethrow;
        debugPrint('[ResilientTableLoader] 跳过超限 hk_storage key=$key: $e');
        if (key.startsWith('dsl_swr_v1_')) {
          try {
            await db.delete('hk_storage', where: 'storage_key = ?', whereArgs: [key]);
            debugPrint('[ResilientTableLoader] 已自动清理可重建超限缓存 key=$key');
          } catch (_) {}
        }
      }
    }
    return result;
  }

  static Future<List<String>> _resolveTableColumns(DatabaseExecutor db, String table) async {
    final info = await db.rawQuery('PRAGMA table_info($table)');
    return info
        .map((c) => c['name']?.toString() ?? '')
        .where((c) => c.isNotEmpty)
        .toList();
  }

  static String _boundedTextExpr(String column, int maxBytes) =>
      "CASE WHEN COALESCE(length(CAST(\"$column\" AS BLOB)), 0) <= $maxBytes THEN \"$column\" ELSE '' END AS \"$column\"";

  static Future<List<Map<String, dynamic>>> _queryPagedFallback(
    DatabaseExecutor db, {
    required String table,
    required String selectSql,
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
    int? limit,
    int pageSize = 15,
  }) async {
    final results = <Map<String, dynamic>>[];
    var offset = 0;
    while (true) {
      final remaining = limit == null ? pageSize : limit - results.length;
      if (remaining <= 0) break;
      final pageLimit = math.min(pageSize, remaining);
      final sql = SqliteBatchQueryHelper.buildSelectSql(
        table,
        selectSql,
        where: where,
        orderBy: orderBy,
        limit: pageLimit,
        offset: offset,
      );
      final batch = await db.rawQuery(sql, whereArgs);
      if (batch.isEmpty) break;
      results.addAll(batch);
      if (batch.length < pageLimit) break;
      offset += batch.length;
    }
    return results;
  }
}
