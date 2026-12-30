part of 'favorite_history_dao.dart';

extension FavoriteHistoryRecordingDao on FavoriteHistoryDao {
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
    String? effectivePicUrl =
        (picUrl != null && picUrl.trim().isNotEmpty) ? picUrl.trim() : null;
    final normalizedType = (mediaType ?? '').trim().toLowerCase();
    final standaloneAudio = HistoryDedupeHelper.isStandaloneAudio(
        mediaType: normalizedType, detailUrl: detailUrl);
    final normalizedTitles = HistoryDedupeHelper.normalizeIncomingTitles(
      seriesTitle: seriesTitle,
      episodeTitle: episodeTitle,
      ruleTitle: ruleTitle,
      isStandaloneAudio: standaloneAudio,
    );
    final effectiveSeries = normalizedTitles.seriesTitle.isNotEmpty
        ? normalizedTitles.seriesTitle
        : seriesTitle.trim();
    final effectiveEpisode = normalizedTitles.episodeTitle;
    final completed = CanonicalMediaIdentity.isEpisodeCompleted(
      progress: effectiveProgress,
      duration: effectiveDuration,
    );
    final rawProgressBeforeCompletion = effectiveProgress;
    if (completed) effectiveProgress = 0;

    String effectiveRuleTitle = ruleTitle.trim();
    String effectiveDetailUrl = detailUrl.trim();
    String effectiveSourceUrl = (sourceUrl ?? '').trim();
    String effectiveExtraJson =
        ResilientTableLoader.clampHistoryExtraJson((extraJson ?? '').trim());
    effectivePicUrl ??=
        HistoryEpisodeSnapshot.extractCoverFromExtraJson(effectiveExtraJson);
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
        if (HistoryDedupeHelper.isPlaceholderRule(effectiveRuleTitle) &&
            !HistoryDedupeHelper.isPlaceholderRule(oldRule)) {
          effectiveRuleTitle = oldRule;
        }
        final oldDetail = old['detail_url']?.toString().trim() ?? '';
        if (!HistoryDedupeHelper.isRealDetailUrl(effectiveDetailUrl) &&
            HistoryDedupeHelper.isRealDetailUrl(oldDetail)) {
          effectiveDetailUrl = oldDetail;
        }
        final oldPic = old['pic_url']?.toString().trim() ?? '';
        if (effectivePicUrl == null && oldPic.isNotEmpty) {
          effectivePicUrl = oldPic;
        }
        final oldSource = old['source_url']?.toString().trim() ?? '';
        if (effectiveSourceUrl.isEmpty && oldSource.isNotEmpty) {
          effectiveSourceUrl = oldSource;
        }
        final oldExtra = old['extra_json']?.toString().trim() ?? '';
        if (effectiveExtraJson.isEmpty && oldExtra.isNotEmpty) {
          effectiveExtraJson = oldExtra;
        }
        final oldType = old['media_type']?.toString().trim() ?? '';
        if (effectiveMediaType.isEmpty && oldType.isNotEmpty) {
          effectiveMediaType = oldType;
        }
        if (!allowResetProgress &&
            FavoriteHistoryDao._isSameEpisode(
              old['episode_title']?.toString() ?? '',
              effectiveEpisode,
            )) {
          final oldProgress = (old['progress'] as num?)?.toInt() ?? 0;
          final oldDuration = (old['duration'] as num?)?.toInt() ?? 0;
          if (effectiveProgress <= 5 && oldProgress > 5) {
            effectiveProgress = oldProgress;
          }
          if (effectiveDuration <= 0 && oldDuration > 0) {
            effectiveDuration = oldDuration;
          }
        }
      }
      if (effectivePicUrl == null &&
          HistoryDedupeHelper.isRealDetailUrl(effectiveDetailUrl)) {
        final favRows = await txn.query(
          'hk_favorites',
          columns: ['pic_url'],
          where:
              "(detail_url = ? OR id = ?) AND pic_url IS NOT NULL AND pic_url != ''",
          whereArgs: [effectiveDetailUrl, effectiveDetailUrl],
          limit: 1,
        );
        final favPic = favRows.isNotEmpty
            ? (favRows.first['pic_url']?.toString().trim() ?? '')
            : '';
        if (favPic.isNotEmpty) effectivePicUrl = favPic;
      }
      await _deleteMatchedRows(txn, matchedRows);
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
          'extra_json':
              ResilientTableLoader.clampHistoryExtraJson(effectiveExtraJson),
          'progress': effectiveProgress,
          'duration': effectiveDuration,
          'update_time': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    });
    await _persistEpisodeProgress(
      db,
      effectiveRuleTitle,
      effectiveSeries,
      effectiveDetailUrl,
      effectiveEpisode,
      effectiveMediaType,
      rawProgressBeforeCompletion,
      effectiveDuration,
      now,
      standaloneAudio,
      allowResetProgress,
      completed,
    );
    onUserDataChanged?.call();
  }

  Future<void> _deleteMatchedRows(
    DatabaseExecutor txn,
    List<Map<String, dynamic>> rows,
  ) async {
    final ids = rows.map((row) => row['id']).whereType<int>().toList();
    if (ids.isEmpty) return;
    final placeholders = List.filled(ids.length, '?').join(',');
    await txn.delete('hk_history',
        where: 'id IN ($placeholders)', whereArgs: ids);
  }

  Future<void> _persistEpisodeProgress(
    DatabaseExecutor db,
    String ruleTitle,
    String seriesTitle,
    String detail,
    String episode,
    String mediaType,
    int rawProgress,
    int duration,
    int now,
    bool standaloneAudio,
    bool allowResetProgress,
    bool completed,
  ) async {
    final putVar = _putVar;
    final saved = completed ? 0 : rawProgress;
    if (HistoryDedupeHelper.isRealDetailUrl(detail) &&
        !standaloneAudio &&
        episode.isNotEmpty &&
        putVar != null &&
        (saved > 3 || allowResetProgress || completed || saved == 0)) {
      await HistoryResumeStorageHelper.writePerEpisodePos(
        putVar: putVar,
        detailUrl: detail,
        seriesTitle: seriesTitle,
        episodeTitle: episode,
        cleanEpisodeTitle: FavoriteHistoryDao._cleanTitleText(episode),
        progress: saved,
        duration: duration,
        updateTime: now,
        completed: completed,
      );
    }
    await HistoryCrossSourceService.writeSeriesProgress(
      db,
      putVar: putVar,
      getVar: _getVar,
      ruleTitle: ruleTitle,
      seriesTitle: seriesTitle,
      episodeTitle: episode,
      detailUrl: detail,
      mediaType: standaloneAudio ? 'audio' : mediaType,
      progress: rawProgress,
      duration: duration,
      updateTime: now,
      allowResetProgress: allowResetProgress,
      completedOverride: completed,
    );
  }

  Future<String?> _resolveEffectiveFavoritePic(
    Database db, {
    required String id,
    required String detailUrl,
    String? picUrl,
  }) async {
    final direct = picUrl?.trim() ?? '';
    if (direct.isNotEmpty) return direct;
    final oldFav = await db.query('hk_favorites', columns: ['pic_url'], where: 'id = ?', whereArgs: [id], limit: 1);
    final oldFavPic = oldFav.isNotEmpty ? (oldFav.first['pic_url']?.toString().trim() ?? '') : '';
    if (oldFavPic.isNotEmpty) return oldFavPic;
    final hist = await db.query(
      'hk_history',
      columns: ['pic_url'],
      where: "(detail_url = ? OR detail_url = ?) AND pic_url IS NOT NULL AND pic_url != ''",
      whereArgs: [detailUrl, id],
      orderBy: 'update_time DESC',
      limit: 1,
    );
    final histPic = hist.isNotEmpty ? (hist.first['pic_url']?.toString().trim() ?? '') : '';
    return histPic.isNotEmpty ? histPic : null;
  }
}
