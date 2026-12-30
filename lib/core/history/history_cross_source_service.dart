import 'package:sqflite/sqflite.dart';
import '../database/resilient_table_loader.dart';
import 'canonical_media_identity.dart';
import 'history_dedupe_helper.dart';
import 'history_episode_matcher.dart';
import 'history_resume_storage_helper.dart';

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

  /// 双写跨源最新观看集与单集断点索引（落实 1A/2A/3A/4A/5A；排除独立音频及泛化剧名）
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
    bool? completedOverride,
  }) async {
    if (isExcludedMedia(mediaType, detailUrl)) return;
    final work = CanonicalMediaIdentity.parseWorkAndSeason(seriesTitle, ruleTitle: ruleTitle);
    final seriesKey = work.workKey.isNotEmpty ? work.workKey : HistoryEpisodeMatcher.normalizeSeriesKey(seriesTitle, episodeTitle: episodeTitle, ruleTitle: ruleTitle);
    final epKey = HistoryEpisodeMatcher.normalizeEpisodeKey(episodeTitle, seriesSeason: work.season);
    if (seriesKey.isEmpty || epKey.isEmpty) return;

    final completed = completedOverride ?? CanonicalMediaIdentity.isEpisodeCompleted(progress: progress, duration: duration);
    final effectivePos = completed ? 0 : progress;
    final tmdbAlias = TmdbWorkAliasStore.instance.peekTmdbAlias(seriesKey);
    final scopeKeys = <String>[seriesKey, if (tmdbAlias != null && tmdbAlias != seriesKey) tmdbAlias];

    final isCompletionReset = completed || (duration > 30 && progress == 0);
    final shouldPersistPos = progress > 3 || allowResetProgress || isCompletionReset;
    if (shouldPersistPos) {
      final posPayload = HistoryResumeStorageHelper.encodePosPayload(progress: effectivePos, duration: duration, updateTime: updateTime, completed: completed);
      for (final sk in scopeKeys) {
        final posKey = HistoryEpisodeMatcher.seriesEpisodeStorageKey(sk, epKey);
        final prevSnap = HistoryResumeStorageHelper.decodePosPayload(await _readStorage(db, posKey, getVar: getVar));
        if (prevSnap != null && !completed && CanonicalMediaIdentity.shouldBlockCrossSourceLowOverwrite(incomingProgress: effectivePos, existingProgress: prevSnap.progress, isSameEpisode: true, allowReset: allowResetProgress)) {
          continue;
        }
        await _writeStorage(db, posKey, posPayload, updateTime, putVar: putVar);
      }
    }

    for (final sk in scopeKeys) {
      final latestKey = HistoryEpisodeMatcher.seriesLatestStorageKey(sk);
      final existing = HistoryEpisodeMatcher.decodeSeriesLatestPayload(await _readStorage(db, latestKey, getVar: getVar));
      final oldTs = (existing?['updateTime'] as num?)?.toInt() ?? 0;
      if (oldTs > updateTime) continue;

      final oldEpKey = existing != null ? HistoryEpisodeMatcher.normalizeEpisodeKey(existing['episodeKey']?.toString(), seriesSeason: work.season) : '';
      final isSameEp = oldEpKey.isNotEmpty && oldEpKey == epKey;
      final oldProg = (existing?['progress'] as num?)?.toInt() ?? 0;
      final oldDur = (existing?['duration'] as num?)?.toInt() ?? 0;

      if (!CanonicalMediaIdentity.shouldUpdatePrimarySeriesPointer(watchedSeconds: progress, isSameEpisode: isSameEp, completed: completed, allowReset: allowResetProgress, hasExistingPointer: existing != null && oldEpKey.isNotEmpty)) {
        continue;
      }

      var effProgress = effectivePos;
      var effDuration = duration;
      if (!completed && CanonicalMediaIdentity.shouldBlockCrossSourceLowOverwrite(incomingProgress: effProgress, existingProgress: oldProg, isSameEpisode: isSameEp, allowReset: allowResetProgress)) {
        effProgress = oldProg;
        if (effDuration <= 0 && oldDur > 0) effDuration = oldDur;
      } else if (!shouldPersistPos && isSameEp && oldProg > 3) {
        effProgress = oldProg;
        if (effDuration <= 0 && oldDur > 0) effDuration = oldDur;
      }

      final encoded = HistoryEpisodeMatcher.encodeSeriesLatestPayload(seriesTitle: seriesTitle.trim(), episodeTitle: episodeTitle.trim(), episodeKey: epKey, progress: effProgress, duration: effDuration, updateTime: updateTime, ruleTitle: ruleTitle.trim(), completed: completed);
      await _writeStorage(db, latestKey, encoded, updateTime, putVar: putVar);
    }
  }

  /// 读取跨源单集完整续播快照（兼容 `S1-E3` / 老键 `3` / TMDB 别名，并将回退扫库上限扩至 500）
  static Future<PlaybackResumeSnapshot?> readCrossSourceEpisodeSnapshot(
    DatabaseExecutor db, {
    Future<String?> Function(String)? getVar,
    required String seriesTitle,
    required String episodeTitle,
    String? ruleTitle,
  }) async {
    final work = CanonicalMediaIdentity.parseWorkAndSeason(seriesTitle, ruleTitle: ruleTitle);
    final seriesKey = work.workKey.isNotEmpty ? work.workKey : HistoryEpisodeMatcher.normalizeSeriesKey(seriesTitle, episodeTitle: episodeTitle, ruleTitle: ruleTitle);
    final epKey = HistoryEpisodeMatcher.normalizeEpisodeKey(episodeTitle, seriesSeason: work.season);
    if (seriesKey.isEmpty || epKey.isEmpty) return null;

    final tmdbAlias = await TmdbWorkAliasStore.instance.resolveTmdbAlias(seriesKey, getVar: getVar);
    final scopeKeys = <String>[seriesKey, if (tmdbAlias != null && tmdbAlias != seriesKey) tmdbAlias];
    final candidateEpKeys = CanonicalMediaIdentity.compatibleEpisodeKeys(epKey);

    PlaybackResumeSnapshot? best;
    for (final sk in scopeKeys) {
      for (final ek in candidateEpKeys) {
        final snap = HistoryResumeStorageHelper.decodePosPayload(await _readStorage(db, HistoryEpisodeMatcher.seriesEpisodeStorageKey(sk, ek), getVar: getVar));
        if (snap != null && (best == null || snap.updateTime > best.updateTime)) best = snap;
      }
    }
    if (best != null) return best;

    final rows = await ResilientTableLoader.queryHistorySafe(
      db,
      columns: ['rule_title', 'series_title', 'episode_title', 'detail_url', 'media_type', 'progress', 'duration', 'update_time'],
      orderBy: 'update_time DESC',
      limit: 500,
    );
    for (final row in rows) {
      if (isExcludedMedia(row['media_type']?.toString(), row['detail_url']?.toString())) continue;
      final rowKey = HistoryEpisodeMatcher.normalizeSeriesKey(
        row['series_title']?.toString(),
        episodeTitle: row['episode_title']?.toString(),
        ruleTitle: row['rule_title']?.toString(),
      );
      if (rowKey != seriesKey) continue;
      if (HistoryEpisodeMatcher.isSameEpisode(row['episode_title']?.toString(), episodeTitle, seriesSeason: work.season)) {
        final p = (row['progress'] as num?)?.toInt() ?? 0;
        final d = (row['duration'] as num?)?.toInt() ?? 0;
        final ts = (row['update_time'] as num?)?.toInt() ?? 0;
        return PlaybackResumeSnapshot(progress: p, duration: d, updateTime: ts);
      }
    }
    return null;
  }

  /// 读取跨源单集秒级进度与时间戳（兼容既有调用方）
  static Future<({int progress, int updateTime})?> readCrossSourceEpisodePos(
    DatabaseExecutor db, {
    Future<String?> Function(String)? getVar,
    required String seriesTitle,
    required String episodeTitle,
    String? ruleTitle,
  }) async {
    final snap = await readCrossSourceEpisodeSnapshot(
      db,
      getVar: getVar,
      seriesTitle: seriesTitle,
      episodeTitle: episodeTitle,
      ruleTitle: ruleTitle,
    );
    return snap != null ? (progress: snap.progress, updateTime: snap.updateTime) : null;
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

    final tmdbAlias = await TmdbWorkAliasStore.instance.resolveTmdbAlias(seriesKey, getVar: getVar);
    Map<String, dynamic>? latest = HistoryEpisodeMatcher.decodeSeriesLatestPayload(
      await _readStorage(db, HistoryEpisodeMatcher.seriesLatestStorageKey(seriesKey), getVar: getVar),
    );
    if (tmdbAlias != null && tmdbAlias != seriesKey) {
      final aliasLatest = HistoryEpisodeMatcher.decodeSeriesLatestPayload(
        await _readStorage(db, HistoryEpisodeMatcher.seriesLatestStorageKey(tmdbAlias), getVar: getVar),
      );
      if (aliasLatest != null &&
          ((aliasLatest['updateTime'] as num?)?.toInt() ?? 0) > ((latest?['updateTime'] as num?)?.toInt() ?? -1)) {
        latest = aliasLatest;
      }
    }

    Map<String, dynamic>? latestSeriesRow;
    final rows = await ResilientTableLoader.queryHistorySafe(
      db,
      columns: ['id', 'rule_title', 'series_title', 'episode_title', 'detail_url', 'pic_url', 'media_type', 'progress', 'duration', 'update_time'],
      orderBy: 'update_time DESC',
      limit: 500,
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
        'completed': latest['completed'] == true,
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
