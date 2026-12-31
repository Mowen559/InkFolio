import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/engine/episode_cluster.dart';
import '../../../core/engine/hiker_isolate_runner.dart';
import '../../../core/engine/hiker_ui_actions.dart';
import '../../../core/engine/js_engine.dart';
import '../../../core/player/episode_preloader_service.dart';
import '../../../core/player/multi_line_tab_extractor.dart';
import '../../../core/router/hiker_action.dart';
import '../../../core/router/hiker_media_router.dart';
import '../../../core/rules/comic_media_detector.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/hiker_rich_text.dart';

/// 影视详情页二级规则加载与选集聚类引擎
class DetailRuleLoader {
  final HikerRule rule;
  final RuleItem rootItem;
  final String cleanTargetUrl;
  final String? effectiveInlineRule;
  final String? autoPlayEpisodeTitle;
  final int? initialProgress;
  final List<Map<String, String>>? fallbackEpisodes;
  final int fallbackEpisodeIndex;
  final String? fallbackVideoUrl;
  final void Function(VoidCallback fn) setState;
  final bool Function() isMounted;
  final void Function({
    required String url,
    required String title,
    int index,
    Duration? initialPosition,
  }) onAutoPlayMatched;

  List<RuleItem> detailItems = [];
  List<Map<String, String>> episodes = [];
  List<ClusteredEpisode> clusteredEpisodes = [];
  MultiLineTabPayload? multiLineData;
  String? _lastDetailCode;
  String? _lastPreloadedHtml;
  Map<String, dynamic>? _lastPageParams;
  int maxLineCount = 1;
  bool hasAutoPlayedFromHistory = false;
  bool usedSnapshotFallback = false;
  String? pageTitle;
  bool isLoading = true;
  String? errorMessage;
  HikerIsolateRunner? jsEngine;
  Timer? _asyncTabProbeTimer;
  bool _isProbingAsyncTabs = false;
  bool _isExecutingLoad = false;

  DetailRuleLoader({
    required this.rule,
    required this.rootItem,
    required this.cleanTargetUrl,
    required this.effectiveInlineRule,
    required this.autoPlayEpisodeTitle,
    this.initialProgress,
    this.fallbackEpisodes,
    this.fallbackEpisodeIndex = 0,
    this.fallbackVideoUrl,
    required this.setState,
    required this.isMounted,
    required this.onAutoPlayMatched,
  });

  void dispose() {
    _asyncTabProbeTimer?.cancel();
    _isExecutingLoad = _isProbingAsyncTabs = false;
    jsEngine?.dispose();
  }

  bool get isComic => ComicMediaDetector.isComicDetail(
        rule: rule,
        rootItem: rootItem,
        cleanTargetUrl: cleanTargetUrl,
        detailItems: detailItems,
        episodes: episodes,
        pageParams: _lastPageParams ?? const {},
      );

  bool get isNovel {
    final col = rule.colType.toLowerCase();
    final ruleType = (rule.type ?? '').toLowerCase();
    final title = (rule.title + rootItem.title).toLowerCase();
    return ruleType == 'read' ||
        col.contains('novel') ||
        col.contains('book') ||
        title.contains('小说') ||
        title.contains('阅读');
  }

  bool get isAudio {
    return HikerMediaRouter.prefersAudio(rule) ||
        RegExp(r'听书|有声书|音乐|电台').hasMatch(rootItem.title);
  }

  bool get isSeriesDetailMode {
    final hasMultiOrEpisodes = maxLineCount >= 2 || (multiLineData?.isValid ?? false) || episodes.length >= 2;
    if (detailItems.any((it) => it.colType == ArticleColType.input) && !hasMultiOrEpisodes) return false;
    final rawTitle = HikerRichText.getPlainText(pageTitle ?? rootItem.title).trim();
    if (rawTitle == '搜索' || rawTitle.contains('设置') || rawTitle.contains('管理') || rawTitle == '我的') {
      return false;
    }
    if (episodes.isEmpty) return false;
    if (usedSnapshotFallback) return true;
    if (episodes.length == 1) {
      final epTitle = episodes.first['title'] ?? '';
      if (epTitle == '搜索' || epTitle == '提交' || epTitle == '确定') {
        return false;
      }
      final hasCover = rootItem.img != null &&
          rootItem.img!.isNotEmpty &&
          !rootItem.img!.startsWith('hiker://');
      final fromHistoryOrSnapshot = (fallbackEpisodes != null && fallbackEpisodes!.isNotEmpty) ||
          (autoPlayEpisodeTitle != null && autoPlayEpisodeTitle!.trim().isNotEmpty);
      return hasCover || fromHistoryOrSnapshot || maxLineCount >= 2 || (multiLineData?.isValid ?? false);
    }
    return true;
  }

  void applyUiActions(List<HikerUiAction> actions) {
    if (!isMounted()) return;
    final newItems = HikerUiActions.applyActions(detailItems, actions);
    updateDetailItems(newItems);
    _scheduleAsyncTabProbeIfNeeded(newItems);
  }

  void _scheduleAsyncTabProbeIfNeeded(List<RuleItem> items) {
    if (_isExecutingLoad || multiLineData != null || _isProbingAsyncTabs) return;
    if (!AppSettings.instance.isAggregationEnabledForRule(rule.title)) return;
    if (!MultiLineTabExtractor.detectTabLineControls(items).hasTabLines) return;
    _isProbingAsyncTabs = true;
    _asyncTabProbeTimer?.cancel();
    _asyncTabProbeTimer = Timer(const Duration(milliseconds: 50), () async {
      if (!isMounted() || multiLineData != null) {
        _isProbingAsyncTabs = false;
        return;
      }
      try {
        final probed = await MultiLineTabExtractor.extractIfNeeded(
          rule: rule, targetUrl: cleanTargetUrl, items: detailItems,
          detailCode: _lastDetailCode, pageParams: _lastPageParams, preloadedHtml: _lastPreloadedHtml,
        );
        if (isMounted() && probed != null && probed.isValid) {
          multiLineData = probed;
          updateDetailItems(detailItems);
        }
      } finally {
        _isProbingAsyncTabs = false;
        if (isLoading && !_isExecutingLoad && isMounted()) setState(() => isLoading = false);
      }
    });
  }

  void updateDetailItems(List<RuleItem> items) {
    if (!isMounted()) return;
    final (clustered, eps, maxLines) = _buildClusteredEpisodes(items, fallbackDirect: false);
    final holdAgg = AppSettings.instance.isAggregationEnabledForRule(rule.title) &&
        !isNovel && !isComic && !isAudio && _isExecutingLoad && !items.any(EpisodeCluster.isPlayableEpisode);
    setState(() {
      detailItems = items;
      if (eps.isNotEmpty) {
        clusteredEpisodes = clustered;
        maxLineCount = maxLines;
        episodes = eps;
      }
      isLoading = holdAgg;
    });
  }

  int findMatchingEpisodeIndex(List<Map<String, String>> eps, String targetTitle) {
    if (eps.isEmpty) return -1;
    final cleanTarget = HikerRichText.getPlainText(targetTitle).trim();
    if (cleanTarget.isEmpty) return 0;

    var idx = eps.indexWhere((ep) => HikerRichText.getPlainText(ep['title'] ?? '').trim() == cleanTarget);
    if (idx >= 0) return idx;

    final numRegex = RegExp(r'\d+');
    final targetMatch = numRegex.firstMatch(cleanTarget);
    if (targetMatch != null) {
      final targetNum = int.tryParse(targetMatch.group(0)!);
      if (targetNum != null) {
        idx = eps.indexWhere((ep) {
          final epClean = HikerRichText.getPlainText(ep['title'] ?? '').trim();
          final epMatch = numRegex.firstMatch(epClean);
          return epMatch != null && int.tryParse(epMatch.group(0)!) == targetNum;
        });
        if (idx >= 0) return idx;
      }
    }

    idx = eps.indexWhere((ep) {
      final epClean = HikerRichText.getPlainText(ep['title'] ?? '').trim();
      return epClean.isNotEmpty && (epClean.contains(cleanTarget) || cleanTarget.contains(epClean));
    });
    if (idx >= 0) return idx;

    return eps.length == 1 ? 0 : -1;
  }

  /// 执行详情页规则加载与选集聚类
  Future<void> loadDetail() async {
    _isExecutingLoad = true;
    setState(() {
      isLoading = true;
      errorMessage = null;
    });

    bool hasReceivedUiAction = false;
    jsEngine?.dispose();
    final engine = HikerIsolateRunner(rule: rule);
    jsEngine = engine;

    engine.onInitialResult = (initialItems) {
      if (isMounted() && jsEngine == engine) {
        updateDetailItems(initialItems);
      }
    };
    engine.onUiAction = (action) {
      hasReceivedUiAction = true;
      if (isMounted() && jsEngine == engine) {
        applyUiActions([action]);
      }
    };

    final pageParams = HikerActionDispatcher.extractPageParams(rootItem, cleanTargetUrl);
    _lastPageParams = pageParams;

    try {
      await engine.initSandbox(
        currentUrl: cleanTargetUrl,
        page: 1,
        initialPageParams: pageParams,
      );

      if (!isMounted() || jsEngine != engine) return;

      final (code, dynamicTitle) = await _resolveDetailCodeAndTitle(engine);
      final items = code.isNotEmpty ? await engine.executeCode(code) : <RuleItem>[];
      _lastDetailCode = code;
      _lastPreloadedHtml = engine.preloadedHtml;
      _lastPageParams = engine.pageParams.isNotEmpty ? engine.pageParams : pageParams;

      if (!isMounted() || jsEngine != engine) return;

      final effectiveItems = (hasReceivedUiAction && detailItems.isNotEmpty)
          ? List<RuleItem>.from(detailItems)
          : (items.isNotEmpty ? items : List<RuleItem>.from(detailItems));

      multiLineData = await MultiLineTabExtractor.extractCachedOnly(
        rule: rule,
        targetUrl: cleanTargetUrl,
        items: effectiveItems,
        existingEngine: engine,
      );

      if (!isMounted() || jsEngine != engine) return;

      final (clustered, liveEps, maxLines) = _buildClusteredEpisodes(effectiveItems);
      _isExecutingLoad = false;
      final fromFallback = liveEps.isEmpty &&
          ((fallbackEpisodes != null && fallbackEpisodes!.isNotEmpty) ||
              ((fallbackVideoUrl?.trim().isNotEmpty ?? false) && (initialProgress != null || autoPlayEpisodeTitle != null)));
      final eps = liveEps.isNotEmpty
          ? liveEps
          : (fallbackEpisodes != null && fallbackEpisodes!.isNotEmpty
              ? List<Map<String, String>>.from(fallbackEpisodes!)
              : ((fallbackVideoUrl?.trim().isNotEmpty ?? false) && (initialProgress != null || autoPlayEpisodeTitle != null)
                  ? [{'title': (autoPlayEpisodeTitle?.trim().isNotEmpty ?? false) ? autoPlayEpisodeTitle! : '正片', 'url': fallbackVideoUrl!}]
                  : liveEps));

      setState(() {
        if (dynamicTitle != null && dynamicTitle.isNotEmpty) {
          pageTitle = dynamicTitle;
        }
        if (!hasReceivedUiAction || detailItems.isEmpty) {
          detailItems = effectiveItems.isNotEmpty ? effectiveItems : [rootItem];
        }
        clusteredEpisodes = clustered;
        maxLineCount = maxLines;
        episodes = eps;
        usedSnapshotFallback = fromFallback;
        isLoading = false;
      });

      _triggerHistoryAutoPlayIfNeeded(eps);
      if (!hasAutoPlayedFromHistory && eps.isNotEmpty && AppSettings.isLikelyVideoOrAnimeRule(rule) && !isNovel && !isComic && !isAudio) {
        EpisodePreloaderService.instance.preloadEpisodeAt(
          episodes: eps, episodeIndex: 0, ruleTitle: rule.title, detailUrl: cleanTargetUrl, pageParams: _lastPageParams,
        );
      }
      if (multiLineData == null) _scheduleAsyncTabProbeIfNeeded(effectiveItems);
    } catch (e) {
      if (!isMounted() || jsEngine != engine) return;
      final savedEps = fallbackEpisodes;
      if (savedEps != null && savedEps.isNotEmpty) {
        final safeIdx = fallbackEpisodeIndex.clamp(0, savedEps.length - 1);
        final targetEp = savedEps[safeIdx];
        final epUrl = (targetEp['url'] ?? '').trim().isNotEmpty ? targetEp['url']! : (fallbackVideoUrl ?? rootItem.url ?? '');
        setState(() {
          if (detailItems.isEmpty) detailItems = [rootItem];
          episodes = List<Map<String, String>>.from(savedEps);
          usedSnapshotFallback = true;
          errorMessage = null;
          isLoading = false;
        });
        if (!hasAutoPlayedFromHistory && epUrl.isNotEmpty) {
          hasAutoPlayedFromHistory = true;
          final initPos = (initialProgress != null && initialProgress! > 3) ? Duration(seconds: initialProgress!) : null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (isMounted()) onAutoPlayMatched(url: epUrl, title: '${rootItem.title} - ${targetEp['title'] ?? ''}', index: safeIdx, initialPosition: initPos);
          });
        }
        return;
      }
      final fallbackUrl = (fallbackVideoUrl ?? rootItem.url ?? '').trim();
      if (fallbackUrl.isNotEmpty && (initialProgress != null || autoPlayEpisodeTitle != null)) {
        final epLabel = (autoPlayEpisodeTitle != null && autoPlayEpisodeTitle!.trim().isNotEmpty) ? autoPlayEpisodeTitle!.trim() : '正片';
        setState(() {
          if (detailItems.isEmpty) detailItems = [rootItem];
          episodes = [{'title': epLabel, 'url': fallbackUrl}];
          usedSnapshotFallback = true;
          errorMessage = null;
          isLoading = false;
        });
        if (!hasAutoPlayedFromHistory) {
          hasAutoPlayedFromHistory = true;
          final initPos = (initialProgress != null && initialProgress! > 3) ? Duration(seconds: initialProgress!) : null;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (isMounted()) onAutoPlayMatched(url: fallbackUrl, title: rootItem.title, index: 0, initialPosition: initPos);
          });
        }
        return;
      }
      setState(() {
        errorMessage = e.toString();
        isLoading = false;
      });
    } finally {
      _isExecutingLoad = false;
    }
  }

  Future<(String, String?)> _resolveDetailCodeAndTitle(HikerIsolateRunner engine) async {
    String code = '';
    String? dynamicTitle;

    if (effectiveInlineRule != null && effectiveInlineRule!.trim().isNotEmpty) {
      code = HikerJsEngine.cleanJsCodePrefix(effectiveInlineRule!);
    }

    if (code.isEmpty && cleanTargetUrl.startsWith('hiker://page/')) {
      final path = cleanTargetUrl
          .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
          .split('?')[0]
          .split('#')[0]
          .trim();
      code = (await engine.getSubPageRule(path)) ?? '';
      final subPageInfo = await engine.getSubPage(path);
      if (subPageInfo != null && subPageInfo['name'] != null) {
        dynamicTitle = subPageInfo['name'].toString();
      }
    }

    if (code.isEmpty) {
      code = rule.detailFindRule ?? '';
    }
    if (code.isEmpty) {
      code = (await engine.getSubPageRule('erji')) ??
          (await engine.getSubPageRule('二级')) ??
          (await engine.getSubPageRule('detail')) ??
          (await engine.getSubPageRule('ej')) ??
          (await engine.getSubPageRule('vod')) ??
          '';
    }
    if (code.isEmpty && rule.pages != null) {
      code = _extractDetailRuleFromPagesJson(rule.pages!);
    }
    if (code.isEmpty && (rule.sdetailFindRule?.trim().isNotEmpty ?? false)) {
      code = rule.sdetailFindRule!;
    }
    return (code, dynamicTitle);
  }

  String _extractDetailRuleFromPagesJson(String pagesJson) {
    try {
      final pagesList = jsonDecode(pagesJson);
      if (pagesList is! List) return '';
      for (final p in pagesList.whereType<Map>()) {
        final n = p['name']?.toString() ?? '', path = p['path']?.toString() ?? '';
        if (n.contains('二级') || n.contains('详情') || const {'erji', 'detail', 'ej', 'vod'}.contains(path)) {
          final r = p['rule']?.toString() ?? '';
          if (r.isNotEmpty) return r;
        }
      }
    } catch (_) {}
    return '';
  }

  /// 切换聚合开关后若缺少 Tab 缓存快照则按需穿透探测并刷新选集视图
  Future<void> refreshAfterAggregationToggle() async {
    if (multiLineData == null && MultiLineTabExtractor.detectTabLineControls(detailItems).hasTabLines) {
      _isProbingAsyncTabs = true;
      try {
        multiLineData = await MultiLineTabExtractor.extractIfNeeded(
          rule: rule, targetUrl: cleanTargetUrl, items: detailItems, detailCode: _lastDetailCode,
          pageParams: _lastPageParams ?? HikerActionDispatcher.extractPageParams(rootItem, cleanTargetUrl),
          preloadedHtml: _lastPreloadedHtml,
        );
      } finally { _isProbingAsyncTabs = false; }
    }
    updateDetailItems(detailItems);
  }

  (List<ClusteredEpisode>, List<Map<String, String>>, int) _buildClusteredEpisodes(
    List<RuleItem> items, {
    bool fallbackDirect = true,
  }) {
    final enabled = AppSettings.instance.isAggregationEnabledForRule(rule.title);
    final clustered = EpisodeCluster.aggregateAndCollapseEpisodes(
      items,
      enabled: enabled,
      multiLineData: multiLineData,
    );
    final eps = <Map<String, String>>[];
    int maxLines = 1;

    for (final c in clustered) {
      if (c.lineCount > maxLines) maxLines = c.lineCount;
      final backups = c.sources.isNotEmpty
          ? c.sources.where((s) => s.url.trim() != c.primaryUrl.trim()).map((s) => s.toJson()).toList()
          : c.backupSources.where((b) => (b.url ?? '').trim() != c.primaryUrl.trim()).map((b) => {'name': b.title, 'url': b.url ?? ''}).toList();
      final rawExtra = c.primaryItem.extra;
      eps.add({
        'title': c.displayTitle, 'url': c.toFusedPlaybackPayload(),
        'primaryUrl': c.primaryUrl, 'lineCount': c.lineCount.toString(), 'backupSources': jsonEncode(backups),
        if (rawExtra.isNotEmpty) 'itemExtra': jsonEncode(rawExtra),
      });
    }

    if (fallbackDirect && eps.isEmpty) {
      final rawUrl = rootItem.url ?? '';
      final hasDirectMedia = rawUrl.contains('.m3u8') || rawUrl.contains('.mp4') || rawUrl.contains('#isVideo=true#') || rawUrl.startsWith('video://');
      if (hasDirectMedia) {
        final plainTitle = HikerRichText.getPlainText(rootItem.title).trim();
        eps.add({'title': plainTitle.isNotEmpty ? plainTitle : '立即播放', 'url': rawUrl});
      }
    }

    if (!enabled && maxLines <= 1) {
      final potential = EpisodeCluster.countPotentialLines(items, multiLineData: multiLineData);
      if (potential > maxLines) maxLines = potential;
    }

    return (clustered, eps, maxLines);
  }

  void _triggerHistoryAutoPlayIfNeeded(List<Map<String, String>> eps) {
    if (hasAutoPlayedFromHistory ||
        autoPlayEpisodeTitle == null ||
        autoPlayEpisodeTitle!.isEmpty ||
        eps.isEmpty) {
      return;
    }

    hasAutoPlayedFromHistory = true;
    var matchIdx = findMatchingEpisodeIndex(eps, autoPlayEpisodeTitle!);
    if (matchIdx < 0 && fallbackEpisodeIndex >= 0 && fallbackEpisodeIndex < eps.length) {
      matchIdx = fallbackEpisodeIndex;
    }
    if (matchIdx >= 0) {
      final matched = eps[matchIdx];
      final epUrl = matched['url'] ?? '';
      if (epUrl.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!isMounted()) return;
          onAutoPlayMatched(
            url: epUrl,
            title: '${rootItem.title} - ${matched['title'] ?? ''}',
            index: matchIdx,
            initialPosition: initialProgress != null && initialProgress! > 3
                ? Duration(seconds: initialProgress!)
                : null,
          );
        });
      }
    }
  }
}
