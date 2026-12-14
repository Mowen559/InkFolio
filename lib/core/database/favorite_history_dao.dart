import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import '../history/history_dedupe_helper.dart';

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

  Future<void> recordHistory({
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
    bool allowResetProgress = false,
  }) async {
    final db = await _getDb();
    int effectiveProgress = progress;
    int effectiveDuration = duration;
    String? effectivePicUrl = (picUrl != null && picUrl.trim().isNotEmpty) ? picUrl.trim() : null;
    final normalizedType = (mediaType ?? '').trim().toLowerCase();
    final standaloneAudio = HistoryDedupeHelper.isStandaloneAudio(mediaType: normalizedType, detailUrl: detailUrl);
    final normalizedTitles = HistoryDedupeHelper.normalizeIncomingTitles(
      seriesTitle: seriesTitle,
      episodeTitle: episodeTitle,
      ruleTitle: ruleTitle,
      isStandaloneAudio: standaloneAudio,
    );
    final effectiveSeries = normalizedTitles.seriesTitle.isNotEmpty ? normalizedTitles.seriesTitle : seriesTitle.trim();
    final effectiveEpisode = normalizedTitles.episodeTitle;

    // 1. 智能完播判定：若播放达到 92% 或最后 15 秒内，断点重置为 0
    if (effectiveDuration > 30) {
      final ratio = effectiveProgress / effectiveDuration;
      if (ratio >= 0.92 || (effectiveDuration - effectiveProgress) <= 15) {
        effectiveProgress = 0;
      }
    }

    String effectiveRuleTitle = ruleTitle.trim();
    String effectiveDetailUrl = detailUrl.trim();
    String effectiveSourceUrl = (sourceUrl ?? '').trim();
    String effectiveExtraJson = (extraJson ?? '').trim();
    String effectiveMediaType = normalizedType;
    final now = DateTime.now().millisecondsSinceEpoch;

    await db.transaction((txn) async {
      final matchedRows = await HistoryDedupeHelper.findMatchingSeriesRows(
        txn,
        ruleTitle: effectiveRuleTitle,
        seriesTitle: effectiveSeries,
        episodeTitle: effectiveEpisode,
        detailUrl: effectiveDetailUrl,
        sourceUrl: effectiveSourceUrl,
        videoUrl: videoUrl,
        standaloneAudio: standaloneAudio,
      );

      for (final old in matchedRows) {
        final oldRule = old['rule_title']?.toString().trim() ?? '';
        if (HistoryDedupeHelper.isPlaceholderRule(effectiveRuleTitle) && !HistoryDedupeHelper.isPlaceholderRule(oldRule)) {
          effectiveRuleTitle = oldRule;
        }
        final oldDetail = old['detail_url']?.toString().trim() ?? '';
        if (!HistoryDedupeHelper.isRealDetailUrl(effectiveDetailUrl) && HistoryDedupeHelper.isRealDetailUrl(oldDetail)) {
          effectiveDetailUrl = oldDetail;
        }
        final oldPic = old['pic_url']?.toString().trim() ?? '';
        if (effectivePicUrl == null && oldPic.isNotEmpty) effectivePicUrl = oldPic;
        final oldSource = old['source_url']?.toString().trim() ?? '';
        if (effectiveSourceUrl.isEmpty && oldSource.isNotEmpty) effectiveSourceUrl = oldSource;
        final oldExtra = old['extra_json']?.toString().trim() ?? '';
        if (effectiveExtraJson.isEmpty && oldExtra.isNotEmpty) effectiveExtraJson = oldExtra;
        final oldType = old['media_type']?.toString().trim() ?? '';
        if (effectiveMediaType.isEmpty && oldType.isNotEmpty) effectiveMediaType = oldType;

        if (!allowResetProgress) {
          final oldProgress = (old['progress'] as num?)?.toInt() ?? 0;
          final oldDuration = (old['duration'] as num?)?.toInt() ?? 0;
          final oldEp = old['episode_title']?.toString() ?? '';
          if (_isSameEpisode(oldEp, effectiveEpisode)) {
            if (effectiveProgress <= 3 && oldProgress > 3) effectiveProgress = oldProgress;
            if (effectiveDuration <= 0 && oldDuration > 0) effectiveDuration = oldDuration;
          }
        }
      }

      if (matchedRows.isNotEmpty) {
        final ids = matchedRows.map((r) => r['id']).where((id) => id != null).toList();
        if (ids.isNotEmpty) {
          final placeholders = List.filled(ids.length, '?').join(',');
          await txn.delete('hk_history', where: 'id IN ($placeholders)', whereArgs: ids);
        }
      }

      await txn.insert(
        'hk_history',
        {
          'rule_title': effectiveRuleTitle,
          'series_title': effectiveSeries,
          'episode_title': effectiveEpisode,
          'detail_url': effectiveDetailUrl,
          'video_url': videoUrl,
          'pic_url': effectivePicUrl,
          'media_type': effectiveMediaType,
          'source_url': effectiveSourceUrl,
          'extra_json': effectiveExtraJson,
          'progress': effectiveProgress,
          'duration': effectiveDuration,
          'update_time': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });

    // 2. 单集独立进度持久化（在保护逻辑完成后落库，各集断点互不覆盖）
    final putVar = _putVar;
    if (HistoryDedupeHelper.isRealDetailUrl(effectiveDetailUrl) && !standaloneAudio && effectiveEpisode.isNotEmpty && putVar != null) {
      final epKey = 'play_pos:$effectiveDetailUrl#${_cleanTitleText(effectiveEpisode)}';
      if (effectiveProgress > 3 || allowResetProgress || effectiveProgress == 0) {
        try {
          await putVar(epKey, '$effectiveProgress|$effectiveDuration|$now');
        } catch (_) {}
      }
    }
    onUserDataChanged?.call();
  }

  /// 播放途中轻量更新足迹秒级进度与单集断点
  Future<void> updateHistoryProgress({
    required String ruleTitle, required String seriesTitle, required String episodeTitle,
    required String detailUrl, required int progress, int duration = 0,
  }) async {
    if (progress <= 3) return;
    final db = await _getDb();
    final effectiveDetail = detailUrl.trim(), effectiveRule = ruleTitle.trim();
    final hasDetail = HistoryDedupeHelper.isRealDetailUrl(effectiveDetail);
    final norm = HistoryDedupeHelper.normalizeIncomingTitles(
      seriesTitle: seriesTitle, episodeTitle: episodeTitle, ruleTitle: effectiveRule, isStandaloneAudio: !hasDetail,
    );
    final ep = norm.episodeTitle.isNotEmpty ? norm.episodeTitle : episodeTitle.trim();
    final series = norm.seriesTitle.isNotEmpty ? norm.seriesTitle : seriesTitle.trim();
    final saved = (duration > 30 && (progress / duration >= 0.92 || (duration - progress) <= 15)) ? 0 : progress;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.update(
      'hk_history',
      {'progress': saved, if (duration > 0) 'duration': duration, if (ep.isNotEmpty) 'episode_title': ep, 'update_time': now},
      where: hasDetail ? 'detail_url = ? AND rule_title = ?' : 'series_title = ? AND episode_title = ? AND rule_title = ?',
      whereArgs: hasDetail ? [effectiveDetail, effectiveRule] : [series, ep, effectiveRule],
    );
    final putVar = _putVar;
    if (hasDetail && ep.isNotEmpty && putVar != null) {
      await putVar('play_pos:$effectiveDetail#${_cleanTitleText(ep)}', '$saved|$duration|$now').catchError((_) {});
    }
  }

  /// 获取整部剧的最后观看历史足迹
  Future<Map<String, dynamic>?> getDetailHistory(String ruleTitle, String detailUrl) async {
    if (detailUrl.isEmpty) return null;
    final db = await _getDb();
    final res = await db.query(
      'hk_history',
      where: 'detail_url = ? OR detail_url LIKE ?',
      whereArgs: [detailUrl, '${detailUrl.split("@rule=")[0]}%'],
      orderBy: 'update_time DESC',
      limit: 1,
    );
    return res.isNotEmpty ? res.first : null;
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
        await db.insert('hk_sync_tombstones', {
          'id': '${tableName}_${eid.hashCode.abs()}_$now',
          'table_name': tableName,
          'entity_id': eid,
          'entity_title': entityTitleOf(row),
          'deleted_at': now,
          'device_id': devId,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      } catch (_) {}
    }
  }

  Future<void> clearAllHistory() async {
    final db = await _getDb();
    final rows = await db.query('hk_history', columns: ['detail_url', 'rule_title']);
    await db.delete('hk_history');
    await _recordTombstones(db, 'hk_history', rows, (r) => '${r['detail_url'] ?? ''}', (r) => '${r['rule_title'] ?? ''}');
    (onUrgentUserDataChanged ?? onUserDataChanged)?.call();
  }

  Future<void> deleteHistoryByRule(String ruleTitle) async {
    final db = await _getDb();
    final rows = await db.query('hk_history', columns: ['detail_url'], where: 'rule_title = ?', whereArgs: [ruleTitle]);
    await db.delete('hk_history', where: 'rule_title = ?', whereArgs: [ruleTitle]);
    await _recordTombstones(db, 'hk_history', rows, (r) => '${r['detail_url'] ?? ''}', (_) => ruleTitle);
    (onUrgentUserDataChanged ?? onUserDataChanged)?.call();
  }

  Future<void> removeHistoryEntry({int? rowId, String? detailUrl, String? title}) async {
    final db = await _getDb();
    final cleanDetail = (detailUrl ?? '').trim();
    final cleanTitle = (title ?? '').trim();
    final where = (rowId != null && rowId > 0)
        ? 'id = ?'
        : (cleanDetail.isNotEmpty ? 'detail_url = ?' : (cleanTitle.isNotEmpty ? 'series_title = ?' : ''));
    if (where.isEmpty) return;
    final arg = (rowId != null && rowId > 0) ? rowId : (cleanDetail.isNotEmpty ? cleanDetail : cleanTitle);
    final rows = await db.query('hk_history', columns: ['detail_url', 'rule_title'], where: where, whereArgs: [arg]);
    await db.delete('hk_history', where: where, whereArgs: [arg]);
    await _recordTombstones(db, 'hk_history', rows, (r) => '${r['detail_url'] ?? ''}', (r) => '${r['rule_title'] ?? ''}');
    (onUrgentUserDataChanged ?? onUserDataChanged)?.call();
  }

  Future<int> clearZeroProgressHistory() async {
    final db = await _getDb();
    final count = await db.delete('hk_history', where: 'progress <= 0 AND duration <= 0');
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
    await db.insert(
      'hk_favorites',
      {
        'id': id,
        'rule_title': ruleTitle,
        'title': title,
        'detail_url': detailUrl,
        'pic_url': picUrl,
        'create_time': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    (onUrgentUserDataChanged ?? onUserDataChanged)?.call();
  }

  Future<bool> isFavorite(String id) async {
    final db = await _getDb();
    final maps = await db.query('hk_favorites', where: 'id = ?', whereArgs: [id]);
    return maps.isNotEmpty;
  }

  static String _favTombTitle(Map<String, dynamic> r) {
    final d = '${r['detail_url'] ?? ''}'.trim();
    return d.isNotEmpty ? d : '${r['title'] ?? ''}';
  }

  Future<void> removeFavorite(String id) async {
    final db = await _getDb();
    final existing = await db.query('hk_favorites', columns: ['id', 'detail_url', 'title'], where: 'id = ? OR detail_url = ?', whereArgs: [id, id]);
    await db.delete('hk_favorites', where: 'id = ? OR detail_url = ?', whereArgs: [id, id]);
    final targets = existing.isNotEmpty ? existing : [{'id': id, 'detail_url': id, 'title': ''}];
    await _recordTombstones(db, 'hk_favorites', targets, (r) => r['id']?.toString() ?? id, _favTombTitle);
    (onUrgentUserDataChanged ?? onUserDataChanged)?.call();
  }

  Future<void> clearAllFavorites() async {
    final db = await _getDb();
    final rows = await db.query('hk_favorites', columns: ['id', 'detail_url', 'title']);
    await db.delete('hk_favorites');
    await _recordTombstones(db, 'hk_favorites', rows, (r) => '${r['id'] ?? ''}', _favTombTitle);
    (onUrgentUserDataChanged ?? onUserDataChanged)?.call();
  }

  Future<List<Map<String, dynamic>>> getAllFavorites() async {
    final db = await _getDb();
    return await db.query('hk_favorites', orderBy: 'create_time DESC');
  }

  // ==========================================
  // --- 3. 视频断点续播查询 ---
  // ==========================================

  Future<int?> getPlaybackProgress(
    String videoUrl, {
    String? detailUrl,
    String? episodeTitle,
  }) async {
    final db = await _getDb();

    // 0. 优先从单集独立断点缓存获取
    final getVar = _getVar;
    if (detailUrl != null && detailUrl.isNotEmpty && episodeTitle != null && episodeTitle.isNotEmpty && getVar != null) {
      final epKey = 'play_pos:$detailUrl#${_cleanTitleText(episodeTitle)}';
      try {
        final cached = await getVar(epKey);
        if (cached != null && cached.isNotEmpty) {
          final pos = int.tryParse(cached.split('|')[0]);
          if (pos != null) {
            return pos > 3 ? pos : null;
          }
        }
      } catch (_) {}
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
