import 'package:flutter/foundation.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';
import '../engine/series_analyzer.dart';
import 'line_aggregator_helpers.dart';
import 'multi_line_aggregator.dart';
import 'multi_line_tab_extractor.dart';

/// 单遍选集清洗与拓扑识别结果条目
class EpisodeTokenEntry {
  final int index;
  final RuleItem item;
  final String cleanTitle;
  final String strippedTitle;
  final bool isExplicitEp;
  final bool isCompositeControl;
  final bool isRefreshLazy;
  final bool isPlayable;
  final String episodeKey;
  final String displayTitle;
  final int sortOrder;

  const EpisodeTokenEntry({
    required this.index,
    required this.item,
    required this.cleanTitle,
    required this.strippedTitle,
    required this.isExplicitEp,
    required this.isCompositeControl,
    required this.isRefreshLazy,
    required this.isPlayable,
    required this.episodeKey,
    required this.displayTitle,
    required this.sortOrder,
  });
}

/// 整页单遍扫描生成的选集索引快照（彻底消除 4~6 遍全表正则重复计算）
class EpisodeTokenIndex {
  final List<EpisodeTokenEntry> entries;
  final Set<RuleItem> tabButtonSet;
  final int tabHeaderIndex;
  final Set<String> knownTabNames;
  final bool hasNumberedEpisodes;
  final Set<RuleItem> excludedPrefixTabs;
  final int potentialLines;

  const EpisodeTokenIndex({
    required this.entries,
    required this.tabButtonSet,
    required this.tabHeaderIndex,
    required this.knownTabNames,
    required this.hasNumberedEpisodes,
    required this.excludedPrefixTabs,
    required this.potentialLines,
  });

  static final RegExp _fastStandardEpRegex = RegExp(r'^(?:第\s*)?\d{1,4}\s*[集话期]?$');
  static final RegExp _digitRegex = RegExp(r'\d');

  /// 快速标题清洗前哨：无 HTML 标签与富文本装饰的标准集名跳过多轮重正则
  static String fastCleanTitle(String rawTitle) {
    if (rawTitle.isEmpty) return '';
    if (!rawTitle.contains('<') &&
        !rawTitle.contains('&') &&
        !rawTitle.contains('“') &&
        !rawTitle.contains('”')) {
      final t = rawTitle.trim();
      if (_fastStandardEpRegex.hasMatch(t)) return t;
    }
    return SeriesAnalyzer.cleanEpisodeTitle(rawTitle);
  }

  /// 对整张详情列表执行一次线性扫描，供聚合、剥离与统计全流程共享
  static EpisodeTokenIndex build(
    List<RuleItem> items, {
    MultiLineTabPayload? multiLineData,
    Set<String> extraTabNames = const {},
  }) {
    final tabDet = MultiLineTabExtractor.detectTabLineControls(items);
    final tabButtonSet = <RuleItem>{...tabDet.tabButtons};
    final knownTabNames = <String>{
      ...extraTabNames.map(LineAggregatorHelpers.stripDecorations),
      ...tabDet.tabButtons.map(LineAggregatorHelpers.stripDecorationsSafe),
      if (multiLineData != null) ...multiLineData.lineNames.map(LineAggregatorHelpers.stripDecorations),
    }..removeWhere((s) => s.isEmpty);

    final entries = <EpisodeTokenEntry>[];
    bool hasNumbered = false;
    int firstNumberedIdx = -1;
    final keyCounts = <String, int>{};
    int maxDup = 1;

    for (int i = 0; i < items.length; i++) {
      final it = items[i];
      final url = (it.url ?? '').trim();
      final cleanTitle = fastCleanTitle(it.title);
      final strippedTitle = LineAggregatorHelpers.stripDecorations(it.title);
      final isExplicitEp = LineAggregatorHelpers.isExplicitEpisodeTitle(it.title, url: url);
      final isCompositeControl = LineAggregatorHelpers.isCompositeControlBar(it.title, url: url);
      final isRefreshLazy = LineAggregatorHelpers.isRefreshUiLazyUrl(url);
      final playable = !tabButtonSet.contains(it) &&
          !isCompositeControl &&
          !isRefreshLazy &&
          MultiLineAggregator.isPlayableEpisode(it);

      String epKey = '';
      String displayTitle = cleanTitle;
      int sortOrder = i + 1;
      if (playable) {
        final norm = MultiLineAggregator.extractUniversalEpisodeKey(it.title, i);
        epKey = norm.key;
        displayTitle = norm.displayTitle;
        sortOrder = norm.sortOrder;
        final nextCount = (keyCounts[epKey] ?? 0) + 1;
        keyCounts[epKey] = nextCount;
        if (nextCount > maxDup) maxDup = nextCount;

        if (!hasNumbered &&
            isExplicitEp &&
            !LineAggregatorHelpers.isQualityOrSourceLabel(it.title) &&
            _digitRegex.hasMatch(it.title)) {
          hasNumbered = true;
          firstNumberedIdx = i;
        }
      }

      entries.add(EpisodeTokenEntry(
        index: i,
        item: it,
        cleanTitle: cleanTitle,
        strippedTitle: strippedTitle,
        isExplicitEp: isExplicitEp,
        isCompositeControl: isCompositeControl,
        isRefreshLazy: isRefreshLazy,
        isPlayable: playable,
        episodeKey: epKey,
        displayTitle: displayTitle,
        sortOrder: sortOrder,
      ));
    }

    final excludedPrefixTabs = <RuleItem>{};
    if (hasNumbered && firstNumberedIdx >= 2) {
      final prePlayable = entries.take(firstNumberedIdx).where((e) => e.isPlayable).toList();
      final qualCount = prePlayable.where((e) => LineAggregatorHelpers.isQualityOrSourceLabel(e.item.title)).length;
      if (qualCount >= 2 && prePlayable.every((e) => !e.isExplicitEp)) {
        for (final e in prePlayable) {
          excludedPrefixTabs.add(e.item);
        }
      }
    }

    final tabPayloadLines = multiLineData?.lineCount ?? 0;
    final tabButtonLines = tabDet.hasTabLines ? tabDet.tabButtons.length : 1;
    int sectionCount = 0;
    String? curHeader;
    bool curHasEp = false;
    for (int i = 0; i < entries.length; i++) {
      final e = entries[i];
      if (!e.isPlayable && MultiLineAggregator.isUniversalLineHeader(e.item, i, items)) {
        if (curHeader != null && curHasEp) sectionCount++;
        curHeader = e.item.title.trim();
        curHasEp = false;
        continue;
      }
      if (e.isPlayable) {
        if (curHeader != null) curHasEp = true;
      } else if (curHeader == null ||
          !LineAggregatorHelpers.isToleratedSectionGap(
            e.item,
            RegExp(r'(?:排序|正序|倒序|升序|降序|上一页|下一页)'),
            RegExp(r'(?:简介|推荐|猜你喜欢|评论)'),
          )) {
        if (curHeader != null && curHasEp) sectionCount++;
        curHeader = null;
        curHasEp = false;
      }
    }
    if (curHeader != null && curHasEp) sectionCount++;

    final potentialLines = [tabPayloadLines, tabButtonLines, sectionCount, maxDup, 1]
        .reduce((a, b) => a > b ? a : b);

    return EpisodeTokenIndex(
      entries: entries,
      tabButtonSet: tabButtonSet,
      tabHeaderIndex: tabDet.headerIndex,
      knownTabNames: knownTabNames,
      hasNumberedEpisodes: hasNumbered,
      excludedPrefixTabs: excludedPrefixTabs,
      potentialLines: potentialLines,
    );
  }

  /// 超大详情流（> 120 项）下放后台 Isolate 执行聚合，避免主 UI 线程微卡顿
  static Future<List<FusedEpisodeItem>> aggregateOffMainIfLarge(
    List<RuleItem> items, {
    bool enabled = true,
    MultiLineTabPayload? multiLineData,
  }) async {
    final hit = MultiLineAggregator.peekCachedEpisodes(items, enabled: enabled, multiLineData: multiLineData);
    if (hit != null) return hit;
    if (items.length <= 120) {
      return MultiLineAggregator.aggregateAndCollapseEpisodes(items, enabled: enabled, multiLineData: multiLineData);
    }
    final computed = await compute(
      _isolateAggregateWorker,
      (items: items, enabled: enabled, multiLineData: multiLineData),
    );
    return computed;
  }

  static List<FusedEpisodeItem> _isolateAggregateWorker(
    ({List<RuleItem> items, bool enabled, MultiLineTabPayload? multiLineData}) req,
  ) =>
      MultiLineAggregator.aggregateAndCollapseEpisodes(
        req.items,
        enabled: req.enabled,
        multiLineData: req.multiLineData,
      );

  /// 在聚合视口剔除前判断单条是否属于非剧集控制或已收拢杂项
  bool isCleanPlayableEntry(EpisodeTokenEntry e) {
    if (!e.isPlayable || tabButtonSet.contains(e.item) || excludedPrefixTabs.contains(e.item) || e.isRefreshLazy) {
      return false;
    }
    if (!e.isExplicitEp && knownTabNames.contains(e.strippedTitle)) return false;
    if (hasNumberedEpisodes && LineAggregatorHelpers.isQualityOrSourceLabel(e.item.title)) return false;
    return true;
  }

  /// 同 `ColType` 控制/分隔组件校验，避免在 `buildUnifiedViewportItems` 重复匹配正则
  static bool isButtonControlOrSeparator(RuleItem item) =>
      item.colType == ArticleColType.flexButton || item.colType == ArticleColType.scrollButton;
}
