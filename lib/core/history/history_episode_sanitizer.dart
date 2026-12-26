import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';
import '../engine/episode_playlist_guard.dart';
import '../engine/netdisk_episode_cleaner.dart';
import '../engine/series_analyzer.dart';
import '../player/line_aggregator_helpers.dart';

/// 播放列表与历史选集快照清洗器（纯函数，无副作用）
///
/// 统一拦截三类常见误判条目：
/// 1. 剧情简介/作者说明卡片（如 `剧情简介\n作者：...`）；
/// 2. 线路切换/播放源标题（如 `线路1`、`路线2`、`备用源`、`播放线路`）；
/// 3. 剧集数分段/统计/排序占位条（如 `1-20`、`21-40`、`第1季 · 共 80 集`、`共 4 集 · 正序`）。
class HistoryEpisodeSanitizer {
  HistoryEpisodeSanitizer._();

  static final RegExp _synopsisPrefixRegex = RegExp(
    r'^(?:剧情简介|内容简介|作品简介|故事简介|分集简介|简介[\s:：\n])',
    caseSensitive: false,
  );

  static final RegExp _routeHeaderRegex = RegExp(
    r'^(?:(?:播放)?(?:线路|路线|通道|节点|资源|源|云播|云线|秒线|备用源|极速源|官方源|官源|解析源)\s*(?:[0-9一二三四五六七八九十A-Za-z]{1,2})?|(?:切换线路|换线|换源|播放列表|播放地址|选集列表|资源列表|全部选集|分集列表))$',
    caseSensitive: false,
  );

  static final RegExp _rangeDividerRegex = RegExp(
    r'^(?:第)?\s*\d{1,4}\s*[-~～至–]\s*\d{1,4}\s*(?:集|话|期|回|章|页|节)?$',
    caseSensitive: false,
  );

  static final RegExp _seasonDividerRegex = RegExp(
    r'^(?:▶\s*)?(?:第\s*[\d一二三四五六七八九十]+\s*季(?:\s*[\(（]\d+[\)）])?(?:\s*[·•]\s*共\s*\d+\s*集)?|全部选集\s*[·•]\s*共\s*\d+\s*集)$',
    caseSensitive: false,
  );

  static final RegExp _pureOrderNavRegex = RegExp(
    r'^(?:正序|倒序|升序|降序|逆序|反序|排序|展开|展开全部|收起|上一页|下一页|刷新|换源|切源)$',
    caseSensitive: false,
  );

  static String _plain(String raw) =>
      SeriesAnalyzer.stripHtmlAndDecorations(raw).trim();

  static bool isSynopsisTitle(String rawTitle) {
    final clean = rawTitle.replaceAll(RegExp(r'<[^>]+>'), '').trim();
    if (clean.isEmpty) return false;
    return _synopsisPrefixRegex.hasMatch(clean);
  }

  static bool isRouteHeaderTitle(String rawTitle) {
    final clean = _plain(rawTitle);
    if (clean.isEmpty) return false;
    if (LineAggregatorHelpers.isSubtitledOrNumberedEpisodeTitle(clean)) return false;
    return _routeHeaderRegex.hasMatch(clean);
  }

  static bool isRangeOrSeasonDividerTitle(String rawTitle, {String url = ''}) {
    final clean = rawTitle.replaceAll(RegExp(r'<[^>]+>'), '').trim();
    if (clean.isEmpty) return false;
    if (_seasonDividerRegex.hasMatch(clean)) return true;
    if (_rangeDividerRegex.hasMatch(clean)) {
      // 若为 `1-2` 且 URL 明确是可播流/非刷新 lazyRule，则保留多季分集 `S-E`
      final pair = LineAggregatorHelpers.parseSeasonEpisodePair(clean);
      if (pair != null &&
          LineAggregatorHelpers.hasPlayableMediaOrLazyUrl(url) &&
          (pair.episode <= 9 || pair.season >= pair.episode)) {
        return false;
      }
      return true;
    }
    return false;
  }

  /// 判定历史快照里的单条 `{title, url}` 是否为被误收的简介/线路/分段/排序脏条目
  static bool isPollutedSnapshotEntry(String rawTitle, {String url = ''}) {
    final trimmedUrl = url.trim();
    if (trimmedUrl.isEmpty || trimmedUrl == 'hiker://empty') return true;
    if (isSynopsisTitle(rawTitle)) return true;
    if (isRouteHeaderTitle(rawTitle)) return true;
    if (isRangeOrSeasonDividerTitle(rawTitle, url: trimmedUrl)) return true;
    if (LineAggregatorHelpers.isCompositeControlBar(rawTitle, url: trimmedUrl)) return true;
    if (LineAggregatorHelpers.isRefreshUiLazyUrl(trimmedUrl)) return true;
    if (NetdiskNoiseDict.nonVideoExtRegex.hasMatch(rawTitle) ||
        NetdiskNoiseDict.promoKeywordRegex.hasMatch(rawTitle) ||
        NetdiskNoiseDict.controlActionRegex.hasMatch(rawTitle) ||
        NetdiskNoiseDict.sampleRegex.hasMatch(rawTitle)) {
      return true;
    }
    return false;
  }

  /// 判定详情页 `buildPlayerPlaylist` 扫描时是否属于可跨过的分段/分隔/排序占位项
  /// （跨过时不收入播放列表，也不中断收集后续分集，解决 `1-20` / `21-40` 分段截断问题）
  static bool isToleratedPlaylistGap(RuleItem item) {
    final col = item.colType;
    if (col == ArticleColType.line ||
        col == ArticleColType.lineBlank ||
        col == ArticleColType.blankBlock) {
      return true;
    }
    final rawTitle = item.title;
    final url = (item.url ?? '').trim();
    if (LineAggregatorHelpers.isSeasonSectionSummaryItem(item)) return true;
    if (isRangeOrSeasonDividerTitle(rawTitle, url: url)) return true;
    if (LineAggregatorHelpers.isCompositeControlBar(rawTitle, url: url)) return true;
    if (_pureOrderNavRegex.hasMatch(_plain(rawTitle))) return true;
    if (EpisodePlaylistGuard.isBlockedNonMediaItem(item)) return true;
    return false;
  }

  /// 清洗并保持原始索引偏移对齐：返回 `(cleanedEpisodes, adjustedIndex)`
  static ({List<Map<String, String>> episodes, int index}) sanitizeSnapshotList(
    List<Map<String, String>> raw, {
    int originalIndex = 0,
  }) {
    if (raw.isEmpty) return (episodes: const [], index: 0);
    final out = <Map<String, String>>[];
    int removedBefore = 0;
    for (int i = 0; i < raw.length; i++) {
      final ep = raw[i];
      final title = ep['title'] ?? '';
      final url = ep['url'] ?? '';
      if (isPollutedSnapshotEntry(title, url: url)) {
        if (i < originalIndex) removedBefore++;
        continue;
      }
      out.add(ep);
    }
    if (out.isEmpty) return (episodes: const [], index: 0);
    final nextIdx = (originalIndex - removedBefore).clamp(0, out.length - 1);
    return (episodes: out, index: nextIdx);
  }
}
