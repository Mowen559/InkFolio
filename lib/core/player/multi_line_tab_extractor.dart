import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show visibleForTesting;
import '../../domain/models/col_type.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../config/app_settings.dart';
import '../database/app_database.dart';
import '../engine/hiker_isolate_runner.dart';
import '../engine/sandbox/hiker_storage_bridge.dart';
import '../router/hiker_action_parser.dart';
import 'line_aggregator_helpers.dart';
import 'multi_line_aggregator.dart';
import 'multi_line_tab_cache.dart';
import 'multi_line_tab_fuser.dart';

/// 动态 Tab 换线规则穿透提取到的多线路完整快照载荷（对齐 Electron `multiLineData`）
class MultiLineTabPayload {
  final List<String> lineNames;
  final List<List<RuleItem>> lines;

  const MultiLineTabPayload({
    required this.lineNames,
    required this.lines,
  });

  int get lineCount => lines.length;
  bool get isValid => lines.length >= 2;
}

typedef TabStorageLookup = Future<List<String>> Function(String urlMd5);
typedef TabSandboxProbe = Future<MultiLineTabPayload?> Function({
  required HikerRule rule,
  required String targetUrl,
  required List<RuleItem> items,
  required List<RuleItem> tabButtons,
  String? detailCode,
  Map<String, dynamic>? pageParams,
  String? preloadedHtml,
});

/// 动态 Tab 换线多线路穿透与收敛引擎（对齐 Electron `rule-context-builder.js` + `aggregateTabLinesWithPayload`）
class MultiLineTabExtractor {
  MultiLineTabExtractor._();

  static final RegExp _tabHeaderTitleRegex = RegExp(
    r'^(?:播放线路|线路列表|线路选择|切换线路|切换片源|播放源|资源线路|片源选择|片源|换源|选源|线路)(?:[\s·:：|/\\_-]*(?:共?\d+[条线个]?|点击切换|切换|列表))?$',
    caseSensitive: false,
  );
  static final RegExp _tabActionUrlRegex = RegExp(
    r'(?:@lazyRule=|lazyRule=|putVar|putMyVar|setItem|refreshPage|updateItemUi|js:|^\.js:)',
    caseSensitive: false,
  );
  static const Set<ArticleColType> _tabColSet = {
    ArticleColType.scrollButton, ArticleColType.flexButton,
    ArticleColType.text2, ArticleColType.text3, ArticleColType.text4, ArticleColType.text5,
  };
  static final RegExp _tabLeadingMarkRegex = RegExp(r'^[•·●◆▶▸✓✔★☆\s]+');
  static final RegExp _activeTabHintRegex = RegExp(r'^[•·●◆▶▸✓✔]|#[0-9a-fA-F]{6}|“”|<font', caseSensitive: false);

  /// 探测详情页中的 Tab 动态换线区（支持异构按钮混排与最多 32 条线路，优先命中 `▸ 播放线路` 标题直属区）
  static ({bool hasTabLines, List<RuleItem> tabButtons, int headerIndex}) detectTabLineControls(
    List<RuleItem> items,
  ) {
    if (items.isEmpty) return (hasTabLines: false, tabButtons: const [], headerIndex: -1);

    ({bool hasTabLines, List<RuleItem> tabButtons, int headerIndex})? fallbackMatch;
    for (int i = 0; i < items.length; i++) {
      final col = items[i].colType;
      if (!_tabColSet.contains(col)) continue;
      if (LineAggregatorHelpers.isCompositeControlBar(items[i].title, url: items[i].url ?? '')) continue;
      final isFirstTextCol = col != ArticleColType.scrollButton && col != ArticleColType.flexButton;
      if (isFirstTextCol && LineAggregatorHelpers.isExplicitEpisodeTitle(items[i].title, url: items[i].url ?? '')) continue;

      int end = i;
      while (end < items.length) {
        final c = items[end].colType;
        if (!_tabColSet.contains(c)) break;
        if (LineAggregatorHelpers.isCompositeControlBar(items[end].title, url: items[end].url ?? '')) break;
        final cIsText = c != ArticleColType.scrollButton && c != ArticleColType.flexButton;
        if (cIsText && LineAggregatorHelpers.isExplicitEpisodeTitle(items[end].title, url: items[end].url ?? '')) break;
        end++;
      }
      final run = items.sublist(i, end);
      if (run.length >= 2 && run.length <= 32) {
        final hasHeaderAbove = i > 0 && isTabLineSectionHeader(items[i - 1], i - 1, items);
        final scriptCount = run.where((b) => _tabActionUrlRegex.hasMatch(b.url ?? '')).length;
        final hasActiveEmptyOrMarked = run.any(
          (b) => ((b.url ?? '').trim().isEmpty || (b.url ?? '').trim() == 'hiker://empty') || _activeTabHintRegex.hasMatch(b.title.trim()),
        );
        final qualityOrLabelCount = run.where((b) => LineAggregatorHelpers.isQualityOrSourceLabel(b.title)).length;
        final hasEpisodesAfter = items.skip(end).any((it) => MultiLineAggregator.isPlayableEpisode(it));
        final allTextCols = run.every((b) => b.colType != ArticleColType.scrollButton && b.colType != ArticleColType.flexButton);
        if (hasHeaderAbove && (!allTextCols || scriptCount >= 1 || qualityOrLabelCount >= 1)) {
          return (
            hasTabLines: true,
            tabButtons: List<RuleItem>.unmodifiable(run),
            headerIndex: i - 1,
          );
        }
        final hasEnoughTabScripts = scriptCount >= 2 || (run.length == 2 && scriptCount == 1 && hasActiveEmptyOrMarked);
        final looksLikeTextTabBar = allTextCols
            ? (hasEpisodesAfter && (hasEnoughTabScripts || (qualityOrLabelCount >= 2 && items.skip(end).any((it) => LineAggregatorHelpers.isExplicitEpisodeTitle(it.title)))))
            : (hasEnoughTabScripts && hasEpisodesAfter);
        if (fallbackMatch == null && looksLikeTextTabBar) {
          fallbackMatch = (
            hasTabLines: true,
            tabButtons: List<RuleItem>.unmodifiable(run),
            headerIndex: -1,
          );
        }
      }
      i = end - 1;
    }
    return fallbackMatch ?? (hasTabLines: false, tabButtons: const [], headerIndex: -1);
  }

  /// 判定条目是否为动态换线区的标题（如 `▸ 播放线路` / `线路`）或 Tab 换线按钮
  static bool isTabLineSectionHeader(RuleItem item, int index, List<RuleItem> allItems) {
    final rawNoHtml = item.title.replaceAll(RegExp(r'<[^>]*>'), '').replaceFirst(_tabLeadingMarkRegex, '').trim();
    final clean = LineAggregatorHelpers.stripDecorations(item.title);
    if (clean.isEmpty || (!_tabHeaderTitleRegex.hasMatch(clean) && !_tabHeaderTitleRegex.hasMatch(rawNoHtml))) {
      return false;
    }
    for (int j = index + 1; j < allItems.length && j <= index + 4; j++) {
      final col = allItems[j].colType;
      if (col == ArticleColType.scrollButton ||
          col == ArticleColType.flexButton ||
          col == ArticleColType.text2 ||
          col == ArticleColType.text3 ||
          col == ArticleColType.text4 ||
          col == ArticleColType.text5) {
        return true;
      }
    }
    return false;
  }

  static String cleanTabButtonTitle(String rawTitle, int fallbackIdx) {
    final plain = rawTitle.replaceAll(RegExp(r'<[^>]*>'), '').replaceFirst(_tabLeadingMarkRegex, '').trim();
    return plain.isNotEmpty ? plain : '线路 ${fallbackIdx + 1}';
  }

  static String normalizeCleanUrl(String rawUrl) {
    var clean = rawUrl.trim();
    if (clean.contains('@rule=')) clean = clean.split('@rule=')[0].trim();
    if (clean.contains('#') && !clean.contains('#/')) clean = clean.split('#')[0].trim();
    return clean;
  }

  /// 0ms 快路径缓存检索（内存 LRU + hk_storage + 带 TTL 快照，绝不阻塞触发 JS 沙箱探测）
  static Future<MultiLineTabPayload?> extractCachedOnly({
    required HikerRule rule,
    required String targetUrl,
    required List<RuleItem> items,
    HikerIsolateRunner? existingEngine,
    TabStorageLookup? storageLookupOverride,
  }) async {
    if (!detectTabLineControls(items).hasTabLines) return null;
    if (existingEngine != null) await HikerIsolateRunner.drainStorageWrites();
    final cleanUrl = normalizeCleanUrl(targetUrl);
    final candidates = <String>{if (cleanUrl.isNotEmpty) cleanUrl, if (targetUrl.trim().isNotEmpty) targetUrl.trim()};
    return MultiLineTabCache.loadCached(
      ruleTitle: rule.title,
      candidateUrls: candidates,
      storageLookupOverride: storageLookupOverride,
    );
  }

  /// 两级穿透提取动态 Tab 多线路快照：
  /// Level 1 始终尝试 0ms 缓存穿透；
  /// Level 2 在开启聚合且缺少缓存时异步探测并持久化 TTL 快照。
  static Future<MultiLineTabPayload?> extractIfNeeded({
    required HikerRule rule,
    required String targetUrl,
    required List<RuleItem> items,
    String? detailCode,
    Map<String, dynamic>? pageParams,
    String? preloadedHtml,
    HikerIsolateRunner? existingEngine,
    bool forceProbeWhenMissing = false,
    bool Function()? isCancelled,
    TabStorageLookup? storageLookupOverride,
    TabSandboxProbe? sandboxProbeOverride,
  }) async {
    final detection = detectTabLineControls(items);
    if (!detection.hasTabLines || isCancelled?.call() == true) return null;

    if (existingEngine != null) {
      await HikerIsolateRunner.drainStorageWrites();
    }

    final cleanUrl = normalizeCleanUrl(targetUrl);
    final candidateUrls = <String>{if (cleanUrl.isNotEmpty) cleanUrl, if (targetUrl.trim().isNotEmpty) targetUrl.trim()};
    final level1 = await MultiLineTabCache.loadCached(
      ruleTitle: rule.title,
      candidateUrls: candidateUrls,
      storageLookupOverride: storageLookupOverride,
    );
    if (level1 != null && level1.isValid) return level1;

    final shouldProbe = forceProbeWhenMissing || AppSettings.instance.isAggregationEnabledForRule(rule.title);
    if (!shouldProbe) return null;

    final effectiveTarget = cleanUrl.isNotEmpty ? cleanUrl : targetUrl;
    final probed = sandboxProbeOverride != null
        ? await sandboxProbeOverride(
            rule: rule,
            targetUrl: effectiveTarget,
            items: items,
            tabButtons: detection.tabButtons,
            detailCode: detailCode,
            pageParams: pageParams,
            preloadedHtml: preloadedHtml,
          )
        : await _defaultSandboxProbe(
            rule: rule,
            targetUrl: effectiveTarget,
            items: items,
            tabButtons: detection.tabButtons,
            detailCode: detailCode,
            pageParams: pageParams,
            preloadedHtml: preloadedHtml,
            existingEngine: existingEngine,
            isCancelled: isCancelled,
          );
    if (probed != null && probed.isValid && sandboxProbeOverride == null) {
      unawaited(MultiLineTabCache.saveCached(
        ruleTitle: rule.title,
        candidateUrls: candidateUrls,
        payload: probed,
      ));
    }
    return probed;
  }

  /// 解析 `hk_storage` 中的 `{lines, lineNames}` 快照（兼容二次 JSON 字符串编码）
  static MultiLineTabPayload? tryParseStoragePayload(String rawValue) {
    if (rawValue.trim().isEmpty) return null;
    try {
      dynamic decoded = jsonDecode(rawValue);
      if (decoded is String && decoded.trim().startsWith('{')) {
        decoded = jsonDecode(decoded);
      }
      if (decoded is! Map) return null;
      final rawLines = decoded['lines'];
      if (rawLines is! List || rawLines.length < 2) return null;
      final rawNames = decoded['lineNames'] is List ? decoded['lineNames'] as List : const [];

      final lines = <List<RuleItem>>[];
      final names = <String>[];
      for (int i = 0; i < rawLines.length; i++) {
        final rawEpList = rawLines[i];
        if (rawEpList is! List || rawEpList.isEmpty) continue;
        final parsedEps = <RuleItem>[];
        for (final ep in rawEpList) {
          if (ep is Map) {
            final epMap = Map<String, dynamic>.from(ep);
            epMap['col_type'] ??= epMap['colType'] ?? 'text_4';
            parsedEps.add(RuleItem.fromJson(epMap));
          }
        }
        if (parsedEps.isNotEmpty) {
          lines.add(parsedEps);
          final rawName = i < rawNames.length ? (rawNames[i]?.toString() ?? '') : '';
          names.add(cleanTabButtonTitle(rawName, names.length));
        }
      }
      if (lines.length < 2) return null;
      return MultiLineTabPayload(lineNames: names, lines: lines);
    } catch (_) {
      return null;
    }
  }

  static Future<MultiLineTabPayload?> _defaultSandboxProbe({
    required HikerRule rule,
    required String targetUrl,
    required List<RuleItem> items,
    required List<RuleItem> tabButtons,
    String? detailCode,
    Map<String, dynamic>? pageParams,
    String? preloadedHtml,
    HikerIsolateRunner? existingEngine,
    bool Function()? isCancelled,
  }) async {
    final code = (detailCode ?? rule.detailFindRule ?? rule.sdetailFindRule ?? '').trim();
    if (code.isEmpty || tabButtons.length < 2) return null;

    int activeIdx = tabButtons.indexWhere(
      (b) => RegExp(r'^[•●✓▶▸]|#[0-9a-fA-F]{6}|“”').hasMatch(b.title.trim()),
    );
    if (activeIdx < 0) activeIdx = 0;

    final rawLines = <List<RuleItem>>[];
    final names = <String>[];
    final knownTabNames = tabButtons.map((b) => LineAggregatorHelpers.stripDecorations(b.title)).where((s) => s.isNotEmpty).toSet();
    final activePlayable = extractEpisodesFromTabPage(items, extraTabNames: knownTabNames);
    if (activePlayable.isNotEmpty) {
      rawLines.add(activePlayable);
      names.add(cleanTabButtonTitle(tabButtons[activeIdx].title, 0));
    }

    final snapshot = <String, String>{};
    try {
      snapshot.addAll(await AppDatabase.instance.getScopedVars(rule.title));
      snapshot.addAll(HikerStorageBridge.scopedSnapshot(rule.title));
    } catch (_) {}

    final ownsEngine = existingEngine == null;
    final engine = existingEngine ?? HikerIsolateRunner(rule: rule, timeout: const Duration(milliseconds: 4500));
    final effectiveHtml = preloadedHtml ?? existingEngine?.preloadedHtml;
    final prevRefresh = engine.onRefresh;
    final prevInit = engine.onInitialResult;
    final prevUi = engine.onUiAction;
    final prevBack = engine.onBack;
    final prevTitle = engine.onPageTitleChanged;
    final prevVarChanged = engine.onVarChanged;
    final prevVarRemoved = engine.onVarRemoved;
    final prevMemoryVarChanged = engine.onMemoryVarChanged;
    final prevMemoryVarRemoved = engine.onMemoryVarRemoved;
    final touchedKeys = <String>{};

    engine.onRefresh = null;
    engine.onInitialResult = null;
    engine.onUiAction = null;
    engine.onBack = null;
    engine.onPageTitleChanged = null;
    engine.onVarChanged = (k, v) => touchedKeys.add(k);
    engine.onVarRemoved = (k) => touchedKeys.add(k);
    engine.onMemoryVarChanged = (k, v) => touchedKeys.add(k);
    engine.onMemoryVarRemoved = (k) => touchedKeys.add(k);

    final watch = Stopwatch()..start();
    int probed = 0;
    try {
      if (ownsEngine) {
        await engine.initSandbox(
          currentUrl: targetUrl,
          page: 1,
          input: targetUrl,
          initialHtml: effectiveHtml,
          initialPageParams: pageParams,
        );
      }
      for (int i = 0; i < tabButtons.length && probed < 5; i++) {
        if (i == activeIdx || isCancelled?.call() == true) {
          if (isCancelled?.call() == true) break;
          continue;
        }
        final budgetMs = rawLines.length < 2 ? 5500 : (rawLines.length >= 4 ? 2200 : 3500);
        if (watch.elapsedMilliseconds > budgetMs) break;
        final tab = tabButtons[i];
        final script = HikerActionParser.parseScriptAction(tab.url ?? '');
        if (script == null) continue;
        probed++;
        final rawJs = script.executionCode;
        final basePrefix = (script.baseUrl.isNotEmpty && script.baseUrl != 'hiker://empty')
            ? 'var input = ${jsonEncode(script.baseUrl)}; '
            : '';
        await engine.executeCode('js:$basePrefix$rawJs', fromAction: true);
        if (isCancelled?.call() == true || (watch.elapsedMilliseconds > 5500 && rawLines.length >= 2)) break;
        final nextItems = await engine.executeCode(code);
        if (isCancelled?.call() == true) break;
        final nextPlayable = extractEpisodesFromTabPage(nextItems, extraTabNames: knownTabNames);
        if (nextPlayable.isNotEmpty) {
          rawLines.add(nextPlayable);
          names.add(cleanTabButtonTitle(tab.title, names.length));
        }
      }
    } catch (_) {
    } finally {
      if (!ownsEngine && probed > 0 && touchedKeys.isNotEmpty && activeIdx >= 0 && activeIdx < tabButtons.length && isCancelled?.call() != true) {
        final restoreScript = HikerActionParser.parseScriptAction(tabButtons[activeIdx].url ?? '');
        if (restoreScript != null) {
          try {
            final basePrefix = (restoreScript.baseUrl.isNotEmpty && restoreScript.baseUrl != 'hiker://empty')
                ? 'var input = ${jsonEncode(restoreScript.baseUrl)}; '
                : '';
            await engine.executeCode('js:$basePrefix${restoreScript.executionCode}', fromAction: true);
          } catch (_) {}
        }
      }
      engine.onRefresh = prevRefresh;
      engine.onInitialResult = prevInit;
      engine.onUiAction = prevUi;
      engine.onBack = prevBack;
      engine.onPageTitleChanged = prevTitle;
      engine.onVarChanged = prevVarChanged;
      engine.onVarRemoved = prevVarRemoved;
      engine.onMemoryVarChanged = prevMemoryVarChanged;
      engine.onMemoryVarRemoved = prevMemoryVarRemoved;
      await HikerIsolateRunner.drainStorageWrites();
      if (ownsEngine) {
        engine.dispose();
      }
      await restoreTouchedVariables(
        ruleTitle: rule.title,
        snapshot: snapshot,
        touchedKeys: touchedKeys,
        persistToDb: false,
      );
    }
    return rawLines.length >= 2 ? MultiLineTabPayload(lineNames: names, lines: rawLines) : null;
  }

  /// 仅针对探测期间实际变更过的变量键做精确回滚/清理，实时探测仅还原内存缓存避免阻塞 SQLite 锁
  @visibleForTesting
  static Future<int> restoreTouchedVariables({
    required String ruleTitle,
    required Map<String, String> snapshot,
    required Set<String> touchedKeys,
    Future<void> Function(String key, String value)? putVarOverride,
    Future<void> Function(String key)? clearVarOverride,
    bool persistToDb = true,
  }) async {
    if (touchedKeys.isEmpty) return 0;
    final expanded = <String>{};
    final prefix = '$ruleTitle@';
    for (final raw in touchedKeys) {
      if (raw.isEmpty) continue;
      expanded.add(raw);
      if (ruleTitle.isNotEmpty) {
        if (!raw.contains('@')) {
          expanded.add('$prefix$raw');
        } else if (raw.startsWith(prefix)) {
          expanded.add(raw.substring(prefix.length));
        }
      }
    }
    int writeOps = 0;
    for (final k in expanded) {
      try {
        if (snapshot.containsKey(k)) {
          final restoredVal = snapshot[k]!;
          HikerStorageBridge.updateVarMemoryCache(k, restoredVal, ruleTitle);
          if (persistToDb || putVarOverride != null) {
            await (putVarOverride ?? AppDatabase.instance.putVar)(k, restoredVal);
            writeOps++;
          }
        } else {
          HikerStorageBridge.clearVarMemoryCache(k, ruleTitle);
          if (persistToDb || clearVarOverride != null) {
            await (clearVarOverride ?? AppDatabase.instance.clearVar)(k);
            writeOps++;
          }
        }
      } catch (_) {}
    }
    return writeOps;
  }

  /// 从单条 Tab 页面结果中精准提取真实可播选集，彻底剔除 `▸ 播放线路`、换线 Tab 按钮及排序/统计控制条
  static List<RuleItem> extractEpisodesFromTabPage(
    List<RuleItem> pageItems, {
    Set<String> extraTabNames = const {},
  }) =>
      MultiLineTabFuser.extractEpisodesFromTabPage(pageItems, extraTabNames: extraTabNames);

  /// 将 Tab 穿透提取的 `multiLineData` 融合为唯一一套高画质优先的选集，并按原位置替换剥离 Tab 控件
  static List<FusedEpisodeItem> aggregateTabLinesWithPayload(
    MultiLineTabPayload payload, {
    List<RuleItem> rawItems = const [],
    Set<String> extraTabNames = const {},
  }) =>
      MultiLineTabFuser.aggregateTabLinesWithPayload(
        payload,
        rawItems: rawItems,
        extraTabNames: extraTabNames,
      );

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
  }) =>
      MultiLineTabFuser.buildUnifiedViewportItems(items, enabled: enabled, multiLineData: multiLineData);
}
