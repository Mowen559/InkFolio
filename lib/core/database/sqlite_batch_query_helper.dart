import 'package:sqflite/sqflite.dart';

/// 基于字节预算与行数上限的 SQLite 分批查询辅助工具
///
/// 防止 Android `sqflite` 单次 `MethodChannel` 返回多行大文本（总和超数十 MB）
/// 时，在 `StandardMethodCodec.encodeSuccessEnvelope` 的 `ByteArrayOutputStream`
/// 连续倍增扩容触发 `OutOfMemoryError`。
class SqliteBatchQueryHelper {
  SqliteBatchQueryHelper._();

  /// 单批估算负载上限（900 KiB，远低于 Android 256MB 堆增长限制）
  static const int defaultMaxBatchBytes = 900 * 1024;
  static const int defaultMaxBatchRows = 25;
  static const int defaultRowOverheadBytes = 1024;
  static const int fallbackRowBytesEstimate = 32 * 1024;

  /// 将键列表与估算字节映射切片为有界批次
  static List<List<Object?>> partitionKeysByBudget(
    List<({Object? key, int bytes})> entries, {
    int maxBatchBytes = defaultMaxBatchBytes,
    int maxBatchRows = defaultMaxBatchRows,
    int rowOverheadBytes = defaultRowOverheadBytes,
  }) {
    if (entries.isEmpty) return const [];
    final batches = <List<Object?>>[];
    var currentBatch = <Object?>[];
    var currentBytes = 0;

    for (final entry in entries) {
      final est = (entry.bytes < 0 ? 0 : entry.bytes) + rowOverheadBytes;
      final exceedsBudget =
          currentBytes + est > maxBatchBytes || currentBatch.length >= maxBatchRows;
      if (currentBatch.isNotEmpty && exceedsBudget) {
        batches.add(currentBatch);
        currentBatch = <Object?>[];
        currentBytes = 0;
      }
      currentBatch.add(entry.key);
      currentBytes += est;
    }

    if (currentBatch.isNotEmpty) {
      batches.add(currentBatch);
    }
    return batches;
  }

  /// 按主键先探针估算单行字节数，再按字节预算分批回表查询完整列
  static Future<List<Map<String, dynamic>>> queryTableBatched(
    DatabaseExecutor db, {
    required String table,
    required String keyColumn,
    required List<String> sizeColumns,
    required bool Function(Object error) isTooBigError,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
    int? limit,
    int maxBatchBytes = defaultMaxBatchBytes,
    int maxBatchRows = defaultMaxBatchRows,
    Future<List<Map<String, dynamic>>> Function(List<Object?> batchKeys)?
        onBatchTooBig,
  }) async {
    final entries = await _probeOrderedKeysWithSizes(
      db,
      table: table,
      keyColumn: keyColumn,
      sizeColumns: sizeColumns,
      isTooBigError: isTooBigError,
      where: where,
      whereArgs: whereArgs,
      orderBy: orderBy,
      limit: limit,
    );
    if (entries.isEmpty) return const [];

    final batches = partitionKeysByBudget(
      entries,
      maxBatchBytes: maxBatchBytes,
      maxBatchRows: maxBatchRows,
    );

    final callerWantedKey = columns == null || columns.contains(keyColumn);
    final fetchColumns = columns == null
        ? null
        : (callerWantedKey ? columns : <String>[keyColumn, ...columns]);

    final results = <Map<String, dynamic>>[];
    for (final batchKeys in batches) {
      if (batchKeys.isEmpty) continue;
      final placeholders = List.filled(batchKeys.length, '?').join(',');
      List<Map<String, dynamic>> batchRows;
      try {
        batchRows = await db.query(
          table,
          columns: fetchColumns,
          where: '$keyColumn IN ($placeholders)',
          whereArgs: batchKeys,
        );
      } catch (e) {
        if (onBatchTooBig != null && isTooBigError(e)) {
          batchRows = await onBatchTooBig(batchKeys);
        } else {
          rethrow;
        }
      }
      _appendOrderedBatch(
        target: results,
        batchKeys: batchKeys,
        batchRows: batchRows,
        keyColumn: keyColumn,
        stripKeyColumn: !callerWantedKey,
      );
    }
    return results;
  }

  static Future<List<({Object? key, int bytes})>> _probeOrderedKeysWithSizes(
    DatabaseExecutor db, {
    required String table,
    required String keyColumn,
    required List<String> sizeColumns,
    required bool Function(Object error) isTooBigError,
    String? where,
    List<Object?>? whereArgs,
    String? orderBy,
    int? limit,
  }) async {
    final sizeExpr = sizeColumns.isEmpty
        ? '0'
        : sizeColumns.map((c) => 'COALESCE(length(CAST($c AS BLOB)), 0)').join(' + ');
    final sql = buildSelectSql(
      table,
      '$keyColumn AS _k, ($sizeExpr) AS _b',
      where: where,
      orderBy: orderBy,
      limit: limit,
    );

    try {
      final probeRows = await db.rawQuery(sql, whereArgs);
      return [
        for (final row in probeRows)
          if (row['_k'] != null)
            (key: row['_k'], bytes: (row['_b'] as num?)?.toInt() ?? 0),
      ];
    } catch (e) {
      if (isTooBigError(e)) rethrow;
      // 列名差异或虚拟表不兼容时，回退只查主键列并采用保守字节估算
      final keyRows = await db.query(
        table,
        columns: [keyColumn],
        where: where,
        whereArgs: whereArgs,
        orderBy: orderBy,
        limit: limit,
      );
      return [
        for (final row in keyRows)
          if (row[keyColumn] != null)
            (key: row[keyColumn], bytes: fallbackRowBytesEstimate),
      ];
    }
  }

  static void _appendOrderedBatch({
    required List<Map<String, dynamic>> target,
    required List<Object?> batchKeys,
    required List<Map<String, dynamic>> batchRows,
    required String keyColumn,
    required bool stripKeyColumn,
  }) {
    final byKey = <Object?, Map<String, dynamic>>{};
    final extras = <Map<String, dynamic>>[];
    for (final row in batchRows) {
      final k = row[keyColumn];
      if (k != null && !byKey.containsKey(k)) {
        byKey[k] = row;
      } else {
        extras.add(row);
      }
    }
    for (final key in batchKeys) {
      final row = byKey[key];
      if (row == null) continue;
      if (!stripKeyColumn) {
        target.add(row);
      } else {
        final copy = Map<String, dynamic>.from(row);
        copy.remove(keyColumn);
        target.add(copy);
      }
    }
    for (final row in extras) {
      if (!stripKeyColumn) {
        target.add(row);
      } else {
        final copy = Map<String, dynamic>.from(row);
        copy.remove(keyColumn);
        target.add(copy);
      }
    }
  }

  /// 构造通用 SELECT SQL 语句（供探针与降级分批查询共用）
  static String buildSelectSql(
    String table,
    String selectExpr, {
    String? where,
    String? orderBy,
    int? limit,
    int? offset,
  }) {
    final buf = StringBuffer('SELECT $selectExpr FROM $table');
    if (where != null && where.trim().isNotEmpty) {
      buf.write(' WHERE $where');
    }
    if (orderBy != null && orderBy.trim().isNotEmpty) {
      buf.write(' ORDER BY $orderBy');
    }
    if (limit != null) {
      buf.write(' LIMIT $limit');
    }
    if (offset != null) {
      buf.write(' OFFSET $offset');
    }
    return buf.toString();
  }
}
