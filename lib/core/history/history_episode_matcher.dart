import 'dart:convert';
import '../player/multi_line_aggregator.dart';
import 'history_dedupe_helper.dart';
import 'history_display_formatter.dart';

/// 跨源与跨线路剧集标题、集号归一化匹配及统一度量辅助工具（纯逻辑，零 UI 依赖）
class HistoryEpisodeMatcher {
  HistoryEpisodeMatcher._();

  static final RegExp _movieTokenRegex = RegExp(
    r'^(?:正片|全集|电影|高清|超清|1080P|4K|2160P|原画|蓝光|HD|BD|播放|立即播放|国语|粤语|中字)+$',
    caseSensitive: false,
  );

  /// 规范化剧名（复用去重规则并排除泛化占位名与规则名本身）
  static String normalizeSeriesKey(
    String? rawSeries, {
    String? episodeTitle,
    String? ruleTitle,
  }) =>
      HistoryDedupeHelper.normalizeSeriesKey(
        rawSeries,
        episodeTitle: episodeTitle,
        ruleTitle: ruleTitle,
      );

  /// 规范化集号键：兼容 `第03集`、`03`、`EP03`、`S01E03`、`《片名》 3`、`正片`/`HD国语` 等写法
  static String normalizeEpisodeKey(String? rawEpisodeTitle) {
    final clean = HistoryDisplayFormatter.cleanText(rawEpisodeTitle).trim();
    if (clean.isEmpty) return '';
    final stripped = MultiLineAggregator.stripDecorations(clean)
        .replaceAll(RegExp(r'\s+'), '');
    if (_movieTokenRegex.hasMatch(stripped)) {
      return 'MOVIE_MAIN';
    }
    return MultiLineAggregator.extractUniversalEpisodeKey(clean, 0, 2).key;
  }

  /// 判断两个集名是否指向同一集（优先集号归一化，避免 `3` 误匹配 `13`）
  static bool isSameEpisode(String? a, String? b) {
    final cleanA = HistoryDisplayFormatter.cleanText(a).trim();
    final cleanB = HistoryDisplayFormatter.cleanText(b).trim();
    if (cleanA.isEmpty || cleanB.isEmpty) return false;
    if (cleanA.toLowerCase() == cleanB.toLowerCase()) return true;
    final keyA = normalizeEpisodeKey(cleanA);
    final keyB = normalizeEpisodeKey(cleanB);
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
    final targetKey = (episodeKey != null && episodeKey.trim().isNotEmpty)
        ? episodeKey.trim()
        : normalizeEpisodeKey(cleanTarget);
    if (cleanTarget.isEmpty && targetKey.isEmpty) return -1;

    if (cleanTarget.isNotEmpty) {
      final exactIdx = episodes.indexWhere((ep) =>
          _episodeTitleOf(ep).toLowerCase() == cleanTarget.toLowerCase());
      if (exactIdx >= 0) return exactIdx;
    }

    if (targetKey.isNotEmpty) {
      final keyIdx = episodes.indexWhere((ep) {
        final epKey = normalizeEpisodeKey(_episodeTitleOf(ep));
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
  }) =>
      jsonEncode({
        'seriesTitle': seriesTitle,
        'episodeTitle': episodeTitle,
        'episodeKey': episodeKey,
        'progress': progress,
        'duration': duration,
        'updateTime': updateTime,
        'ruleTitle': ruleTitle,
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
