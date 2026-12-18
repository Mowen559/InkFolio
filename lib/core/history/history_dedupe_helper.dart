import 'package:sqflite/sqflite.dart';
import '../database/resilient_table_loader.dart';
import '../database/sync_timestamp_helper.dart';
import 'history_display_formatter.dart';

/// 播放与阅读历史同剧集规范化归并去重助手（纯逻辑 + SQLite 事务内复用）
class HistoryDedupeHelper {
  HistoryDedupeHelper._();

  static const Set<String> _placeholderRules = {'', '未知规则', '默认', '备份导入', '未知小程序'};
  static const Set<String> _genericSeriesTitles = {
    '',
    '未知影片',
    '未命名视频',
    '未知规则',
    '正在播放',
    '默认',
    '未知',
  };
  static final RegExp _pageFlagsRegex = RegExp(
    r'#(?:noHistory|noRecordHistory|immersiveTheme|autoCache|fullTheme|noLoading|noRefresh|autoPage|noPre|gameTheme|readTheme|isVideo|isMusic)(?:=[^#]*)?#',
    caseSensitive: false,
  );
  static final RegExp _bareEpisodeMarkerRegex = RegExp(
    r'^(?:第\s*\d+\s*[集话期回卷章节]|EP\s*\d+|E\s*\d+|P\s*\d+|正片|全集|选集播放\d*)$',
    caseSensitive: false,
  );

  static String canonicalUrl(String? raw) {
    var s = (raw ?? '').trim();
    if (s.isEmpty) return '';
    final ruleIdx = s.indexOf('@rule=');
    if (ruleIdx >= 0) s = s.substring(0, ruleIdx).trim();
    s = s.replaceAll(_pageFlagsRegex, '').trim();
    while (s.length > 1 && s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.isEmpty || s.toLowerCase() == 'hiker://empty') return '';
    return s;
  }

  static bool isRealDetailUrl(String? raw) => canonicalUrl(raw).isNotEmpty;

  static bool isStandaloneAudio({required String? mediaType, required String? detailUrl}) {
    final t = (mediaType ?? '').trim().toLowerCase();
    return t == 'audio' && !isRealDetailUrl(detailUrl);
  }

  static bool isPlaceholderRule(String? ruleTitle) =>
      _placeholderRules.contains(HistoryDisplayFormatter.cleanText(ruleTitle).trim());

  static bool isCompatibleRule(String a, String b) {
    final ca = HistoryDisplayFormatter.cleanText(a).trim();
    final cb = HistoryDisplayFormatter.cleanText(b).trim();
    if (ca.toLowerCase() == cb.toLowerCase()) return true;
    return isPlaceholderRule(ca) || isPlaceholderRule(cb);
  }

  static String normalizeSeriesKey(
    String? rawSeries, {
    String? episodeTitle,
    String? ruleTitle,
  }) {
    final cleanRule = HistoryDisplayFormatter.cleanText(ruleTitle);
    final extracted = HistoryDisplayFormatter.extractSeriesAndEpisode(
      rawTitle: rawSeries ?? '',
      explicitSeriesTitle: rawSeries,
      episodeTitle: episodeTitle,
      ruleTitle: cleanRule,
    );
    final clean = extracted.seriesTitle.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (_genericSeriesTitles.contains(clean)) return '';
    if (cleanRule.isNotEmpty && clean.toLowerCase() == cleanRule.toLowerCase()) return '';
    if (_bareEpisodeMarkerRegex.hasMatch(clean)) return '';
    return clean.toLowerCase();
  }

  static ({String seriesTitle, String episodeTitle}) normalizeIncomingTitles({
    required String seriesTitle,
    required String episodeTitle,
    required String ruleTitle,
    required bool isStandaloneAudio,
  }) {
    final cleanSeries = HistoryDisplayFormatter.cleanText(seriesTitle);
    final cleanEp = HistoryDisplayFormatter.cleanText(episodeTitle);
    if (isStandaloneAudio) {
      return (seriesTitle: cleanSeries, episodeTitle: cleanEp);
    }
    return HistoryDisplayFormatter.extractSeriesAndEpisode(
      rawTitle: cleanSeries.isNotEmpty ? cleanSeries : cleanEp,
      explicitSeriesTitle: cleanSeries,
      episodeTitle: cleanEp,
      ruleTitle: ruleTitle,
    );
  }

  /// 在 `hk_history` 中检索同一作品的所有历史重复行
  static Future<List<Map<String, dynamic>>> findMatchingSeriesRows(
    DatabaseExecutor db, {
    required String ruleTitle,
    required String seriesTitle,
    required String episodeTitle,
    required String detailUrl,
    required String sourceUrl,
    required String videoUrl,
    required bool standaloneAudio,
  }) async {
    final candidates = await _loadRuleCandidates(db, ruleTitle);
    if (candidates.isEmpty) return const [];

    final targetDetailKey = canonicalUrl(detailUrl);
    final targetSourceKey = canonicalUrl(sourceUrl);
    final targetVideoKey = canonicalUrl(videoUrl);
    final targetSeriesKey = normalizeSeriesKey(seriesTitle, episodeTitle: episodeTitle, ruleTitle: ruleTitle);
    final cleanIncomingSeries = HistoryDisplayFormatter.cleanText(seriesTitle).toLowerCase();
    final cleanIncomingEp = HistoryDisplayFormatter.cleanText(episodeTitle).toLowerCase();

    return candidates.where((row) {
      final rowRule = row['rule_title']?.toString() ?? '';
      if (!isCompatibleRule(rowRule, ruleTitle)) return false;

      final rowDetail = row['detail_url']?.toString() ?? '';
      final rowStandaloneAudio = isStandaloneAudio(
        mediaType: row['media_type']?.toString(),
        detailUrl: rowDetail,
      );
      if (standaloneAudio != rowStandaloneAudio) return false;

      if (standaloneAudio) {
        final rowSeries = HistoryDisplayFormatter.cleanText(row['series_title']?.toString()).toLowerCase();
        final rowEp = HistoryDisplayFormatter.cleanText(row['episode_title']?.toString()).toLowerCase();
        if (cleanIncomingEp.isNotEmpty && rowEp == cleanIncomingEp && rowSeries == cleanIncomingSeries) {
          return true;
        }
        return targetVideoKey.isNotEmpty && canonicalUrl(row['video_url']?.toString()) == targetVideoKey;
      }

      final rowDetailKey = canonicalUrl(rowDetail);
      if (targetDetailKey.isNotEmpty && rowDetailKey == targetDetailKey) return true;

      final rowSeriesKey = normalizeSeriesKey(
        row['series_title']?.toString(),
        episodeTitle: row['episode_title']?.toString(),
        ruleTitle: rowRule,
      );
      if (targetSeriesKey.isNotEmpty && rowSeriesKey == targetSeriesKey) return true;

      if (targetDetailKey.isEmpty && targetSourceKey.isNotEmpty) {
        final rowSourceKey = canonicalUrl(row['source_url']?.toString());
        if (rowSourceKey == targetSourceKey) return true;
      }
      return false;
    }).toList();
  }

  static Future<List<Map<String, dynamic>>> _loadRuleCandidates(DatabaseExecutor db, String ruleTitle) {
    final cleanRule = HistoryDisplayFormatter.cleanText(ruleTitle).trim();
    if (isPlaceholderRule(cleanRule)) {
      return ResilientTableLoader.queryHistorySafe(db, orderBy: 'update_time DESC', limit: 300);
    }
    return ResilientTableLoader.queryHistorySafe(
      db,
      where: "rule_title = ? OR rule_title IN ('', '未知规则', '默认', '备份导入')",
      whereArgs: [cleanRule],
      orderBy: 'update_time DESC',
    );
  }

  static const List<String> _pruneMetaColumns = [
    'id',
    'rule_title',
    'series_title',
    'episode_title',
    'detail_url',
    'video_url',
    'pic_url',
    'media_type',
    'source_url',
    'progress',
    'duration',
    'update_time',
  ];

  /// 查询或导入后自愈折叠存量重复剧集历史（保留最新一条并补齐缺失的封面/详情上下文）
  ///
  /// 先仅拉取轻量元数据列完成分组与截断，再按字节预算补拉保留行与待合并行所需 `extra_json`，
  /// 避免在存在大量历史记录时通过 `MethodChannel` 一次性传输全部 `extra_json` 引发 OOM。
  static Future<List<Map<String, dynamic>>> pruneDuplicateSeriesRows(
    Database db, {
    int limit = 50,
  }) async {
    final rawRows = await ResilientTableLoader.queryHistorySafe(
      db,
      columns: _pruneMetaColumns,
      orderBy: 'update_time DESC',
    );
    final rows = rawRows.map((r) => Map<String, dynamic>.from(r)).toList();
    if (rows.length <= 1) {
      final head = rows.take(limit).toList();
      await _hydrateExtraJson(db, head);
      return head;
    }

    final groups = <String, List<Map<String, dynamic>>>{};
    final passthrough = <Map<String, dynamic>>[];

    for (final row in rows) {
      final detailUrl = row['detail_url']?.toString() ?? '';
      if (isStandaloneAudio(mediaType: row['media_type']?.toString(), detailUrl: detailUrl)) {
        passthrough.add(row);
        continue;
      }
      final rule = HistoryDisplayFormatter.cleanText(row['rule_title']?.toString()).trim();
      final ruleGroup = isPlaceholderRule(rule) ? '' : rule.toLowerCase();
      final seriesKey = normalizeSeriesKey(
        row['series_title']?.toString(),
        episodeTitle: row['episode_title']?.toString(),
        ruleTitle: rule,
      );
      final detailKey = canonicalUrl(detailUrl);
      final key = seriesKey.isNotEmpty
          ? '$ruleGroup|s:$seriesKey'
          : (detailKey.isNotEmpty ? '$ruleGroup|d:$detailKey' : '');
      if (key.isEmpty) {
        passthrough.add(row);
        continue;
      }
      // 若当前为占位规则且已有对应真实规则的同剧组，则归入真实规则组以免残留重复
      var targetKey = key;
      if (ruleGroup.isEmpty) {
        final suffix = seriesKey.isNotEmpty ? '|s:$seriesKey' : '|d:$detailKey';
        final existingRealKey = groups.keys.firstWhere((k) => k.endsWith(suffix) && !k.startsWith('|'), orElse: () => '');
        if (existingRealKey.isNotEmpty) targetKey = existingRealKey;
      } else {
        final placeholderKey = seriesKey.isNotEmpty ? '|s:$seriesKey' : '|d:$detailKey';
        final orphaned = groups.remove(placeholderKey);
        if (orphaned != null && orphaned.isNotEmpty) {
          groups.putIfAbsent(targetKey, () => []).addAll(orphaned);
        }
      }
      groups.putIfAbsent(targetKey, () => []).add(row);
    }

    // 先按时间排序确定每组胜者及最终需要返回的截断集合，仅对待合并组与最终胜出者补拉 extra_json
    final orderedKeptStubs = <Map<String, dynamic>>[...passthrough];
    final dupGroups = <List<Map<String, dynamic>>>[];
    for (final group in groups.values) {
      group.sort((a, b) => ((b['update_time'] as num?)?.toInt() ?? 0).compareTo((a['update_time'] as num?)?.toInt() ?? 0));
      if (group.length > 1) {
        dupGroups.add(group);
      }
      orderedKeptStubs.add(group.first);
    }
    orderedKeptStubs.sort((a, b) {
      final ta = (a['update_time'] as num?)?.toInt() ?? 0;
      final tb = (b['update_time'] as num?)?.toInt() ?? 0;
      return tb.compareTo(ta);
    });
    final topIds = orderedKeptStubs
        .take(limit)
        .map((r) => (r['id'] as num?)?.toInt())
        .whereType<int>()
        .toSet();

    final rowsToHydrate = <Map<String, dynamic>>[];
    final seenIds = <int>{};
    for (final group in dupGroups) {
      for (final row in group) {
        final id = (row['id'] as num?)?.toInt();
        if (id != null && seenIds.add(id)) rowsToHydrate.add(row);
      }
    }
    for (final row in orderedKeptStubs.take(limit)) {
      final id = (row['id'] as num?)?.toInt();
      if (id != null && topIds.contains(id) && seenIds.add(id)) {
        rowsToHydrate.add(row);
      }
    }
    await _hydrateExtraJson(db, rowsToHydrate);

    final deleteIds = <int>[];
    final enrichedUpdates = <int, Map<String, Object?>>{};
    final kept = <Map<String, dynamic>>[...passthrough];

    for (final group in groups.values) {
      final winner = Map<String, dynamic>.from(group.first);
      if (group.length > 1) {
        for (var i = 1; i < group.length; i++) {
          final loser = group[i];
          final loserId = (loser['id'] as num?)?.toInt();
          if (loserId != null) deleteIds.add(loserId);
          fillMissingFromOlder(winner, loser);
        }
        final winnerId = (winner['id'] as num?)?.toInt();
        if (winnerId != null) {
          enrichedUpdates[winnerId] = {
            'rule_title': winner['rule_title'],
            'series_title': winner['series_title'],
            'detail_url': winner['detail_url'],
            'pic_url': winner['pic_url'],
            'media_type': winner['media_type'],
            'extra_json': winner['extra_json'] ?? '',
          };
        }
      }
      kept.add(winner);
    }

    if (deleteIds.isNotEmpty) {
      await db.transaction((txn) async {
        for (final entry in enrichedUpdates.entries) {
          await txn.update('hk_history', entry.value, where: 'id = ?', whereArgs: [entry.key]);
        }
        for (var i = 0; i < deleteIds.length; i += 200) {
          final chunk = deleteIds.sublist(i, i + 200 > deleteIds.length ? deleteIds.length : i + 200);
          final placeholders = List.filled(chunk.length, '?').join(',');
          await txn.delete('hk_history', where: 'id IN ($placeholders)', whereArgs: chunk);
        }
      });
    }

    kept.sort((a, b) {
      final ta = (a['update_time'] as num?)?.toInt() ?? 0;
      final tb = (b['update_time'] as num?)?.toInt() ?? 0;
      return tb.compareTo(ta);
    });
    return kept.take(limit).toList();
  }

  static Future<void> _hydrateExtraJson(Database db, List<Map<String, dynamic>> targets) async {
    if (targets.isEmpty) return;
    final ids = targets
        .map((r) => (r['id'] as num?)?.toInt())
        .whereType<int>()
        .toSet()
        .toList();
    if (ids.isEmpty) return;

    final extraById = <int, String>{};
    for (var i = 0; i < ids.length; i += 200) {
      final chunk = ids.sublist(i, i + 200 > ids.length ? ids.length : i + 200);
      final placeholders = List.filled(chunk.length, '?').join(',');
      final extraRows = await ResilientTableLoader.queryHistorySafe(
        db,
        columns: const ['id', 'extra_json'],
        where: 'id IN ($placeholders)',
        whereArgs: chunk,
      );
      for (final r in extraRows) {
        final id = (r['id'] as num?)?.toInt();
        if (id != null) {
          extraById[id] = r['extra_json']?.toString() ?? '';
        }
      }
    }

    for (final row in targets) {
      final id = (row['id'] as num?)?.toInt();
      if (id != null && extraById.containsKey(id)) {
        row['extra_json'] = extraById[id]!;
      } else {
        row['extra_json'] = row['extra_json']?.toString() ?? '';
      }
    }
  }

  static void fillMissingFromOlder(Map<String, dynamic> winner, Map<String, dynamic> older) {
    if (isPlaceholderRule(winner['rule_title']?.toString()) &&
        !isPlaceholderRule(older['rule_title']?.toString())) {
      winner['rule_title'] = older['rule_title'];
    }
    if ((winner['pic_url']?.toString().trim() ?? '').isEmpty &&
        (older['pic_url']?.toString().trim() ?? '').isNotEmpty) {
      winner['pic_url'] = older['pic_url'];
    }
    if (!isRealDetailUrl(winner['detail_url']?.toString()) &&
        isRealDetailUrl(older['detail_url']?.toString())) {
      winner['detail_url'] = older['detail_url'];
    }
    if ((winner['extra_json']?.toString().trim() ?? '').isEmpty &&
        (older['extra_json']?.toString().trim() ?? '').isNotEmpty) {
      winner['extra_json'] = older['extra_json'];
    }
    if ((winner['media_type']?.toString().trim() ?? '').isEmpty &&
        (older['media_type']?.toString().trim() ?? '').isNotEmpty) {
      winner['media_type'] = older['media_type'];
    }
  }

  /// 同步合流 / 归档批量导入共用的单剧去重写入辅助方法
  static Future<bool> upsertDeduplicatedHistory(
    DatabaseExecutor txn,
    Map<String, dynamic> incomingRow, {
    bool skipIfOlder = false,
    bool preserveForwardProgressWithin12h = false,
  }) async {
    final row = Map<String, dynamic>.from(incomingRow);
    final ruleTitle = row['rule_title']?.toString() ?? '';
    final detailUrl = row['detail_url']?.toString() ?? '';
    final mediaType = row['media_type']?.toString() ?? '';
    final standalone = isStandaloneAudio(mediaType: mediaType, detailUrl: detailUrl);
    final norm = normalizeIncomingTitles(
      seriesTitle: row['series_title']?.toString() ?? '',
      episodeTitle: row['episode_title']?.toString() ?? '',
      ruleTitle: ruleTitle,
      isStandaloneAudio: standalone,
    );
    if (norm.seriesTitle.isNotEmpty) row['series_title'] = norm.seriesTitle;
    if (norm.episodeTitle.isNotEmpty) row['episode_title'] = norm.episodeTitle;

    final matched = await findMatchingSeriesRows(
      txn,
      ruleTitle: ruleTitle,
      seriesTitle: row['series_title']?.toString() ?? '',
      episodeTitle: row['episode_title']?.toString() ?? '',
      detailUrl: detailUrl,
      sourceUrl: row['source_url']?.toString() ?? '',
      videoUrl: row['video_url']?.toString() ?? '',
      standaloneAudio: standalone,
    );

    if (matched.isNotEmpty) {
      final newTs = SyncTimestampHelper.maxTimestamp(row, const ['updated_at', 'update_time']);
      if (skipIfOlder) {
        final maxOldTs = matched.fold<int>(0, (m, r) {
          final t = SyncTimestampHelper.maxTimestamp(r, const ['updated_at', 'update_time']);
          return t > m ? t : m;
        });
        if (maxOldTs > newTs && newTs > 0) return false;
      }
      if (preserveForwardProgressWithin12h) {
        final remoteProgress = (row['progress'] as num?)?.toInt() ?? 0;
        for (final ex in matched) {
          final localProgress = (ex['progress'] as num?)?.toInt() ?? 0;
          final localUpdated = SyncTimestampHelper.maxTimestamp(ex, const ['updated_at', 'update_time']);
          if (localProgress > remoteProgress && (newTs - localUpdated).abs() < 12 * 3600 * 1000) {
            row['progress'] = localProgress;
          }
          fillMissingFromOlder(row, ex);
        }
      } else {
        for (final ex in matched) {
          fillMissingFromOlder(row, ex);
        }
      }
      final ids = matched.map((r) => r['id']).where((id) => id != null).toList();
      if (ids.isNotEmpty) {
        final placeholders = List.filled(ids.length, '?').join(',');
        await txn.delete('hk_history', where: 'id IN ($placeholders)', whereArgs: ids);
      }
    }
    if (row.containsKey('extra_json')) {
      row['extra_json'] = ResilientTableLoader.clampHistoryExtraJson(row['extra_json']?.toString() ?? '');
    }
    await txn.insert('hk_history', row, conflictAlgorithm: ConflictAlgorithm.replace);
    return true;
  }
}
