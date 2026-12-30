import 'package:sqflite/sqflite.dart';
import 'canonical_media_identity.dart';
import 'history_cross_source_service.dart';
import 'history_dedupe_helper.dart';
import 'history_episode_matcher.dart';

/// 单集精确续播快照（包含时长与看完状态，支撑 2A/3A 规范）
class PlaybackResumeSnapshot {
  final int progress;
  final int duration;
  final int updateTime;
  final bool completed;

  const PlaybackResumeSnapshot({
    required this.progress,
    required this.duration,
    required this.updateTime,
    this.completed = false,
  });
}

/// 统一规范化单集断点读写与回溯查询助手（消除聚合前后 `play_pos` 键分裂）
class HistoryResumeStorageHelper {
  HistoryResumeStorageHelper._();

  static final Map<String, PlaybackResumeSnapshot> _recentSnapshots = {};

  static String _recentKey(String? detailUrl, String? seriesTitle, String? episodeTitle) =>
      '${HistoryDedupeHelper.canonicalUrl(detailUrl)}|${(seriesTitle ?? '').trim().toLowerCase()}|${(episodeTitle ?? '').trim().toLowerCase()}';

  static PlaybackResumeSnapshot? peekLastResolvedSnapshot({
    String? detailUrl,
    String? seriesTitle,
    String? episodeTitle,
  }) =>
      _recentSnapshots[_recentKey(detailUrl, seriesTitle, episodeTitle)];

  static void _rememberSnapshot(
    String? detailUrl,
    String? seriesTitle,
    String? episodeTitle,
    PlaybackResumeSnapshot snap,
  ) {
    final k = _recentKey(detailUrl, seriesTitle, episodeTitle);
    _recentSnapshots.remove(k);
    _recentSnapshots[k] = snap;
    if (_recentSnapshots.length > 12) _recentSnapshots.remove(_recentSnapshots.keys.first);
  }

  static String canonicalDetailEpisodeKey(String detailUrl, String canonicalEpKey) =>
      'play_pos_c:${HistoryDedupeHelper.canonicalUrl(detailUrl)}#$canonicalEpKey';

  static String encodePosPayload({
    required int progress,
    required int duration,
    required int updateTime,
    required bool completed,
  }) =>
      '$progress|$duration|$updateTime|${completed ? 1 : 0}';

  static PlaybackResumeSnapshot? decodePosPayload(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final parts = raw.split('|');
    final pos = int.tryParse(parts[0]);
    if (pos == null) return null;
    final dur = parts.length >= 2 ? (int.tryParse(parts[1]) ?? 0) : 0;
    final ts = parts.length >= 3 ? (int.tryParse(parts[2]) ?? 0) : 0;
    final done = parts.length >= 4
        ? parts[3] == '1'
        : CanonicalMediaIdentity.isEpisodeCompleted(progress: pos, duration: dur);
    return PlaybackResumeSnapshot(progress: pos, duration: dur, updateTime: ts, completed: done);
  }

  /// 双写规范单集键 + 兼容旧键（保证聚合换线与老版本均能命中）
  static Future<void> writePerEpisodePos({
    required Future<void> Function(String key, String value)? putVar,
    required String detailUrl,
    required String seriesTitle,
    required String episodeTitle,
    required String cleanEpisodeTitle,
    required int progress,
    required int duration,
    required int updateTime,
    required bool completed,
  }) async {
    if (putVar == null) return;
    final canonicalDetail = HistoryDedupeHelper.canonicalUrl(detailUrl);
    if (canonicalDetail.isEmpty) return;
    final payload = encodePosPayload(
      progress: progress,
      duration: duration,
      updateTime: updateTime,
      completed: completed,
    );
    final work = CanonicalMediaIdentity.parseWorkAndSeason(seriesTitle);
    final epKey = CanonicalMediaIdentity.normalizeCanonicalEpisodeKey(
      episodeTitle,
      seriesSeason: work.season,
    );
    if (epKey.isNotEmpty) {
      await putVar(canonicalDetailEpisodeKey(canonicalDetail, epKey), payload).catchError((_) {});
    }
    if (cleanEpisodeTitle.isNotEmpty) {
      await putVar('play_pos:$detailUrl#$cleanEpisodeTitle', payload).catchError((_) {});
    }
  }

  /// 按规范键 → 兼容旧键 → 跨源规范键（含 TMDB 别名）检索最新单集续播快照
  static Future<PlaybackResumeSnapshot?> resolveEpisodeResumeSnapshot({
    required Database db,
    required Future<String?> Function(String key)? getVar,
    required String videoUrl,
    String? detailUrl,
    String? episodeTitle,
    String? seriesTitle,
    required String Function(String raw) cleanTitleText,
    required Future<int?> Function(Database db, String detailUrl, String? episodeTitle) detailFallback,
  }) async {
    PlaybackResumeSnapshot? best;
    void consider(PlaybackResumeSnapshot? cand) {
      if (cand == null) return;
      if (best == null || cand.updateTime > best!.updateTime) best = cand;
    }

    final work = CanonicalMediaIdentity.parseWorkAndSeason(seriesTitle);
    final canonicalEpKey = CanonicalMediaIdentity.normalizeCanonicalEpisodeKey(
      episodeTitle,
      seriesSeason: work.season,
    );

    if (detailUrl != null && detailUrl.isNotEmpty && episodeTitle != null && episodeTitle.isNotEmpty && getVar != null) {
      if (canonicalEpKey.isNotEmpty) {
        try {
          consider(decodePosPayload(await getVar(canonicalDetailEpisodeKey(detailUrl, canonicalEpKey))));
        } catch (_) {}
      }
      try {
        consider(decodePosPayload(await getVar('play_pos:$detailUrl#${cleanTitleText(episodeTitle)}')));
      } catch (_) {}
    }

    if (seriesTitle != null && seriesTitle.trim().isNotEmpty && episodeTitle != null && episodeTitle.trim().isNotEmpty) {
      final cross = await HistoryCrossSourceService.readCrossSourceEpisodeSnapshot(
        db,
        getVar: getVar,
        seriesTitle: seriesTitle,
        episodeTitle: episodeTitle,
      );
      consider(cross);
    }

    if (best != null) {
      if (best!.completed || best!.progress > 3) {
        _rememberSnapshot(detailUrl, seriesTitle, episodeTitle, best!);
        return best;
      }
      return null;
    }

    if (videoUrl.isNotEmpty && !videoUrl.trim().startsWith('{')) {
      final hasEp = episodeTitle != null && episodeTitle.isNotEmpty;
      final res = await db.query(
        'hk_history',
        columns: ['progress', 'duration', 'update_time'],
        where: hasEp ? 'video_url = ? AND episode_title = ?' : 'video_url = ?',
        whereArgs: hasEp ? [videoUrl, episodeTitle] : [videoUrl],
        orderBy: 'update_time DESC',
        limit: 1,
      );
      if (res.isNotEmpty) {
        final p = (res.first['progress'] as num?)?.toInt() ?? 0;
        final d = (res.first['duration'] as num?)?.toInt() ?? 0;
        final ts = (res.first['update_time'] as num?)?.toInt() ?? 0;
        if (p > 3 && (d <= 0 || p < d - 5)) {
          final snap = PlaybackResumeSnapshot(progress: p, duration: d, updateTime: ts);
          _rememberSnapshot(detailUrl, seriesTitle, episodeTitle, snap);
          return snap;
        }
      }
    }

    if (detailUrl != null && detailUrl.isNotEmpty) {
      final fallbackPos = await detailFallback(db, detailUrl, episodeTitle);
      if (fallbackPos != null && fallbackPos > 3) {
        final snap = PlaybackResumeSnapshot(progress: fallbackPos, duration: 0, updateTime: 0);
        _rememberSnapshot(detailUrl, seriesTitle, episodeTitle, snap);
        return snap;
      }
    }
    return null;
  }

  /// 辅助匹配选集下标（含跨季/规范键匹配）
  static int matchEpisodeIndexCanonical(
    List<Map<String, dynamic>> episodes, {
    String? seriesTitle,
    String? episodeTitle,
    String? episodeKey,
    String? sourceUrl,
  }) {
    final work = CanonicalMediaIdentity.parseWorkAndSeason(seriesTitle);
    final resolvedKey = (episodeKey != null && episodeKey.trim().isNotEmpty)
        ? episodeKey.trim()
        : CanonicalMediaIdentity.normalizeCanonicalEpisodeKey(episodeTitle, seriesSeason: work.season);
    return HistoryEpisodeMatcher.findBestEpisodeIndex(
      episodes,
      episodeTitle: episodeTitle,
      episodeKey: resolvedKey,
      sourceUrl: sourceUrl,
      seriesSeason: work.season,
    );
  }
}
