import 'package:sqflite/sqflite.dart';
import 'history_page.dart';
import 'resilient_table_loader.dart';

/// Bounded keyset pagination for newest-first playback history.
class HistoryPageLoader {
  HistoryPageLoader._();

  static const int defaultPageSize = 50;
  static const int maxPageSize = 200;
  static const List<String> _columns = [
    'id',
    'rule_title',
    'series_title',
    'episode_title',
    'detail_url',
    'video_url',
    'pic_url',
    'media_type',
    'source_url',
    'extra_json',
    'progress',
    'duration',
    'update_time',
  ];

  static Future<HistoryPage> load(
    DatabaseExecutor db, {
    int limit = defaultPageSize,
    HistoryCursor? before,
    bool includeExtraJson = true,
  }) async {
    final pageSize = limit.clamp(1, maxPageSize).toInt();
    final columns = includeExtraJson
        ? _columns
        : _columns.where((column) => column != 'extra_json').toList();
    if (before?.nullBucket == true) {
      final rows = await _query(
        db,
        columns,
        pageSize + 1,
        where: 'update_time IS NULL AND id < ?',
        whereArgs: [before!.id],
      );
      return _createPage(rows, pageSize, rows.length > pageSize);
    }

    final where = before == null
        ? 'update_time IS NOT NULL'
        : 'update_time IS NOT NULL AND '
            '(update_time < ? OR (update_time = ? AND id < ?))';
    final args = before == null
        ? null
        : <Object?>[before.updateTime, before.updateTime, before.id];
    final nonNullRows = await _query(
      db,
      columns,
      pageSize + 1,
      where: where,
      whereArgs: args,
    );
    if (nonNullRows.length > pageSize) {
      return _createPage(nonNullRows, pageSize, true);
    }

    final remaining = pageSize - nonNullRows.length;
    if (remaining == 0) {
      final nullProbe = await _query(
        db,
        const ['id'],
        1,
        where: 'update_time IS NULL',
      );
      return _createPage(nonNullRows, pageSize, nullProbe.isNotEmpty);
    }
    final nullRows = await _query(
      db,
      columns,
      remaining + 1,
      where: 'update_time IS NULL',
    );
    final items = [...nonNullRows, ...nullRows.take(remaining)];
    return _createPage(items, pageSize, nullRows.length > remaining);
  }

  static Future<List<Map<String, dynamic>>> _query(
    DatabaseExecutor db,
    List<String> columns,
    int limit, {
    required String where,
    List<Object?>? whereArgs,
  }) =>
      ResilientTableLoader.queryHistorySafe(
        db,
        columns: columns,
        where: where,
        whereArgs: whereArgs,
        orderBy: 'update_time DESC, id DESC',
        limit: limit,
      );

  static HistoryPage _createPage(
    List<Map<String, dynamic>> fetched,
    int limit,
    bool hasMore,
  ) {
    final items = fetched.take(limit).map(Map<String, dynamic>.from).toList();
    final last = items.isEmpty ? null : items.last;
    final updateTime = (last?['update_time'] as num?)?.toInt();
    final cursor = last == null
        ? null
        : HistoryCursor(
            updateTime: updateTime,
            id: (last['id'] as num).toInt(),
            nullBucket: updateTime == null,
          );
    return HistoryPage(items: items, nextCursor: cursor, hasMore: hasMore);
  }
}
