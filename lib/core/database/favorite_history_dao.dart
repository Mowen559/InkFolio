import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../history/history_cross_source_service.dart';
import '../history/history_dedupe_helper.dart';
import '../history/history_episode_snapshot.dart';
import 'resilient_table_loader.dart';

part 'favorite_history_recording_part.dart';

/// 收藏、播放足迹历史与断点续播查询 (hk_favorites / hk_history) 数据访问对象
class FavoriteHistoryDao {
  final Future<Database> Function() _getDb;
  final VoidCallback? onUserDataChanged;
  final VoidCallback? onUrgentUserDataChanged;
  final Future<void> Function(String key, String value)? _putVar;
  final Future<String?> Function(String key)? _getVar;
  final Future<String> Function()? _getDeviceId;

  const FavoriteHistoryDao(
    this._getDb, {
    this.onUserDataChanged,
    this.onUrgentUserDataChanged,
    Future<void> Function(String key, String value)? putVar,
    Future<String?> Function(String key)? getVar,
    Future<String> Function()? getDeviceId,
  })  : _putVar = putVar,
        _getVar = getVar,
        _getDeviceId = getDeviceId;

  // ==========================================
  // --- 1. 播放足迹历史 ---
  // ==========================================

  /// 播放途中轻量更新足迹秒级进度与单集断点
  Future<void> updateHistoryProgress({
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String detailUrl,
    required int progress,
    int duration = 0,
  }) async {
    if (progress <= 3) return;
    final db = await _getDb();
    final effectiveDetail = detailUrl.trim(), effectiveRule = ruleTitle.trim();
    final hasDetail = HistoryDedupeHelper.isRealDetailUrl(effectiveDetail);
    final norm = HistoryDedupeHelper.normalizeIncomingTitles(
      seriesTitle: seriesTitle,
      episodeTitle: episodeTitle,
      ruleTitle: effectiveRule,
      isStandaloneAudio: !hasDetail,
    );
    final ep =
        norm.episodeTitle.isNotEmpty ? norm.episodeTitle : episodeTitle.trim();
    final series =
        norm.seriesTitle.isNotEmpty ? norm.seriesTitle : seriesTitle.trim();
    final saved = (duration > 30 &&
            (progress / duration >= 0.92 || (duration - progress) <= 15))
        ? 0
        : progress;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'hk_history',
      {
        'progress': saved,
        if (duration > 0) 'duration': duration,
        if (ep.isNotEmpty) 'episode_title': ep,
        'update_time': now
      },
      where: hasDetail
          ? 'detail_url = ? AND rule_title = ?'
          : 'series_title = ? AND episode_title = ? AND rule_title = ?',
      whereArgs: hasDetail
          ? [effectiveDetail, effectiveRule]
          : [series, ep, effectiveRule],
    );
    final putVar = _putVar;
    if (hasDetail && ep.isNotEmpty && putVar != null) {
      await putVar('play_pos:$effectiveDetail#${_cleanTitleText(ep)}',
              '$saved|$duration|$now')
          .catchError((_) {});
    }
    await HistoryCrossSourceService.writeSeriesProgress(
      db,
      putVar: putVar,
      getVar: _getVar,
      ruleTitle: effectiveRule,
      seriesTitle: series,
      episodeTitle: ep,
      detailUrl: effectiveDetail,
      mediaType: hasDetail ? 'video' : 'audio',
      progress: saved,
      duration: duration,
      updateTime: now,
    );
  }

  /// 获取整部剧的最后观看历史足迹（支持同 detail_url → 同源同剧名 → 跨源同剧名三级回退）
  Future<Map<String, dynamic>?> getDetailHistory(
    String ruleTitle,
    String detailUrl, {
    String? seriesTitle,
  }) async {
    if (detailUrl.isEmpty && (seriesTitle == null || seriesTitle.trim().isEmpty)) {
      return null;
    }
    final db = await _getDb();
    return HistoryCrossSourceService.resolveSeriesResume(
      db,
      getVar: _getVar,
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      seriesTitle: seriesTitle,
    );
  }

  Future<Map<String, Map<String, dynamic>>> loadLatestBySeries(
      List<Map<String, dynamic>> rows) async {
    final db = await _getDb();
    return HistoryCrossSourceService.loadLatestBySeries(db, rows);
  }

  /// 兼容别名方法
  Future<void> addHistory({
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String detailUrl,
    required String videoUrl,
    String? picUrl,
    String? mediaType,
    String? sourceUrl,
    String? extraJson,
    int progress = 0,
    int duration = 0,
  }) =>
      recordHistory(
        ruleTitle: ruleTitle,
        seriesTitle: seriesTitle,
        episodeTitle: episodeTitle,
        detailUrl: detailUrl,
        videoUrl: videoUrl,
        picUrl: picUrl,
        mediaType: mediaType,
        sourceUrl: sourceUrl,
        extraJson: extraJson,
        progress: progress,
        duration: duration,
      );

  Future<List<Map<String, dynamic>>> getHistoryList({int limit = 50}) async {
    final db = await _getDb();
    return await HistoryDedupeHelper.pruneDuplicateSeriesRows(db, limit: limit);
  }

  Future<void> _recordTombstones(
    Database db,
    String tableName,
    List<Map<String, dynamic>> rows,
    String Function(Map<String, dynamic>) entityIdOf,
    String Function(Map<String, dynamic>) entityTitleOf,
  ) async {
    final devId = await _getDeviceId?.call() ?? '';
    final now = DateTime.now().millisecondsSinceEpoch;
    for (final row in rows) {
      final eid = entityIdOf(row).trim();
      if (eid.isEmpty) continue;
      try {
        await db.insert(
            'hk_sync_tombstones',
            {
              'id': '${tableName}_${eid.hashCode.abs()}_$now',
              'table_name': tableName,
              'entity_id': eid,
              'entity_title': entityTitleOf(row),
              'deleted_at': now,
              'device_id': devId,
            },
            conflictAlgorithm: ConflictAlgorithm.replace);
      } catch (_) {}
    }
  }

  Future<void> clearAllHistory() async {
    final db = await _getDb();
    final rows =
        await db.query('hk_history', columns: ['detail_url', 'rule_title']);
    await db.delete('hk_history');
    await _recordTombstones(db, 'hk_history', rows,
        (r) => '${r['detail_url'] ?? ''}', (r) => '${r['rule_title'] ?? ''}');
    (onUrgentUserDataChanged ?? onUserDataChanged)?.call();
  }

  Future<void> deleteHistoryByRule(String ruleTitle) async {
    final db = await _getDb();
    final rows = await db.query('hk_history',
        columns: ['detail_url'],
        where: 'rule_title = ?',
        whereArgs: [ruleTitle]);
    await db
        .delete('hk_history', where: 'rule_title = ?', whereArgs: [ruleTitle]);
    await _recordTombstones(db, 'hk_history', rows,
        (r) => '${r['detail_url'] ?? ''}', (_) => ruleTitle);
    (onUrgentUserDataChanged ?? onUserDataChanged)?.call();
  }

  Future<void> removeHistoryEntry({
    int? rowId,
    String? detailUrl,
    String? title,
    String? seriesKey,
  }) async {
    final db = await _getDb();
    final cleanSeriesKey = (seriesKey ?? '').trim();
    if (cleanSeriesKey.isNotEmpty) {
      final rows = await HistoryCrossSourceService.findRowsBySeriesKey(
          db, cleanSeriesKey);
      final ids = rows.map((r) => r['id']).whereType<int>().toList();
      if (ids.isNotEmpty) {
        final ph = List.filled(ids.length, '?').join(',');
        await db.delete('hk_history', where: 'id IN ($ph)', whereArgs: ids);
        await _recordTombstones(db, 'hk_history', rows,
            (r) => '${r['detail_url'] ?? ''}', (r) => '${r['rule_title'] ?? ''}');
      }
      await HistoryCrossSourceService.clearSeriesStorageKeys(db, cleanSeriesKey);
      (onUrgentUserDataChanged ?? onUserDataChanged)?.call();
      return;
    }
    final cleanDetail = (detailUrl ?? '').trim();
    final cleanTitle = (title ?? '').trim();
    final where = (rowId != null && rowId > 0)
        ? 'id = ?'
        : (cleanDetail.isNotEmpty
            ? 'detail_url = ?'
            : (cleanTitle.isNotEmpty ? 'series_title = ?' : ''));
    if (where.isEmpty) return;
    final arg = (rowId != null && rowId > 0)
        ? rowId
        : (cleanDetail.isNotEmpty ? cleanDetail : cleanTitle);
    final rows = await db.query('hk_history',
        columns: ['detail_url', 'rule_title'], where: where, whereArgs: [arg]);
    await db.delete('hk_history', where: where, whereArgs: [arg]);
    await _recordTombstones(db, 'hk_history', rows,
        (r) => '${r['detail_url'] ?? ''}', (r) => '${r['rule_title'] ?? ''}');
    (onUrgentUserDataChanged ?? onUserDataChanged)?.call();
  }

  Future<int> clearZeroProgressHistory() async {
    final db = await _getDb();
    final count =
        await db.delete('hk_history', where: 'progress <= 0 AND duration <= 0');
    onUserDataChanged?.call();
    return count;
  }

  // ==========================================
  // --- 2. 收藏与书签 ---
  // ==========================================

  Future<void> addFavorite({
    required String id,
    required String ruleTitle,
    required String title,
    required String detailUrl,
    String? picUrl,
  }) async {
    final db = await _getDb();
    final effectivePic = await _resolveEffectiveFavoritePic(db, id: id, detailUrl: detailUrl, picUrl: picUrl);
    await db.insert(
      'hk_favorites',
      {
        'id': id,
        'rule_title': ruleTitle,
        'title': title,
        'detail_url': detailUrl,
        'pic_url': effectivePic,
        'create_time': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    (onUrgentUserDataChanged ?? onUserDataChanged)?.call();
  }

  Future<bool> isFavorite(String id) async {
    final db = await _getDb();
    final maps =
        await db.query('hk_favorites', where: 'id = ?', whereArgs: [id]);
    return maps.isNotEmpty;
  }

  static String _favTombTitle(Map<String, dynamic> r) {
    final d = '${r['detail_url'] ?? ''}'.trim();
    return d.isNotEmpty ? d : '${r['title'] ?? ''}';
  }

  Future<void> removeFavorite(String id) async {
    final db = await _getDb();
    final existing = await db.query('hk_favorites',
        columns: ['id', 'detail_url', 'title'],
        where: 'id = ? OR detail_url = ?',
        whereArgs: [id, id]);
    await db.delete('hk_favorites',
        where: 'id = ? OR detail_url = ?', whereArgs: [id, id]);
    final targets = existing.isNotEmpty
        ? existing
        : [
            {'id': id, 'detail_url': id, 'title': ''}
          ];
    await _recordTombstones(db, 'hk_favorites', targets,
        (r) => r['id']?.toString() ?? id, _favTombTitle);
    (onUrgentUserDataChanged ?? onUserDataChanged)?.call();
  }

  Future<void> clearAllFavorites() async {
    final db = await _getDb();
    final rows =
        await db.query('hk_favorites', columns: ['id', 'detail_url', 'title']);
    await db.delete('hk_favorites');
    await _recordTombstones(
        db, 'hk_favorites', rows, (r) => '${r['id'] ?? ''}', _favTombTitle);
    (onUrgentUserDataChanged ?? onUserDataChanged)?.call();
  }

  Future<List<Map<String, dynamic>>> getAllFavorites() async {
    final db = await _getDb();
    return ResilientTableLoader.queryFavoritesSafe(db,
        orderBy: 'create_time DESC');
  }

  // ==========================================
  // --- 3. 视频断点续播查询 ---
  // ==========================================

  Future<int?> getPlaybackProgress(
    String videoUrl, {
    String? detailUrl,
    String? episodeTitle,
    String? seriesTitle,
  }) async {
    final db = await _getDb();

    // 0. 优先对比本地 detailUrl 单集缓存与跨源同剧同集进度，取更新时间最新者
    final getVar = _getVar;
    ({int progress, int updateTime})? localCached;
    if (detailUrl != null &&
        detailUrl.isNotEmpty &&
        episodeTitle != null &&
        episodeTitle.isNotEmpty &&
        getVar != null) {
      final epKey = 'play_pos:$detailUrl#${_cleanTitleText(episodeTitle)}';
      try {
        final cached = await getVar(epKey);
        if (cached != null && cached.isNotEmpty) {
          final parts = cached.split('|');
          final pos = int.tryParse(parts[0]);
          final ts = parts.length >= 3 ? (int.tryParse(parts[2]) ?? 0) : 0;
          if (pos != null) localCached = (progress: pos, updateTime: ts);
        }
      } catch (_) {}
    }

    ({int progress, int updateTime})? crossCached;
    if (seriesTitle != null &&
        seriesTitle.trim().isNotEmpty &&
        episodeTitle != null &&
        episodeTitle.trim().isNotEmpty) {
      crossCached = await HistoryCrossSourceService.readCrossSourceEpisodePos(
        db,
        getVar: getVar,
        seriesTitle: seriesTitle,
        episodeTitle: episodeTitle,
      );
    }

    if (localCached != null || crossCached != null) {
      final pickCross = crossCached != null &&
          (localCached == null || crossCached.updateTime > localCached.updateTime);
      final chosen = pickCross ? crossCached : localCached!;
      return chosen.progress > 3 ? chosen.progress : null;
    }

    if (videoUrl.isNotEmpty) {
      final hasEp = episodeTitle != null && episodeTitle.isNotEmpty;
      final res = await db.query(
        'hk_history',
        columns: ['progress', 'duration'],
        where: hasEp ? 'video_url = ? AND episode_title = ?' : 'video_url = ?',
        whereArgs: hasEp ? [videoUrl, episodeTitle] : [videoUrl],
        orderBy: 'update_time DESC',
        limit: 1,
      );
      if (res.isNotEmpty) {
        final p = res.first['progress'] as int?;
        final d = res.first['duration'] as int? ?? 0;
        if (p != null && p > 3 && (d <= 0 || p < d - 5)) return p;
      }
    }

    if (detailUrl != null && detailUrl.isNotEmpty) {
      return _queryDetailProgressFallback(db, detailUrl, episodeTitle);
    }
    return null;
  }

  Future<int?> _queryDetailProgressFallback(
    Database db,
    String detailUrl,
    String? episodeTitle,
  ) async {
    final hasEp = episodeTitle != null && episodeTitle.isNotEmpty;
    final res = await db.query(
      'hk_history',
      columns: ['progress', 'duration', 'episode_title'],
      where: hasEp ? 'detail_url = ? AND episode_title = ?' : 'detail_url = ?',
      whereArgs: hasEp ? [detailUrl, episodeTitle] : [detailUrl],
      orderBy: 'update_time DESC',
      limit: 1,
    );
    if (res.isNotEmpty) {
      final p = res.first['progress'] as int?;
      if (p != null && p > 3) return p;
    }

    if (hasEp) {
      final allEpisodes = await db.query(
        'hk_history',
        columns: ['progress', 'duration', 'episode_title'],
        where: 'detail_url = ?',
        whereArgs: [detailUrl],
        orderBy: 'update_time DESC',
      );
      final matched = _findMatchingEpisodeProgress(allEpisodes, episodeTitle);
      if (matched != null) return matched;
    }

    final pureDetailUrl = detailUrl.split('@rule=')[0].trim();
    final variants = await db.query(
      'hk_history',
      columns: ['progress', 'duration', 'episode_title'],
      where: 'detail_url = ? OR detail_url LIKE ?',
      whereArgs: [pureDetailUrl, '$pureDetailUrl@rule=%'],
      orderBy: 'update_time DESC',
    );
    if (variants.isNotEmpty) {
      if (hasEp) return _findMatchingEpisodeProgress(variants, episodeTitle);
      final p = variants.first['progress'] as int?;
      if (p != null && p > 3) return p;
    }
    return null;
  }

  static int? _findMatchingEpisodeProgress(
    List<Map<String, dynamic>> rows,
    String targetEpisode,
  ) {
    for (final row in rows) {
      final rowEp = row['episode_title']?.toString() ?? '';
      if (_isSameEpisode(rowEp, targetEpisode)) {
        final p = row['progress'] as int?;
        if (p != null && p > 3) return p;
      }
    }
    return null;
  }

  static bool _isSameEpisode(String a, String b) {
    final cleanA = _cleanTitleText(a).trim();
    final cleanB = _cleanTitleText(b).trim();
    if (cleanA.isEmpty || cleanB.isEmpty) return false;
    if (cleanA == cleanB) return true;

    final numRegex = RegExp(r'\d+');
    final matchA = numRegex.firstMatch(cleanA);
    final matchB = numRegex.firstMatch(cleanB);
    if (matchA != null && matchB != null) {
      final numA = int.tryParse(matchA.group(0)!);
      final numB = int.tryParse(matchB.group(0)!);
      if (numA != null && numB != null) {
        return numA == numB;
      }
    }

    if (cleanA.contains(cleanB) || cleanB.contains(cleanA)) {
      if ((cleanA.length - cleanB.length).abs() <= 2) {
        return true;
      }
    }
    return false;
  }

  static String _cleanTitleText(String text) {
    return text
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('“', '')
        .replaceAll('”', '')
        .replaceAll('"', '')
        .trim();
  }
}
