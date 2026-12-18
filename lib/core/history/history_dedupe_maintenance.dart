import 'dart:async';
import 'package:sqflite/sqflite.dart';
import '../database/history_page.dart';
import '../database/history_page_loader.dart';
import '../database/resilient_table_loader.dart';
import 'history_dedupe_helper.dart';
import 'history_display_formatter.dart';

typedef HistoryDatabaseRunner = Future<T> Function<T>(
  Future<T> Function(Database db) action,
);

/// Scans lightweight rows in short database-lock windows, then merges old duplicates in chunks.
class HistoryDedupeMaintenance {
  final HistoryDatabaseRunner _runDb;

  const HistoryDedupeMaintenance(this._runDb);

  Future<List<Map<String, dynamic>>> load({int limit = 50}) async {
    final pageSize = limit.clamp(1, 5000).toInt();
    final groups = <String, List<Map<String, dynamic>>>{};
    final passthrough = <Map<String, dynamic>>[];
    HistoryCursor? cursor;
    var hasMore = true;
    while (hasMore) {
      final page = await _runDb((db) => HistoryPageLoader.load(
            db,
            limit: 200,
            before: cursor,
            includeExtraJson: false,
          ));
      for (final row in page.items) {
        _groupRow(groups, passthrough, row);
      }
      cursor = page.nextCursor;
      hasMore = page.hasMore;
      if (hasMore) await Future<void>.delayed(Duration.zero);
    }

    final kept = <Map<String, dynamic>>[...passthrough];
    for (final group in groups.values) {
      group.sort(_compareNewestFirst);
      kept.add(group.first);
      if (group.length > 1) await _mergeGroup(group);
    }
    kept.sort(_compareNewestFirst);
    final result = kept.take(pageSize).toList();
    await _hydrateVisibleExtras(result);
    return result;
  }

  void _groupRow(
    Map<String, List<Map<String, dynamic>>> groups,
    List<Map<String, dynamic>> passthrough,
    Map<String, dynamic> row,
  ) {
    final detailUrl = row['detail_url']?.toString() ?? '';
    if (HistoryDedupeHelper.isStandaloneAudio(
      mediaType: row['media_type']?.toString(),
      detailUrl: detailUrl,
    )) {
      passthrough.add(row);
      return;
    }
    final rule =
        HistoryDisplayFormatter.cleanText(row['rule_title']?.toString()).trim();
    final ruleGroup =
        HistoryDedupeHelper.isPlaceholderRule(rule) ? '' : rule.toLowerCase();
    final seriesKey = HistoryDedupeHelper.normalizeSeriesKey(
      row['series_title']?.toString(),
      episodeTitle: row['episode_title']?.toString(),
      ruleTitle: rule,
    );
    final detailKey = HistoryDedupeHelper.canonicalUrl(detailUrl);
    final key = seriesKey.isNotEmpty
        ? '$ruleGroup|s:$seriesKey'
        : (detailKey.isNotEmpty ? '$ruleGroup|d:$detailKey' : '');
    if (key.isEmpty) {
      passthrough.add(row);
      return;
    }
    final suffix = seriesKey.isNotEmpty ? '|s:$seriesKey' : '|d:$detailKey';
    var targetKey = key;
    if (ruleGroup.isEmpty) {
      targetKey = groups.keys.firstWhere(
        (candidate) => candidate.endsWith(suffix) && !candidate.startsWith('|'),
        orElse: () => key,
      );
    } else {
      final orphaned = groups.remove(suffix);
      if (orphaned != null) groups.putIfAbsent(key, () => []).addAll(orphaned);
    }
    groups.putIfAbsent(targetKey, () => []).add(row);
  }

  Future<void> _mergeGroup(List<Map<String, dynamic>> group) async {
    final winner = Map<String, dynamic>.from(group.first);
    final winnerId = (winner['id'] as num?)?.toInt();
    if (winnerId == null) return;
    for (final older in group.skip(1)) {
      HistoryDedupeHelper.fillMissingFromOlder(winner, older);
    }
    winner['extra_json'] = await _findFirstExtra(group);
    final expectedTime = (group.first['update_time'] as num?)?.toInt();
    final updated = await _runDb((db) => db.update(
          'hk_history',
          _mergedColumns(winner),
          where: 'id = ? AND update_time IS ?',
          whereArgs: [winnerId, expectedTime],
        ));
    if (updated == 0) return;
    await _deleteOlderRows(group.skip(1));
    group.first
      ..addAll(_mergedColumns(winner))
      ..['extra_json'] = winner['extra_json'];
  }

  Map<String, Object?> _mergedColumns(Map<String, dynamic> row) => {
        'rule_title': row['rule_title'],
        'series_title': row['series_title'],
        'detail_url': row['detail_url'],
        'pic_url': row['pic_url'],
        'media_type': row['media_type'],
        'extra_json': row['extra_json'] ?? '',
      };

  Future<String> _findFirstExtra(List<Map<String, dynamic>> group) async {
    final winnerId = (group.first['id'] as num?)?.toInt();
    if (winnerId == null) return '';
    var extra = (await _readExtras([winnerId]))[winnerId] ?? '';
    if (extra.trim().isNotEmpty) return extra;
    final olderIds = group
        .skip(1)
        .map((row) => (row['id'] as num?)?.toInt())
        .whereType<int>()
        .toList();
    for (var start = 0; start < olderIds.length; start += 25) {
      final ids = olderIds.sublist(
          start, start + 25 > olderIds.length ? olderIds.length : start + 25);
      final extras = await _readExtras(ids);
      extra = '';
      for (final id in ids) {
        final candidate = extras[id] ?? '';
        if (candidate.trim().isNotEmpty) {
          extra = candidate;
          break;
        }
      }
      if (extra.isNotEmpty) return extra;
    }
    return '';
  }

  Future<Map<int, String>> _readExtras(List<int> ids) async {
    if (ids.isEmpty) return const {};
    if (ids.length > 50) {
      final combined = <int, String>{};
      for (var start = 0; start < ids.length; start += 50) {
        final chunk = ids.sublist(
            start, start + 50 > ids.length ? ids.length : start + 50);
        combined.addAll(await _readExtras(chunk));
      }
      return combined;
    }
    return _runDb((db) async {
      final placeholders = List.filled(ids.length, '?').join(',');
      final rows = await ResilientTableLoader.queryHistorySafe(
        db,
        columns: const ['id', 'extra_json'],
        where: 'id IN ($placeholders)',
        whereArgs: ids,
      );
      return {
        for (final row in rows)
          if (row['id'] is num)
            (row['id'] as num).toInt(): row['extra_json']?.toString() ?? '',
      };
    });
  }

  Future<void> _deleteOlderRows(
      Iterable<Map<String, dynamic>> olderRows) async {
    final rows = olderRows.toList();
    for (var start = 0; start < rows.length; start += 100) {
      final chunk = rows.sublist(
          start, start + 100 > rows.length ? rows.length : start + 100);
      final clauses = <String>[];
      final args = <Object?>[];
      for (final row in chunk) {
        final id = row['id'];
        if (id == null) continue;
        clauses.add(
          '(id = ? AND update_time IS ? AND progress IS ? AND duration IS ?)',
        );
        args
          ..add(id)
          ..add(row['update_time'])
          ..add(row['progress'])
          ..add(row['duration']);
      }
      if (clauses.isEmpty) continue;
      await _runDb((db) => db.delete(
            'hk_history',
            where: clauses.join(' OR '),
            whereArgs: args,
          ));
      if (start + 100 < rows.length) await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> _hydrateVisibleExtras(List<Map<String, dynamic>> rows) async {
    final ids = rows
        .where((row) => !row.containsKey('extra_json'))
        .map((row) => (row['id'] as num?)?.toInt())
        .whereType<int>()
        .toList();
    final extras = await _readExtras(ids);
    for (final row in rows) {
      row.putIfAbsent(
          'extra_json', () => extras[(row['id'] as num?)?.toInt()] ?? '');
    }
  }

  int _compareNewestFirst(Map<String, dynamic> a, Map<String, dynamic> b) {
    final timeA = (a['update_time'] as num?)?.toInt() ?? 0;
    final timeB = (b['update_time'] as num?)?.toInt() ?? 0;
    final byTime = timeB.compareTo(timeA);
    if (byTime != 0) return byTime;
    return ((b['id'] as num?)?.toInt() ?? 0)
        .compareTo((a['id'] as num?)?.toInt() ?? 0);
  }
}
