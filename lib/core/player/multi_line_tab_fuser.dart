import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';
import 'line_aggregator_helpers.dart';
import 'multi_line_aggregator.dart';
import 'multi_line_tab_extractor.dart';

/// 动态 Tab 换线多线路剥离、高质量融合与视口剧集替换器
class MultiLineTabFuser {
  MultiLineTabFuser._();

  static final RegExp _htmlTagRegex = RegExp(r'<[^>]*>');

  /// 从单条 Tab 页面结果中精准提取真实可播选集，彻底剔除 `▸ 播放线路`、换线 Tab 按钮及排序/统计控制条
  static List<RuleItem> extractEpisodesFromTabPage(
    List<RuleItem> pageItems, {
    Set<String> extraTabNames = const {},
  }) {
    if (pageItems.isEmpty) return const [];
    final det = MultiLineTabExtractor.detectTabLineControls(pageItems);
    final tabButtonSet = <RuleItem>{...det.tabButtons};
    final tabNames = <String>{
      ...extraTabNames,
      ...det.tabButtons.map((b) => LineAggregatorHelpers.stripDecorations(b.title)).where((s) => s.isNotEmpty),
    };
    return pageItems.where((it) {
      if (tabButtonSet.contains(it)) return false;
      if (!LineAggregatorHelpers.isExplicitEpisodeTitle(it.title) &&
          tabNames.contains(LineAggregatorHelpers.stripDecorations(it.title))) {
        return false;
      }
      if (LineAggregatorHelpers.isCompositeControlBar(it.title) ||
          LineAggregatorHelpers.isRefreshUiLazyUrl(it.url ?? '')) {
        return false;
      }
      return MultiLineAggregator.isPlayableEpisode(it);
    }).toList();
  }

  /// 将 Tab 穿透提取的 `multiLineData` 融合为唯一一套高画质优先的选集（对齐 Electron 嫁接 sampleEp colType/@lazyRule）
  static List<FusedEpisodeItem> aggregateTabLinesWithPayload(
    MultiLineTabPayload payload, {
    List<RuleItem> rawItems = const [],
    Set<String> extraTabNames = const {},
  }) {
    if (payload.lines.isEmpty) return const [];
    final rawTabs = rawItems.isNotEmpty ? MultiLineTabExtractor.detectTabLineControls(rawItems).tabButtons : const <RuleItem>[];
    final allTabNames = <String>{
      ...extraTabNames,
      ...rawTabs.map(LineAggregatorHelpers.stripDecorationsSafe),
      ...payload.lineNames.map(LineAggregatorHelpers.stripDecorations),
    }..removeWhere((s) => s.isEmpty);

    final sampleEp = rawItems.cast<RuleItem?>().firstWhere(
          (it) => it != null && MultiLineAggregator.isPlayableEpisode(it),
          orElse: () => null,
        );
    final epColType = sampleEp?.colType ?? ArticleColType.text4;
    final sampleUrl = (sampleEp?.url ?? '').trim();
    final hasSampleLazy = sampleUrl.contains('@lazyRule=');
    final sampleBaseUrl = hasSampleLazy ? sampleUrl.split('@lazyRule=').first.trim() : '';
    final lazySuffix = hasSampleLazy ? '@lazyRule=${sampleUrl.split('@lazyRule=').skip(1).join('@lazyRule=').trim()}' : '';

    String buildUrl(String rawUrl) {
      if (lazySuffix.isEmpty || rawUrl.contains('@lazyRule=') || rawUrl.contains('.m3u8') || rawUrl.contains('.mp4')) {
        return rawUrl;
      }
      final adapted = (sampleBaseUrl.isNotEmpty && sampleBaseUrl != 'hiker://empty')
          ? lazySuffix.replaceAll(sampleBaseUrl, rawUrl)
          : lazySuffix;
      return '$rawUrl$adapted';
    }

    final episodeMap = <String, ({
      String displayTitle,
      int sortOrder,
      List<({RuleItem item, String lineTitle, int score})> candidates,
    })>{};

    for (int lIdx = 0; lIdx < payload.lines.length; lIdx++) {
      final rawName = lIdx < payload.lineNames.length ? payload.lineNames[lIdx] : '线路 ${lIdx + 1}';
      final lineName = MultiLineTabExtractor.cleanTabButtonTitle(rawName, lIdx);
      final lineScore = LineAggregatorHelpers.calculateLineScore(lineName, lIdx);
      final lineItems = payload.lines[lIdx];
      final lineTabSet = <RuleItem>{...MultiLineTabExtractor.detectTabLineControls(lineItems).tabButtons};

      for (int idx = 0; idx < lineItems.length; idx++) {
        final rawEp = lineItems[idx];
        final epUrl = (rawEp.url ?? '').trim();
        final strippedTitle = LineAggregatorHelpers.stripDecorations(rawEp.title);
        if (epUrl.isEmpty || epUrl == 'hiker://empty') continue;
        if (lineTabSet.contains(rawEp) ||
            (!LineAggregatorHelpers.isExplicitEpisodeTitle(rawEp.title) &&
                allTabNames.contains(strippedTitle)) ||
            LineAggregatorHelpers.isCompositeControlBar(rawEp.title) ||
            LineAggregatorHelpers.isRefreshUiLazyUrl(epUrl)) {
          continue;
        }
        final adaptedEp = rawEp.copyWith(
          colType: rawEp.colType == ArticleColType.text1 ? epColType : rawEp.colType,
          url: buildUrl(epUrl),
        );
        final norm = MultiLineAggregator.extractUniversalEpisodeKey(adaptedEp.title, idx, lineItems.length);
        final plainTitle = adaptedEp.title.replaceAll(_htmlTagRegex, '').trim();
        final entry = episodeMap.putIfAbsent(norm.key, () => (
          displayTitle: plainTitle.isNotEmpty ? plainTitle : norm.displayTitle,
          sortOrder: norm.sortOrder,
          candidates: [],
        ));
        entry.candidates.add((item: adaptedEp, lineTitle: lineName, score: lineScore));
      }
    }

    final sortedKeys = episodeMap.keys.toList()
      ..sort((a, b) {
        final c = episodeMap[a]!.sortOrder.compareTo(episodeMap[b]!.sortOrder);
        return c != 0 ? c : a.compareTo(b);
      });

    final result = <FusedEpisodeItem>[];
    for (int i = 0; i < sortedKeys.length; i++) {
      final key = sortedKeys[i];
      final entry = episodeMap[key]!;
      final ranked = List.of(entry.candidates)..sort((a, b) => b.score.compareTo(a.score));
      final primary = ranked.first;
      final sources = ranked
          .map((c) => AggregatedLineSource(name: c.lineTitle, url: (c.item.url ?? '').trim(), rawItem: c.item))
          .toList();
      final backups = ranked.skip(1).map((c) => c.item).toList();
      result.add(FusedEpisodeItem(
        episodeIndex: i,
        episodeKey: key,
        displayTitle: entry.displayTitle,
        primaryUrl: (primary.item.url ?? '').trim(),
        primaryItem: primary.item,
        backupSources: backups,
        sources: sources,
      ));
    }
    return result;
  }

  /// 按当前详情规则将原始条目标记剥离并原位注入唯一聚合剧集流（用于首页内嵌详情 `StaggeredGrid`）
  static ({
    List<RuleItem> displayItems,
    List<FusedEpisodeItem> fusedEpisodes,
    int maxLineCount,
    int potentialLines,
  }) buildUnifiedViewportItems(
    List<RuleItem> items, {
    required bool enabled,
    MultiLineTabPayload? multiLineData,
  }) {
    if (items.isEmpty) {
      return (displayItems: items, fusedEpisodes: const [], maxLineCount: 1, potentialLines: 1);
    }
    final tabDetection = MultiLineTabExtractor.detectTabLineControls(items);
    final rawPotential = LineAggregatorHelpers.countPotentialLines(
      items,
      isPlayableEpisode: MultiLineAggregator.isPlayableEpisode,
      isUniversalLineHeader: MultiLineAggregator.isUniversalLineHeader,
      extractEpisodeKey: (it, idx) => MultiLineAggregator.extractUniversalEpisodeKey(it.title, idx).key,
    );
    final tabPotential = multiLineData?.lineCount ?? tabDetection.tabButtons.length;
    final potentialLines = [rawPotential, tabPotential, 1].reduce((a, b) => a > b ? a : b);

    final fused = MultiLineAggregator.aggregateAndCollapseEpisodes(
      items,
      enabled: enabled,
      multiLineData: multiLineData,
    );
    final maxLines = fused.fold<int>(1, (m, f) => f.lineCount > m ? f.lineCount : m);
    if (!enabled || fused.isEmpty || (maxLines <= 1 && (multiLineData == null || !multiLineData.isValid))) {
      return (displayItems: items, fusedEpisodes: fused, maxLineCount: maxLines, potentialLines: potentialLines);
    }

    final excluded = <RuleItem>{...tabDetection.tabButtons};
    if (tabDetection.headerIndex >= 0) excluded.add(items[tabDetection.headerIndex]);
    for (final ep in fused) {
      excluded.add(ep.primaryItem);
      excluded.addAll(ep.backupSources);
      excluded.addAll(ep.sources.map((s) => s.rawItem));
    }

    final knownTabNames = <String>{
      ...tabDetection.tabButtons.map(LineAggregatorHelpers.stripDecorationsSafe),
      if (multiLineData != null) ...multiLineData.lineNames.map(LineAggregatorHelpers.stripDecorationsSafe),
    }..removeWhere((s) => s.isEmpty);

    int insertAt = -1;
    final cleanPrefixAndRest = <RuleItem>[];
    for (int i = 0; i < items.length; i++) {
      final it = items[i];
      final isTabNamedPill = !LineAggregatorHelpers.isExplicitEpisodeTitle(it.title) &&
          knownTabNames.contains(LineAggregatorHelpers.stripDecorations(it.title));
      final isRemoved = excluded.contains(it) ||
          isTabNamedPill ||
          MultiLineAggregator.isUniversalLineHeader(it, i, items) ||
          MultiLineTabExtractor.isTabLineSectionHeader(it, i, items) ||
          MultiLineAggregator.isPlayableEpisode(it) ||
          LineAggregatorHelpers.isCompositeControlBar(it.title);
      if (isRemoved) {
        if (insertAt < 0) insertAt = cleanPrefixAndRest.length;
        continue;
      }
      cleanPrefixAndRest.add(it);
    }
    if (insertAt < 0) insertAt = cleanPrefixAndRest.length;

    final fusedRuleItems = fused.map((f) {
      final base = f.primaryItem;
      final fusedUrl = f.toFusedPlaybackPayload();
      return base.copyWith(
        title: f.displayTitle,
        extra: <String, dynamic>{
          ...base.extra,
          '__fusedUrl': fusedUrl,
          '__backupLinesCount': f.lineCount,
        },
      );
    }).toList();

    final out = <RuleItem>[
      ...cleanPrefixAndRest.take(insertAt),
      ...fusedRuleItems,
      ...cleanPrefixAndRest.skip(insertAt),
    ];
    return (
      displayItems: out,
      fusedEpisodes: fused,
      maxLineCount: maxLines > 1 ? maxLines : potentialLines,
      potentialLines: potentialLines,
    );
  }
}
