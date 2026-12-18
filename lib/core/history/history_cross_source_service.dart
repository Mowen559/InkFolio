import 'package:sqflite/sqflite.dart';
import '../database/resilient_table_loader.dart';
import 'history_dedupe_helper.dart';
import 'history_episode_matcher.dart';

/// 跨源/跨线路统一剧集进度读写、三级回退查询与足迹折叠服务
class HistoryCrossSourceService {
  HistoryCrossSourceService._();

  static const Set<String> _audioTypes = {'audio', 'audiobook', 'music'};

  static bool isExcludedMedia(String? mediaType, String? detailUrl) {
    final t = (mediaType ?? '').trim().toLowerCase();
    if (_audioTypes.contains(t)) return true;
    return HistoryDedupeHelper.isStandaloneAudio(mediaType: t, detailUrl: detailUrl);
  }

  static Future<String?> _readStorage(
    DatabaseExecutor db,
    String key, {
    Future<String?> Function(String)? getVar,
  }) async {
    if (getVar != null) {
      try {
        return await getVar(key);
      } catch (_) {}
    }
    try {
      final rows = await db.query(
        'hk_storage',
        columns: ['storage_value'],
        where: 'storage_key = ?',
        whereArgs: [key],
        limit: 1,
      );
      if (rows.isNotEmpty) return rows.first['storage_value']?.toString();
    } catch (_) {}
    return null;
  }

  static Future<void> _writeStorage(
    DatabaseExecutor db,
    String key,
    String value,
    int now, {
    Future<void> Function(String, String)? putVar,
  }) async {
    if (putVar != null) {
      try {
        await putVar(key, value);
        return;
      } catch (_) {}
    }
    try {
      await db.insert(
        'hk_storage',
        {'storage_key': key, 'storage_value': value, 'update_time': now},
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {}
  }

  /// 双写跨源最新观看集与单集断点索引（排除独立音频及泛化剧名）
  static Future<void> writeSeriesProgress(
    DatabaseExecutor db, {
    Future<void> Function(String, String)? putVar,
    Future<String?> Function(String)? getVar,
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String detailUrl,
    required String mediaType,
    required int progress,
    required int duration,
    required int updateTime,
    bool allowResetProgress = false,
  }) async {
    if (isExcludedMedia(mediaType, detailUrl)) return;
    final seriesKey = HistoryEpisodeMatcher.normalizeSeriesKey(
      seriesTitle,
      episodeTitle: episodeTitle,
      ruleTitle: ruleTitle,
    );
    final epKey = HistoryEpisodeMatcher.normalizeEpisodeKey(episodeTitle);
    if (seriesKey.isEmpty || epKey.isEmpty) return;

    final isCompletionReset = duration > 30 && progress == 0;
    final shouldPersistPos = progress > 3 || allowResetProgress || isCompletionReset;
    if (shouldPersistPos) {
      final posKey = HistoryEpisodeMatcher.seriesEpisodeStorageKey(seriesKey, epKey);
      await _writeStorage(db, posKey, '$progress|$duration|$updateTime', updateTime, putVar: putVar);
    }

    final latestKey = HistoryEpisodeMatcher.seriesLatestStorageKey(seriesKey);
    final existing = HistoryEpisodeMatcher.decodeSeriesLatestPayload(
      await _readStorage(db, latestKey, getVar: getVar),
    );
    final oldTs = (existing?['updateTime'] as num?)?.toInt() ?? 0;
    if (oldTs > updateTime) return;

    var effProgress = progress;
    var effDuration = duration;
    if (!shouldPersistPos && existing != null) {
      final oldEpKey = existing['episodeKey']?.toString() ?? '';
      final oldProg = (existing['progress'] as num?)?.toInt() ?? 0;
      final oldDur = (existing['duration'] as num?)?.toInt() ?? 0;
      if (oldEpKey == epKey && oldProg > 3) {
        effProgress = oldProg;
        if (effDuration <= 0 && oldDur > 0) effDuration = oldDur;
      }
    }

    final encoded = HistoryEpisodeMatcher.encodeSeriesLatestPayload(
      seriesTitle: seriesTitle.trim(),
      episodeTitle: episodeTitle.trim(),
      episodeKey: epKey,
      progress: effProgress,
      duration: effDuration,
      updateTime: updateTime,
      ruleTitle: ruleTitle.trim(),
    );
    await _writeStorage(db, latestKey, encoded, updateTime, putVar: putVar);
  }

  /// 读取跨源单集秒级进度与时间戳（用于和本地 detail_url 单集缓存比较新旧）
  static Future<({int progress, int updateTime})?> readCrossSourceEpisodePos(
    DatabaseExecutor db, {
    Future<String?> Function(String)? getVar,
    required String seriesTitle,
    required String episodeTitle,
    String? ruleTitle,
  }) async {
    final seriesKey = HistoryEpisodeMatcher.normalizeSeriesKey(
      seriesTitle,
      episodeTitle: episodeTitle,
      ruleTitle: ruleTitle,
    );
    final epKey = HistoryEpisodeMatcher.normalizeEpisodeKey(episodeTitle);
    if (seriesKey.isEmpty || epKey.isEmpty) return null;

    final cached = await _readStorage(
      db,
      HistoryEpisodeMatcher.seriesEpisodeStorageKey(seriesKey, epKey),
      getVar: getVar,
    );
    if (cached != null && cached.isNotEmpty) {
      final parts = cached.split('|');
      final pos = int.tryParse(parts[0]);
      final ts = parts.length >= 3 ? (int.tryParse(parts[2]) ?? 0) : 0;
      if (pos != null) return (progress: pos, updateTime: ts);
    }

    // 兜底扫 hk_history 中同剧同集的记录
    final rows = await ResilientTableLoader.queryHistorySafe(
      db,
      columns: ['rule_title', 'series_title', 'episode_title', 'detail_url', 'media_type', 'progress', 'update_time'],
      orderBy: 'update_time DESC',
      limit: 120,
    );
    for (final row in rows) {
      if (isExcludedMedia(row['media_type']?.toString(), row['detail_url']?.toString())) continue;
      final rowKey = HistoryEpisodeMatcher.normalizeSeriesKey(
        row['series_title']?.toString(),
        episodeTitle: row['episode_title']?.toString(),
        ruleTitle: row['rule_title']?.toString(),
      );
      if (rowKey != seriesKey) continue;
      if (HistoryEpisodeMatcher.isSameEpisode(row['episode_title']?.toString(), episodeTitle)) {
        final p = (row['progress'] as num?)?.toInt() ?? 0;
        final ts = (row['update_time'] as num?)?.toInt() ?? 0;
        return (progress: p, updateTime: ts);
      }
    }
    return null;
  }

  /// 三级回退解析详情页续播目标：精确 detail_url → 同源同剧名 → 跨源最新进度
  static Future<Map<String, dynamic>?> resolveSeriesResume(
    DatabaseExecutor db, {
    Future<String?> Function(String)? getVar,
    String? ruleTitle,
    String? detailUrl,
    String? seriesTitle,
  }) async {
    final cleanDetail = (detailUrl ?? '').trim();
    Map<String, dynamic>? exactRow;
    if (cleanDetail.isNotEmpty && cleanDetail != 'hiker://empty') {
      final pure = cleanDetail.split('@rule=')[0].trim();
      final res = await db.query(
        'hk_history',
        where: 'detail_url = ? OR detail_url LIKE ?',
        whereArgs: [cleanDetail, '$pure%'],
        orderBy: 'update_time DESC',
        limit: 1,
      );
      if (res.isNotEmpty) exactRow = Map<String, dynamic>.from(res.first);
    }

    final effectiveSeries = (seriesTitle ?? '').trim().isNotEmpty
        ? seriesTitle!.trim()
        : (exactRow?['series_title']?.toString() ?? '');
    final seriesKey = HistoryEpisodeMatcher.normalizeSeriesKey(
      effectiveSeries,
      episodeTitle: exactRow?['episode_title']?.toString(),
      ruleTitle: ruleTitle,
    );
    if (seriesKey.isEmpty) return exactRow;

    final latest = HistoryEpisodeMatcher.decodeSeriesLatestPayload(
      await _readStorage(db, HistoryEpisodeMatcher.seriesLatestStorageKey(seriesKey), getVar: getVar),
    );

    Map<String, dynamic>? latestSeriesRow;
    final rows = await ResilientTableLoader.queryHistorySafe(
      db,
      columns: ['id', 'rule_title', 'series_title', 'episode_title', 'detail_url', 'pic_url', 'media_type', 'progress', 'duration', 'update_time'],
      orderBy: 'update_time DESC',
      limit: 120,
    );
    for (final row in rows) {
      if (isExcludedMedia(row['media_type']?.toString(), row['detail_url']?.toString())) continue;
      final rowKey = HistoryEpisodeMatcher.normalizeSeriesKey(
        row['series_title']?.toString(),
        episodeTitle: row['episode_title']?.toString(),
        ruleTitle: row['rule_title']?.toString(),
      );
      if (rowKey == seriesKey) {
        latestSeriesRow = Map<String, dynamic>.from(row);
        break;
      }
    }

    final exactTs = (exactRow?['update_time'] as num?)?.toInt() ?? -1;
    final rowTs = (latestSeriesRow?['update_time'] as num?)?.toInt() ?? -1;
    final latestTs = (latest?['updateTime'] as num?)?.toInt() ?? -1;

    if (latest != null && latestTs >= exactTs && latestTs >= rowTs) {
      final base = latestSeriesRow ?? exactRow ?? <String, dynamic>{};
      return {
        ...base,
        'series_title': latest['seriesTitle'] ?? base['series_title'] ?? effectiveSeries,
        'episode_title': latest['episodeTitle'] ?? base['episode_title'] ?? '',
        'episode_key': latest['episodeKey'] ?? '',
        'progress': latest['progress'] ?? base['progress'] ?? 0,
        'duration': latest['duration'] ?? base['duration'] ?? 0,
        'update_time': latestTs,
        'rule_title': latest['ruleTitle'] ?? base['rule_title'] ?? ruleTitle ?? '',
      };
    }
    return rowTs > exactTs ? latestSeriesRow : exactRow;
  }

  /// 批量预加载多剧集对应的跨源最新进度快照（用于历史列表折叠与水合）
  static Future<Map<String, Map<String, dynamic>>> loadLatestBySeries(
    DatabaseExecutor db,
    List<Map<String, dynamic>> rows,
  ) async {
    final keys = <String>{};
    for (final r in rows) {
      if (isExcludedMedia(r['media_type']?.toString(), r['detail_url']?.toString())) continue;
      final k = HistoryEpisodeMatcher.normalizeSeriesKey(
        r['series_title']?.toString(),
        episodeTitle: r['episode_title']?.toString(),
        ruleTitle: r['rule_title']?.toString(),
      );
      if (k.isNotEmpty) keys.add(k);
    }
    if (keys.isEmpty) return const {};

    final storageKeys = keys.map(HistoryEpisodeMatcher.seriesLatestStorageKey).toList();
    final out = <String, Map<String, dynamic>>{};
    try {
      final placeholders = List.filled(storageKeys.length, '?').join(',');
      final found = await db.query(
        'hk_storage',
        columns: ['storage_key', 'storage_value'],
        where: 'storage_key IN ($placeholders)',
        whereArgs: storageKeys,
      );
      for (final item in found) {
        final sk = item['storage_key']?.toString() ?? '';
        if (!sk.startsWith('play_series_latest:')) continue;
        final seriesKey = sk.substring('play_series_latest:'.length);
        final decoded = HistoryEpisodeMatcher.decodeSeriesLatestPayload(item['storage_value']?.toString());
        if (decoded != null) out[seriesKey] = decoded;
      }
    } catch (_) {}
    return out;
  }

  /// 「全部」未筛选视图：按非泛化剧名折叠多源卡片，主行绑定最新观看源并附带 `__altSourceCount` 与 `__foldedIds`
  static List<Map<String, dynamic>> foldAllHistoryRows(
    List<Map<String, dynamic>> rows,
    Map<String, Map<String, dynamic>> latestBySeries,
  ) {
    final out = <Map<String, dynamic>>[];
    final groupIndex = <String, int>{};
    final groupRules = <String, Set<String>>{};
    final groupIds = <String, List<int>>{};

    for (final raw in rows) {
      final row = Map<String, dynamic>.from(raw);
      final isAudio = isExcludedMedia(row['media_type']?.toString(), row['detail_url']?.toString());
      final seriesKey = isAudio
          ? ''
          : HistoryEpisodeMatcher.normalizeSeriesKey(
              row['series_title']?.toString(),
              episodeTitle: row['episode_title']?.toString(),
              ruleTitle: row['rule_title']?.toString(),
            );
      if (seriesKey.isEmpty) {
        out.add(row);
        continue;
      }
      final rowId = (row['id'] as num?)?.toInt();
      final rule = (row['rule_title']?.toString() ?? '').trim();
      final existingPos = groupIndex[seriesKey];
      if (existingPos == null) {
        final hydrated = _hydrateWithLatest(row, seriesKey, latestBySeries[seriesKey]);
        hydrated['__seriesKey'] = seriesKey;
        if (rowId != null) groupIds[seriesKey] = [rowId];
        groupRules[seriesKey] = {if (rule.isNotEmpty) rule};
        groupIndex[seriesKey] = out.length;
        out.add(hydrated);
      } else {
        if (rowId != null) groupIds.putIfAbsent(seriesKey, () => []).add(rowId);
        if (rule.isNotEmpty) groupRules.putIfAbsent(seriesKey, () => {}).add(rule);
        final primary = out[existingPos];
        final altCount = (groupRules[seriesKey]!.length - 1).clamp(0, 99);
        if (altCount > 0) primary['__altSourceCount'] = altCount;
        primary['__foldedIds'] = List<int>.from(groupIds[seriesKey] ?? const []);
      }
    }
    return out;
  }

  /// 按「来源」筛选视图：保留该源记录并用全网最新剧集/进度水合显示
  static List<Map<String, dynamic>> hydrateFilteredRows(
    List<Map<String, dynamic>> rows,
    Map<String, Map<String, dynamic>> latestBySeries,
  ) {
    return rows.map((raw) {
      final row = Map<String, dynamic>.from(raw);
      if (isExcludedMedia(row['media_type']?.toString(), row['detail_url']?.toString())) {
        return row;
      }
      final seriesKey = HistoryEpisodeMatcher.normalizeSeriesKey(
        row['series_title']?.toString(),
        episodeTitle: row['episode_title']?.toString(),
        ruleTitle: row['rule_title']?.toString(),
      );
      return seriesKey.isEmpty ? row : _hydrateWithLatest(row, seriesKey, latestBySeries[seriesKey]);
    }).toList();
  }

  static Map<String, dynamic> _hydrateWithLatest(
    Map<String, dynamic> row,
    String seriesKey,
    Map<String, dynamic>? latest,
  ) {
    final copy = Map<String, dynamic>.from(row);
    copy['__seriesKey'] = seriesKey;
    if (latest == null) return copy;
    final rowTs = (copy['update_time'] as num?)?.toInt() ?? 0;
    final latestTs = (latest['updateTime'] as num?)?.toInt() ?? 0;
    if (latestTs > rowTs) {
      final ep = (latest['episodeTitle']?.toString() ?? '').trim();
      if (ep.isNotEmpty) copy['episode_title'] = ep;
      copy['progress'] = latest['progress'] ?? copy['progress'] ?? 0;
      if (((latest['duration'] as num?)?.toInt() ?? 0) > 0) {
        copy['duration'] = latest['duration'];
      }
    }
    return copy;
  }

  /// 清理某规范化剧名对应的全源进度索引与全部 `hk_history` 行
  static Future<List<Map<String, dynamic>>> findRowsBySeriesKey(
    DatabaseExecutor db,
    String seriesKey,
  ) async {
    if (seriesKey.isEmpty) return const [];
    final all = await ResilientTableLoader.queryHistorySafe(
      db,
      columns: ['id', 'rule_title', 'series_title', 'episode_title', 'detail_url', 'media_type'],
    );
    return all.where((row) {
      if (isExcludedMedia(row['media_type']?.toString(), row['detail_url']?.toString())) return false;
      final k = HistoryEpisodeMatcher.normalizeSeriesKey(
        row['series_title']?.toString(),
        episodeTitle: row['episode_title']?.toString(),
        ruleTitle: row['rule_title']?.toString(),
      );
      return k == seriesKey;
    }).toList();
  }

  static Future<void> clearSeriesStorageKeys(DatabaseExecutor db, String seriesKey) async {
    if (seriesKey.isEmpty) return;
    try {
      await db.delete(
        'hk_storage',
        where: 'storage_key = ? OR storage_key LIKE ?',
        whereArgs: [
          HistoryEpisodeMatcher.seriesLatestStorageKey(seriesKey),
          'play_series_pos:$seriesKey#%',
        ],
      );
    } catch (_) {}
  }
}
