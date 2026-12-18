import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/engine/episode_cluster.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/player/line_aggregator_helpers.dart';
import '../../../core/player/multi_line_aggregator.dart';
import '../../../core/player/multi_line_tab_extractor.dart';
import '../../../core/router/hiker_page_flags.dart';
import '../../../core/rules/comic_media_detector.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/page_frame.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../../domain/models/rule_item_filter.dart';
import '../../components/hiker_rich_text.dart';
import '../player/inline_player_bridge.dart';
import 'home_inline_player_host.dart';

/// 首页内嵌详情聚合视图结果
class HomeViewportAggregationResult {
  final List<RuleItem> items;
  final List<FusedEpisodeItem> fusedEpisodes;
  final bool aggEnabled;
  final int potentialLines;
  final int episodeCount;

  const HomeViewportAggregationResult({
    required this.items,
    required this.fusedEpisodes,
    required this.aggEnabled,
    required this.potentialLines,
    required this.episodeCount,
  });
}

/// 首页内嵌详情视口（`HomePortalPart` / `HomeNavigationPart` / `HomeActionsPart`）聚合辅助器
class HomeDetailAggregationHelper {
  HomeDetailAggregationHelper._();

  /// 判断任意压栈视口（含 detail/sdetail 及 `#fullTheme#` 或 `hiker://page/erji` 子页面详情）是否允许执行聚合净化
  static bool isAggregatableFrame(
    PageFrame? frame,
    List<RuleItem> items, {
    required bool canPopStack,
    required bool isFullscreenWebview,
  }) {
    if (!canPopStack || frame == null || isFullscreenWebview || items.isEmpty) return false;
    if (ComicMediaDetector.isNonVideoDetailFrame(rule: frame.rule, frame: frame, items: items)) {
      return false;
    }
    final flags = HikerPageFlags.parse(frame.targetUrl);
    if (flags.readTheme || flags.gameTheme) return false;
    if (items.any((it) => it.colType == ArticleColType.input)) {
      final hasEpisodes = (frame.multiLineData?.isValid ?? false) ||
          MultiLineAggregator.countPotentialLines(items, multiLineData: frame.multiLineData) >= 2 ||
          items.where(MultiLineAggregator.isPlayableEpisode).length >= 2;
      if (!hasEpisodes) return false;
    }
    return frame.entry == 'detail' || frame.entry == 'sdetail' || frame.entry == 'subpage';
  }

  /// 判断压栈视口是否触发详情直达自动播放（仅限开启聚合且支持内嵌剧场的视频详情/Tab 详情）
  static bool isAutoPlayableDetailFrame(
    PageFrame? frame,
    List<RuleItem> items,
    String? ruleTitle,
  ) {
    if (frame == null ||
        ComicMediaDetector.isNonVideoDetailFrame(rule: frame.rule, frame: frame, items: items)) {
      return false;
    }
    if (!AppSettings.instance.isAggregationEnabledForRule(ruleTitle ?? frame.rule.title)) return false;
    return HomeInlinePlayerHost.isCinemaDetailFrame(
      frame: frame,
      items: items,
      canPopStack: true,
      isTv: false,
      hasActiveInlinePlayer: false,
    );
  }

  /// 判断栈帧在聚合开启时是否应保持加载门禁：仅首线可播剧集尚未到达时维持加载，已拿到首线选集立刻解锁渲染
  static bool shouldHoldDetailLoadingForAggregation({
    required HikerRule? rule,
    required PageFrame? frame,
    required bool isFullscreenWebview,
  }) {
    if (rule == null || frame == null || isFullscreenWebview) return false;
    if (ComicMediaDetector.isNonVideoDetailFrame(rule: rule, frame: frame, items: frame.items)) {
      return false;
    }
    if (!AppSettings.instance.isAggregationEnabledForRule(rule.title)) return false;
    final flags = HikerPageFlags.parse(frame.targetUrl);
    if (flags.readTheme || flags.gameTheme) return false;
    if (frame.items.isNotEmpty && HomeInlinePlayerHost.hasAnyAutoPlayableEpisodeFast(frame.items)) {
      return false;
    }
    return frame.entry == 'detail' || frame.entry == 'sdetail' || frame.entry == 'subpage';
  }

  /// 判断门户视口在已有局部原始条目时是否仍需显示加载屏：首线已就绪时直接呈现，后台异步探测不再阻塞页面
  static bool shouldHoldPortalGridForAggregation({
    required HikerRule? rule,
    required PageFrame? frame,
    required bool canPopStack,
    required bool isFullscreenWebview,
    required bool hasActiveInlinePlayer,
    required bool effectiveLoading,
    required bool isTabProbing,
    bool isLoadingMore = false,
    bool isRefreshing = false,
  }) {
    if (!canPopStack || hasActiveInlinePlayer || isLoadingMore || isRefreshing) return false;
    if (!shouldHoldDetailLoadingForAggregation(
      rule: rule,
      frame: frame,
      isFullscreenWebview: isFullscreenWebview,
    )) {
      return false;
    }
    return effectiveLoading;
  }

  /// 帧揭示前预热视口聚合缓存，消除首个显示帧 UI 主线程重复聚类耗时
  static HomeViewportAggregationResult? prewarmFrameViewport({
    required PageFrame frame,
    required HikerRule? rule,
    required bool isFullscreenWebview,
  }) {
    if (isFullscreenWebview || frame.items.isEmpty) return null;
    final displayItems = RuleItemFilter.filterDisplayItems(
      items: frame.items,
      isRootHome: false,
      hideRuleSearch: AppSettings.instance.isHideRuleSearchInputForRule(rule?.title),
      entry: frame.entry,
      path: frame.subpagePath,
    );
    final isCinema = HomeInlinePlayerHost.isCinemaDetailFrame(
      frame: frame,
      items: frame.items,
      canPopStack: true,
      isTv: false,
      hasActiveInlinePlayer: false,
    );
    final bannerExtract = isCinema
        ? HomeInlinePlayerHost.extractHeroBanner(displayItems)
        : (banner: null, remainingItems: displayItems);
    final canAgg = isAggregatableFrame(
      frame,
      bannerExtract.remainingItems,
      canPopStack: true,
      isFullscreenWebview: isFullscreenWebview,
    );
    if (!isCinema && !canAgg) return null;
    final res = prepareViewport(
      frame: frame,
      ruleTitle: rule?.title,
      displayItems: bannerExtract.remainingItems,
      isCinemaDetail: isCinema,
      canAggregate: canAgg,
    );
    if (res.fusedEpisodes.isNotEmpty) {
      MultiLineAggregator.registerCacheAlias(
        frame.items, enabled: res.aggEnabled, multiLineData: frame.multiLineData, result: res.fusedEpisodes,
      );
    }
    return res;
  }

  static Future<MultiLineTabPayload?> extractCachedForFrame({
    required HikerRule rule, required PageFrame frame, required List<RuleItem> items, HikerIsolateRunner? existingEngine,
  }) => (frame.entry != 'detail' && frame.entry != 'sdetail' && frame.entry != 'subpage')
      ? Future.value(null)
      : MultiLineTabExtractor.extractCachedOnly(rule: rule, targetUrl: frame.targetUrl, items: items, existingEngine: existingEngine);

  /// 对 `detail` / `sdetail` / 详情类 `subpage` 栈帧执行 Tab 换线多线路穿透提取
  static Future<MultiLineTabPayload?> extractForFrame({
    required HikerRule rule, required PageFrame frame, required List<RuleItem> items,
    String? detailCode, String? preloadedHtml, HikerIsolateRunner? existingEngine, bool forceProbeWhenMissing = false, bool Function()? isCancelled,
  }) => (frame.entry != 'detail' && frame.entry != 'sdetail' && frame.entry != 'subpage')
      ? Future.value(null)
      : MultiLineTabExtractor.extractIfNeeded(
          rule: rule, targetUrl: frame.targetUrl, items: items, detailCode: detailCode,
          pageParams: frame.pageParams, preloadedHtml: preloadedHtml, existingEngine: existingEngine, forceProbeWhenMissing: forceProbeWhenMissing, isCancelled: isCancelled,
        );

  static final List<({
    List<RuleItem> displayItems,
    MultiLineTabPayload? multiLineData,
    bool aggEnabled,
    bool isCinemaDetail,
    bool canAggregate,
    HomeViewportAggregationResult result,
  })> _viewportCache = [];

  /// 读取当前已缓存的聚合选集结果（命中时避免重复聚合）
  static List<FusedEpisodeItem>? peekCachedFusedEpisodes(
    List<RuleItem> items, {
    required bool aggEnabled,
    MultiLineTabPayload? multiLineData,
  }) {
    final fromAgg = MultiLineAggregator.peekCachedEpisodes(
      items,
      enabled: aggEnabled,
      multiLineData: multiLineData,
    );
    if (fromAgg != null) return fromAgg;
    for (int i = _viewportCache.length - 1; i >= 0; i--) {
      final e = _viewportCache[i];
      if (e.aggEnabled == aggEnabled &&
          identical(e.multiLineData, multiLineData) &&
          LineAggregatorHelpers.sameRuleItemRefs(e.displayItems, items)) {
        return List<FusedEpisodeItem>.of(e.result.fusedEpisodes);
      }
    }
    return null;
  }

  /// 为首页内嵌详情渲染准备收敛后的条目流与切换胶囊状态
  static HomeViewportAggregationResult prepareViewport({
    required PageFrame? frame,
    required String? ruleTitle,
    required List<RuleItem> displayItems,
    bool isCinemaDetail = false,
    bool canAggregate = false,
  }) {
    if ((!isCinemaDetail && !canAggregate) || frame == null || displayItems.isEmpty) {
      return HomeViewportAggregationResult(
        items: displayItems,
        fusedEpisodes: const [],
        aggEnabled: false,
        potentialLines: 1,
        episodeCount: 0,
      );
    }
    final aggEnabled = AppSettings.instance.isAggregationEnabledForRule(ruleTitle);
    for (int i = _viewportCache.length - 1; i >= 0; i--) {
      final entry = _viewportCache[i];
      if (entry.aggEnabled == aggEnabled &&
          entry.isCinemaDetail == isCinemaDetail &&
          entry.canAggregate == canAggregate &&
          identical(entry.multiLineData, frame.multiLineData) &&
          LineAggregatorHelpers.sameRuleItemRefs(entry.displayItems, displayItems)) {
        return entry.result;
      }
    }
    final res = MultiLineTabExtractor.buildUnifiedViewportItems(
      displayItems,
      enabled: aggEnabled,
      multiLineData: frame.multiLineData,
    );
    final computed = HomeViewportAggregationResult(
      items: res.displayItems,
      fusedEpisodes: res.fusedEpisodes,
      aggEnabled: aggEnabled,
      potentialLines: res.potentialLines,
      episodeCount: res.fusedEpisodes.length,
    );
    _viewportCache.add((
      displayItems: List<RuleItem>.of(displayItems, growable: false),
      multiLineData: frame.multiLineData,
      aggEnabled: aggEnabled,
      isCinemaDetail: isCinemaDetail,
      canAggregate: canAggregate,
      result: computed,
    ));
    if (_viewportCache.length > 6) _viewportCache.removeAt(0);
    return computed;
  }

  /// 构造首页点击聚合选集时的多线播放列表与初始集数索引
  static ({
    String effectiveUrl,
    List<Map<String, String>> episodes,
    int initialIndex,
  }) resolvePlayPayloadAndPlaylist({
    required PageFrame? topFrame,
    required RuleItem item,
    required String fallbackUrl,
    required String? ruleTitle,
  }) {
    final fusedFromExtra = (item.extra['__fusedUrl'] ?? '').toString().trim();
    final effectiveUrl = fusedFromExtra.startsWith('{') ? fusedFromExtra : fallbackUrl;
    if (topFrame == null) {
      return (effectiveUrl: effectiveUrl, episodes: const [], initialIndex: 0);
    }

    final aggEnabled = AppSettings.instance.isAggregationEnabledForRule(ruleTitle);
    if (aggEnabled &&
        (topFrame.entry == 'detail' || topFrame.entry == 'sdetail' || topFrame.entry == 'subpage') &&
        (fusedFromExtra.isNotEmpty || (topFrame.multiLineData?.isValid ?? false))) {
      final fused = peekCachedFusedEpisodes(topFrame.items, aggEnabled: true, multiLineData: topFrame.multiLineData) ??
          MultiLineAggregator.aggregateAndCollapseEpisodes(topFrame.items, enabled: true, multiLineData: topFrame.multiLineData);
      if (fused.isNotEmpty) {
        final eps = fused
            .map((f) => <String, String>{
                  'title': f.displayTitle,
                  'url': f.toFusedPlaybackPayload(),
                  'primaryUrl': f.primaryUrl,
                  'lineCount': f.lineCount.toString(),
                })
            .toList();
        var idx = eps.indexWhere((e) => e['url'] == effectiveUrl);
        if (idx < 0) {
          final targetKey = MultiLineAggregator.extractUniversalEpisodeKey(item.title).key;
          idx = eps.indexWhere(
            (e) => MultiLineAggregator.extractUniversalEpisodeKey(e['title'] ?? '').key == targetKey,
          );
        }
        return (effectiveUrl: effectiveUrl, episodes: eps, initialIndex: idx >= 0 ? idx : 0);
      }
    }

    final playlist = EpisodeCluster.buildPlayerPlaylist(topFrame.items, item);
    return (effectiveUrl: effectiveUrl, episodes: playlist.episodes, initialIndex: playlist.initialIndex);
  }

  /// 判断点击条目是否携带完整多线融合载荷，可直接走并发赛马起播（绕过单线串行阻塞）
  static String? extractDirectFusedPayload(RuleItem item) {
    final raw = (item.extra['__fusedUrl'] ?? '').toString().trim();
    if (!raw.startsWith('{')) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map && decoded['urls'] is List && (decoded['urls'] as List).isNotEmpty) {
        return raw;
      }
    } catch (_) {}
    return null;
  }

  /// 构建首页内嵌详情页的「聚合线路 (N线) / 单线原始」切换胶囊栏
  static Widget buildAggregationToggleRow({
    required BuildContext context,
    required HomeViewportAggregationResult viewport,
    required String ruleTitle,
    required VoidCallback onToggle,
  }) {
    if (viewport.potentialLines <= 1 && !viewport.aggEnabled) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    final agg = viewport.aggEnabled;
    final lineLabel = viewport.potentialLines > 1 ? '${viewport.potentialLines}线' : '多线';
    final pillText = agg ? '聚合线路 ($lineLabel)' : '单线原始';
    final epCountText = viewport.episodeCount > 0 ? '共 ${viewport.episodeCount} 集' : '选集视图';

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Text(
            epCountText,
            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const Spacer(),
          InkWell(
            onTap: onToggle,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              constraints: const BoxConstraints(minHeight: 30),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: agg
                    ? theme.colorScheme.primary.withAlpha(30)
                    : theme.colorScheme.surfaceContainerHighest.withAlpha(140),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: agg ? theme.colorScheme.primary.withAlpha(90) : theme.dividerColor.withAlpha(80),
                  width: 0.9,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    agg ? Icons.bolt_rounded : Icons.layers_outlined,
                    size: 14,
                    color: agg ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    pillText,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      color: agg ? theme.colorScheme.primary : theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 切换指定小程序规则的聚合开关，并在开启但缺少 Tab 缓存快照时触发按需穿透
  static Future<MultiLineTabPayload?> toggleRuleAndExtract({
    required HikerRule? rule,
    required PageFrame? frame,
  }) async {
    final ruleTitle = (rule?.title ?? '').trim();
    if (ruleTitle.isEmpty) return frame?.multiLineData;
    final nextEnabled = !AppSettings.instance.isAggregationEnabledForRule(ruleTitle);
    await AppSettings.instance.setRuleAggregationOverride(ruleTitle, nextEnabled);
    if (!nextEnabled || rule == null || frame == null || frame.multiLineData != null) {
      return frame?.multiLineData;
    }
    return MultiLineTabExtractor.extractIfNeeded(
      rule: rule,
      targetUrl: frame.targetUrl,
      items: frame.items,
      detailCode: frame.resolvedCode ?? frame.inlineRule ?? rule.detailFindRule ?? rule.sdetailFindRule,
      pageParams: frame.pageParams,
      preloadedHtml: frame.parentHtml,
      forceProbeWhenMissing: true,
    );
  }

  /// 辅助格式化分集播放标题
  static String formatTitle(PageFrame? topFrame, String itemTitle, String? ruleName) {
    final isDetail = topFrame?.entry == 'detail' || topFrame?.entry == 'sdetail';
    final rawFrameTitle = HomeInlinePlayerHost.resolveSeriesTitle(topFrame);
    final rn = (ruleName ?? '').trim();
    final seriesTitle = (isDetail && rawFrameTitle.isNotEmpty && rawFrameTitle.toLowerCase() != rn.toLowerCase())
        ? rawFrameTitle
        : '';
    final cleanEp = HikerRichText.getPlainText(itemTitle).trim();
    if (seriesTitle.isNotEmpty && cleanEp.isNotEmpty && !cleanEp.contains(seriesTitle)) {
      return '$seriesTitle - $cleanEp';
    }
    return cleanEp.isNotEmpty ? cleanEp : (seriesTitle.isNotEmpty ? seriesTitle : '正在播放');
  }

  /// 构建或复用内嵌播放请求；仅当前栈帧满足影院内嵌条件时启用，杜绝非影院子页误置内嵌态引发顶底栏与安全区上拉跳动
  static InlinePlaybackRequest? buildInlineRequestIfAllowed({
    required HikerRule? rule,
    required PageFrame? topFrame,
    required RuleItem item,
    required String url,
    required String title,
    required bool isTv,
    required int stackDepth,
  }) {
    final aggEnabled = AppSettings.instance.isAggregationEnabledForRule(rule?.title);
    if (!aggEnabled || rule == null || AppSettings.isExplicitNonVideoRule(rule) || isTv || stackDepth <= 1 || topFrame == null) {
      return null;
    }
    final canHostInline = HomeInlinePlayerHost.isCinemaDetailFrame(
      frame: topFrame,
      items: topFrame.items,
      canPopStack: stackDepth > 1,
      isTv: isTv,
      hasActiveInlinePlayer: true,
    );
    if (!canHostInline) return null;
    const isDetailFrame = true;
    final resolved = resolvePlayPayloadAndPlaylist(
      topFrame: topFrame,
      item: item,
      fallbackUrl: url,
      ruleTitle: rule.title,
    );
    final playUrl = resolved.effectiveUrl;
    final seriesTitle = HomeInlinePlayerHost.resolveSeriesTitle(topFrame);
    final sourceUrl = (item.url ?? '').trim().isNotEmpty ? item.url! : playUrl;
    final inlineRule = (isDetailFrame && (topFrame.inlineRule ?? '').trim().isNotEmpty) ? topFrame.inlineRule : null;
    return InlinePlaybackRequest(
      sessionKey: topFrame.sessionId,
      frameSessionId: topFrame.sessionId,
      videoUrl: playUrl,
      sourceUrl: sourceUrl,
      title: formatTitle(topFrame, title, rule.title),
      seriesTitle: seriesTitle.isNotEmpty ? seriesTitle : null,
      ruleTitle: rule.title,
      detailUrl: topFrame.targetUrl,
      detailInlineRule: inlineRule,
      detailExtra: HomeInlinePlayerHost.buildDetailExtra(topFrame, isDetailFrame),
      episodes: resolved.episodes.isNotEmpty ? resolved.episodes : null,
      initialEpisodeIndex: resolved.initialIndex,
    );
  }
}
