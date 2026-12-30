import 'dart:convert';
import 'canonical_media_identity.dart';
import 'history_dedupe_helper.dart';
import 'history_display_formatter.dart';

/// 跨源与跨线路剧集标题、集号归一化匹配及统一度量辅助工具（纯逻辑，零 UI 依赖）
class HistoryEpisodeMatcher {
  HistoryEpisodeMatcher._();

  /// 规范化剧名（提取纯净作品名并剥离季/年份/清晰度噪声，落实 1A + 5A）
  static String normalizeSeriesKey(
    String? rawSeries, {
    String? episodeTitle,
    String? ruleTitle,
  }) {
    final base = HistoryDedupeHelper.normalizeSeriesKey(
      rawSeries,
      episodeTitle: episodeTitle,
      ruleTitle: ruleTitle,
    );
    if (base.isEmpty) return '';
    final parsed = CanonicalMediaIdentity.parseWorkAndSeason(base, ruleTitle: ruleTitle);
    return parsed.workKey.isNotEmpty ? parsed.workKey : base;
  }

  /// 规范化集号键：兼容老约定（无季号返回 `3`、显式季号或 `seriesSeason >= 2` 返回 `S{season}-E{ep}`）
  static String normalizeEpisodeKey(
    String? rawEpisodeTitle, {
    int? seriesSeason,
  }) {
    final canonical = CanonicalMediaIdentity.normalizeCanonicalEpisodeKey(
      rawEpisodeTitle,
      seriesSeason: seriesSeason,
    );
    if (canonical.isEmpty || canonical == 'MOVIE_MAIN') return canonical;
    final hasExplicitSeason = RegExp(r'(?:^|[^a-z])s\d+[\s._-]*e\d+|第\s*[一二两三四五六七八九十\d]+\s*季|\d+\s*[-–]\s*\d+', caseSensitive: false)
        .hasMatch(rawEpisodeTitle ?? '');
    if (!hasExplicitSeason && (seriesSeason == null || seriesSeason <= 1)) {
      final m = RegExp(r'^S1-E(\d+)(_[A-Z0-9\u4e00-\u9fa5]+)?$').firstMatch(canonical);
      if (m != null) return '${m.group(1)}${m.group(2) ?? ''}';
    }
    return canonical;
  }

  /// 判断两个集名是否指向同一集（统一通过 `S{season}-E{ep}` 规范键比对，落实 5A）
  static bool isSameEpisode(String? a, String? b, {int? seriesSeason}) {
    final cleanA = HistoryDisplayFormatter.cleanText(a).trim();
    final cleanB = HistoryDisplayFormatter.cleanText(b).trim();
    if (cleanA.isEmpty || cleanB.isEmpty) return false;
    if (cleanA.toLowerCase() == cleanB.toLowerCase()) return true;
    final keyA = CanonicalMediaIdentity.normalizeCanonicalEpisodeKey(cleanA, seriesSeason: seriesSeason);
    final keyB = CanonicalMediaIdentity.normalizeCanonicalEpisodeKey(cleanB, seriesSeason: seriesSeason);
    if (keyA.isNotEmpty && keyB.isNotEmpty && keyA == keyB) return true;
    if (keyA.isEmpty || keyB.isEmpty) {
      return cleanA.contains(cleanB) || cleanB.contains(cleanA);
    }
    return false;
  }

  /// 在选集列表中定位与历史/目标集最匹配的下标（找不到返回 -1）
  static int findBestEpisodeIndex(
    List<Map<String, dynamic>> episodes, {
    String? episodeTitle,
    String? episodeKey,
    String? sourceUrl,
    int? seriesSeason,
  }) {
    if (episodes.isEmpty) return -1;

    final targetUrl = (sourceUrl ?? '').trim();
    if (targetUrl.isNotEmpty && !targetUrl.startsWith('{')) {
      final byUrl = episodes.indexWhere((ep) {
        final u = (ep['url'] ?? '').toString().trim();
        final pu = (ep['primaryUrl'] ?? '').toString().trim();
        return u == targetUrl || pu == targetUrl;
      });
      if (byUrl >= 0) return byUrl;
    }

    final cleanTarget = HistoryDisplayFormatter.cleanText(episodeTitle).trim();
    final rawTargetKey = (episodeKey != null && episodeKey.trim().isNotEmpty)
        ? episodeKey.trim()
        : CanonicalMediaIdentity.normalizeCanonicalEpisodeKey(cleanTarget, seriesSeason: seriesSeason);
    final targetKey = rawTargetKey.isNotEmpty
        ? CanonicalMediaIdentity.normalizeCanonicalEpisodeKey(rawTargetKey, seriesSeason: seriesSeason)
        : '';
    if (cleanTarget.isEmpty && targetKey.isEmpty) return -1;

    if (cleanTarget.isNotEmpty) {
      final exactIdx = episodes.indexWhere((ep) =>
          _episodeTitleOf(ep).toLowerCase() == cleanTarget.toLowerCase());
      if (exactIdx >= 0) return exactIdx;
    }

    if (targetKey.isNotEmpty) {
      final keyIdx = episodes.indexWhere((ep) {
        final epKey = CanonicalMediaIdentity.normalizeCanonicalEpisodeKey(_episodeTitleOf(ep), seriesSeason: seriesSeason);
        return epKey.isNotEmpty && epKey == targetKey;
      });
      if (keyIdx >= 0) return keyIdx;
    }

    if (episodes.length == 1 && targetKey == 'MOVIE_MAIN') {
      return 0;
    }
    return -1;
  }

  static String _episodeTitleOf(Map<String, dynamic> ep) =>
      HistoryDisplayFormatter.cleanText(
        (ep['title'] ?? ep['name'] ?? '').toString(),
      ).trim();

  static String seriesLatestStorageKey(String seriesKey) =>
      'play_series_latest:$seriesKey';

  static String seriesEpisodeStorageKey(String seriesKey, String epKey) =>
      'play_series_pos:$seriesKey#$epKey';

  static String encodeSeriesLatestPayload({
    required String seriesTitle,
    required String episodeTitle,
    required String episodeKey,
    required int progress,
    required int duration,
    required int updateTime,
    required String ruleTitle,
    bool completed = false,
  }) =>
      jsonEncode({
        'seriesTitle': seriesTitle,
        'episodeTitle': episodeTitle,
        'episodeKey': episodeKey,
        'progress': progress,
        'duration': duration,
        'updateTime': updateTime,
        'ruleTitle': ruleTitle,
        if (completed) 'completed': true,
      });

  static Map<String, dynamic>? decodeSeriesLatestPayload(String? raw) {
    if (raw == null || raw.trim().isEmpty || !raw.trim().startsWith('{')) {
      return null;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return null;
  }

  /// 格式化断点秒数 (`mm:ss` 或 `h:mm:ss`)
  static String formatDurationShort(int seconds) {
    if (seconds <= 0) return '00:00';
    final h = seconds ~/ 3600;
    final m = ((seconds % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }
}
