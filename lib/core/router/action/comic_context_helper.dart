import '../../../domain/models/page_frame.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../engine/episode_cluster.dart';
import '../hiker_action_parser.dart';
import '../action_media_parser.dart';
import 'page_title_resolver.dart';

/// 漫画与图集跨路由标题/选集上下文透传与清洗助手
class ComicContextHelper {
  ComicContextHelper._();

  static const Set<String> _genericPageTitles = {'页面内容'};

  /// 判断目标地址是否为音视频媒体直链或漫画/小说阅读协议（用于保留原点击标题）
  static bool isMediaOrReaderProtocolUrl(String targetUrl) {
    final trimmed = targetUrl.trim();
    if (trimmed.isEmpty) return false;
    if (ActionMediaParser.parseMediaNavigation(trimmed) != null) return true;
    if (HikerActionParser.parseReaderNavigation(trimmed) != null) return true;
    return trimmed.toLowerCase().startsWith('pics://');
  }

  /// 提取用于递归结果回流的漫画与剧集上下文字段
  static Map<String, dynamic> carryComicExtra(RuleItem sourceItem) {
    final extra = sourceItem.extra;
    return {
      if (extra['__seriesTitle'] != null)
        '__seriesTitle': extra['__seriesTitle'],
      if (extra['__comicChapters'] != null)
        '__comicChapters': extra['__comicChapters'],
      if (extra['__comicSeriesTitle'] != null)
        '__comicSeriesTitle': extra['__comicSeriesTitle'],
      if (extra['__comicEpisodeTitle'] != null)
        '__comicEpisodeTitle': extra['__comicEpisodeTitle'],
      if (extra['__comicEpisodeIndex'] != null)
        '__comicEpisodeIndex': extra['__comicEpisodeIndex'],
      if (extra['__comicDetailUrl'] != null)
        '__comicDetailUrl': extra['__comicDetailUrl'],
    };
  }

  /// 阅读器作品名候选优先级：显式漫画上下文、详情内容、父条目，最后才用页面标题。
  static String? resolveSeriesTitle(
    RuleItem? clickedItem,
    RuleItem? parentItem,
    String? detailTitle,
    String? pageTitle,
  ) {
    final candidates = <String?>[
      clickedItem?.extra['__comicSeriesTitle']?.toString(),
      clickedItem?.extra['__seriesTitle']?.toString(),
      clickedItem?.extra['__seriesTitleHint']?.toString(),
      parentItem?.extra['__comicSeriesTitle']?.toString(),
      parentItem?.extra['__seriesTitle']?.toString(),
      detailTitle,
      parentItem?.title,
      pageTitle,
    ];
    for (final candidate in candidates) {
      final clean = _sanitizeNonGeneric(candidate);
      if (clean != null) return clean;
    }
    return null;
  }

  /// 为子页面或详情页条目点击注入干净的书名、章节名与上下话章节列表
  static Map<String, dynamic> buildClickExtra({
    required RuleItem item,
    String? seriesTitle,
    String? detailUrl,
    List<RuleItem>? frameItems,
    Map<String, dynamic>? baseExtra,
  }) {
    final merged = <String, dynamic>{...?baseExtra, ...item.extra};
    final cleanSeries = _sanitizeNonGeneric(seriesTitle);
    if (cleanSeries != null) {
      merged.putIfAbsent('__seriesTitle', () => cleanSeries);
      merged.putIfAbsent('__comicSeriesTitle', () => cleanSeries);
    }

    final cleanEpisode = _sanitizeNonGeneric(item.title);
    final shouldAttachChapters = frameItems != null &&
        frameItems.isNotEmpty &&
        EpisodeCluster.isPlayableEpisode(item) &&
        !EpisodeCluster.isNonEpisodeControlItem(item);

    if (shouldAttachChapters) {
      if (cleanEpisode != null) {
        merged.putIfAbsent('__comicEpisodeTitle', () => cleanEpisode);
      }
      if (detailUrl != null && detailUrl.trim().isNotEmpty) {
        merged.putIfAbsent('__comicDetailUrl', () => detailUrl.trim());
      }
      attachChaptersIfMissing(merged, frameItems, item);
    }
    return merged;
  }

  /// 在目标条目尚未挂载章节列表时，从当前页兄弟节点补充漫画选集上下文
  static void attachChaptersIfMissing(
    Map<String, dynamic> targetExtra,
    List<RuleItem>? frameItems,
    RuleItem item,
  ) {
    if (frameItems == null ||
        frameItems.isEmpty ||
        targetExtra['__comicChapters'] != null) {
      return;
    }
    final playlist = EpisodeCluster.buildPlayerPlaylist(frameItems, item);
    if (playlist.episodes.isNotEmpty) {
      targetExtra['__comicChapters'] = playlist.episodes;
      targetExtra['__comicEpisodeIndex'] = playlist.initialIndex;
    }
  }

  /// 为首页嵌套栈帧（子页面/详情页）内的条目点击注入漫画书名、章节名与上下话列表
  static RuleItem prepareFrameClickItem({
    required RuleItem item,
    PageFrame? topFrame,
    String? resolvedSeriesTitle,
    bool isFrameContext = true,
  }) {
    if (!isFrameContext || topFrame == null) return item;
    final seriesTitle =
        _sanitizeNonGeneric(item.extra['__comicSeriesTitle']?.toString()) ??
            _sanitizeNonGeneric(item.extra['__seriesTitle']?.toString()) ??
            _sanitizeNonGeneric(resolvedSeriesTitle) ??
            _sanitizeNonGeneric(
                topFrame.parentItem?.extra['__comicSeriesTitle']?.toString()) ??
            _sanitizeNonGeneric(
                topFrame.parentItem?.extra['__seriesTitle']?.toString()) ??
            _sanitizeNonGeneric(topFrame.pageTitle) ??
            _sanitizeNonGeneric(topFrame.parentItem?.title);
    final enrichedExtra = buildClickExtra(
      item: item,
      seriesTitle: seriesTitle,
      detailUrl: topFrame.targetUrl,
      frameItems: topFrame.items,
    );
    return item.copyWith(extra: enrichedExtra);
  }

  /// 安全解析漫画阅读器顶栏的主标题（漫画名）与副标题（章节名），彻底屏蔽 `pics://...` 等裸协议串
  static ({String comicTitle, String episodeTitle}) resolveReaderTitles(
    RuleItem item,
    HikerRule rule,
  ) {
    final safeSeries = _sanitizeNonGeneric(
          item.extra['__comicSeriesTitle']?.toString(),
        ) ??
        _sanitizeNonGeneric(item.extra['__seriesTitle']?.toString());
    final safeItemTitle = PageTitleResolver.sanitize(item.title);
    final safeEpisodeExtra = PageTitleResolver.sanitize(
      item.extra['__comicEpisodeTitle']?.toString(),
    );
    final safeRuleTitle = PageTitleResolver.sanitize(rule.title);

    final comicTitle = (safeSeries != null && safeSeries.isNotEmpty)
        ? safeSeries
        : (safeItemTitle != null && safeItemTitle.isNotEmpty)
            ? safeItemTitle
            : (safeRuleTitle != null && safeRuleTitle.isNotEmpty)
                ? safeRuleTitle
                : '图集阅览';

    final episodeTitle =
        (safeEpisodeExtra != null && safeEpisodeExtra.isNotEmpty)
            ? safeEpisodeExtra
            : (safeItemTitle != null &&
                    safeItemTitle.isNotEmpty &&
                    safeItemTitle != comicTitle)
                ? safeItemTitle
                : '多图浏览';

    return (comicTitle: comicTitle, episodeTitle: episodeTitle);
  }

  static String? _sanitizeNonGeneric(String? raw) {
    final clean = PageTitleResolver.sanitize(raw);
    if (clean == null ||
        clean.isEmpty ||
        _genericPageTitles.contains(clean) ||
        PageTitleResolver.isGenericSeriesTitle(clean)) {
      return null;
    }
    return clean;
  }
}
