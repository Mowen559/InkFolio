import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/agent/agent_fuzzy_matcher.dart';
import '../../../core/config/app_settings.dart';
import '../../../core/database/app_database.dart';
import '../../../core/engine/episode_cluster.dart';
import '../../../core/player/multi_line_aggregator.dart';
import '../../../core/player/multi_line_tab_extractor.dart';
import '../../../core/router/hiker_action_parser.dart';
import '../../../core/router/hiker_page_flags.dart';
import '../../../domain/models/page_frame.dart';
import '../../../domain/models/rule_item.dart';
import '../../components/hiker_rich_text.dart';
import '../player/inline_player_bridge.dart';

/// 详情页历史进度续播与首集默认直起播决策结果
class DetailAutoPlayTarget {
  final int episodeIndex;
  final String url;
  final String episodeTitle;
  final Duration? initialPosition;
  final bool fromHistory;

  const DetailAutoPlayTarget({
    required this.episodeIndex,
    required this.url,
    required this.episodeTitle,
    this.initialPosition,
    this.fromHistory = false,
  });
}

/// 首页内嵌详情自动起播解析结果（完整保留多线融合载荷与选集清单）
class HomeFrameAutoPlayTarget {
  final int episodeIndex;
  final String fusedUrl;
  final String episodeTitle;
  final List<Map<String, String>> episodes;
  final RuleItem anchorItem;
  final Duration? initialPosition;
  final bool fromHistory;

  const HomeFrameAutoPlayTarget({
    required this.episodeIndex,
    required this.fusedUrl,
    required this.episodeTitle,
    required this.episodes,
    required this.anchorItem,
    this.initialPosition,
    this.fromHistory = false,
  });
}

typedef DetailHistoryLookup = Future<Map<String, dynamic>?> Function(String ruleTitle, String detailUrl);

/// 聚合模式自动播放与观看进度续播解析器
class DetailAutoPlayResolver {
  DetailAutoPlayResolver._();

  /// 将聚类选集转为详情页/播放器统一选集列表结构
  static List<Map<String, String>> buildEpisodePayloadMaps(List<ClusteredEpisode> clustered) {
    return clustered.map((c) {
      final backups = c.sources.isNotEmpty
          ? c.sources.where((s) => s.url.trim() != c.primaryUrl.trim()).map((s) => s.toJson()).toList()
          : c.backupSources
              .where((b) => (b.url ?? '').trim() != c.primaryUrl.trim())
              .map((b) => {'name': b.title, 'url': b.url ?? ''})
              .toList();
      return {
        'title': c.displayTitle,
        'url': c.toFusedPlaybackPayload(),
        'primaryUrl': c.primaryUrl,
        'lineCount': c.lineCount.toString(),
        'backupSources': jsonEncode(backups),
      };
    }).toList();
  }

  /// 为独立 `DetailPage` 解析优先续播集数/断点（无历史时默认回落第一集）
  static Future<DetailAutoPlayTarget?> resolveDetailTarget({
    required String ruleTitle,
    required String detailUrl,
    required List<Map<String, String>> episodes,
    String? explicitEpisodeTitle,
    int? explicitProgress,
    int fallbackEpisodeIndex = 0,
    required int Function(List<Map<String, String>>, String) findMatchingEpisodeIndex,
    DetailHistoryLookup? historyLookupOverride,
    bool preferDbHistory = false,
  }) async {
    if (episodes.isEmpty) return null;

    String histTitle = preferDbHistory ? '' : (explicitEpisodeTitle ?? '').trim();
    int histProgress = preferDbHistory ? 0 : (explicitProgress ?? 0);

    if (histTitle.isEmpty && detailUrl.trim().isNotEmpty) {
      try {
        final lookup = historyLookupOverride ?? AppDatabase.instance.getDetailHistory;
        final row = await lookup(ruleTitle, detailUrl);
        if (row != null) {
          histTitle = (row['episode_title']?.toString() ?? '').trim();
          histProgress = (row['progress'] as int?) ?? 0;
        }
      } catch (_) {}
    }

    if (preferDbHistory && histTitle.isEmpty) {
      histTitle = (explicitEpisodeTitle ?? '').trim();
      histProgress = explicitProgress ?? histProgress;
    }

    if (histTitle.isNotEmpty) {
      var idx = findMatchingEpisodeIndex(episodes, histTitle);
      if (idx < 0 && explicitEpisodeTitle != null && fallbackEpisodeIndex >= 0 && fallbackEpisodeIndex < episodes.length) {
        idx = fallbackEpisodeIndex;
      }
      if (idx >= 0 && idx < episodes.length) {
        final matched = episodes[idx];
        final epUrl = (matched['url'] ?? '').trim();
        if (epUrl.isNotEmpty) {
          return DetailAutoPlayTarget(
            episodeIndex: idx,
            url: epUrl,
            episodeTitle: matched['title'] ?? '',
            initialPosition: histProgress > 3 ? Duration(seconds: histProgress) : null,
            fromHistory: true,
          );
        }
      }
    }

    final firstUrl = (episodes.first['url'] ?? '').trim();
    if (firstUrl.isEmpty) return null;
    return DetailAutoPlayTarget(
      episodeIndex: 0,
      url: firstUrl,
      episodeTitle: episodes.first['title'] ?? '',
      initialPosition: (explicitProgress != null && explicitProgress > 3) ? Duration(seconds: explicitProgress) : null,
      fromHistory: false,
    );
  }

  /// 为首页内嵌详情栈帧解析聚合直达起播目标（携带完整多线载荷及历史断点）
  static Future<HomeFrameAutoPlayTarget?> resolveHomeFrameTarget({
    required String ruleTitle,
    required String detailUrl,
    required List<RuleItem> items,
    required bool multiLineAggregation,
    MultiLineTabPayload? multiLineData,
    DetailHistoryLookup? historyLookupOverride,
  }) async {
    if (items.isEmpty && (multiLineData == null || !multiLineData.isValid)) return null;
    final clustered = EpisodeCluster.aggregateAndCollapseEpisodes(
      items,
      enabled: multiLineAggregation,
      multiLineData: multiLineData,
    );
    final playable = clustered.where((c) => _isPlayableVideoItem(c.primaryItem)).toList();
    if (playable.isEmpty) return null;

    final episodes = buildEpisodePayloadMaps(playable);
    final resolved = await resolveDetailTarget(
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      episodes: episodes,
      findMatchingEpisodeIndex: _matchEpisodeByNormalizedTitle,
      historyLookupOverride: historyLookupOverride,
    );
    if (resolved == null) return null;

    return HomeFrameAutoPlayTarget(
      episodeIndex: resolved.episodeIndex,
      fusedUrl: resolved.url,
      episodeTitle: resolved.episodeTitle,
      episodes: episodes,
      anchorItem: playable[resolved.episodeIndex].primaryItem,
      initialPosition: resolved.initialPosition,
      fromHistory: resolved.fromHistory,
    );
  }

  static bool _isPlayableVideoItem(RuleItem candidate) {
    final url = (candidate.url ?? '').trim();
    if (url.isEmpty || url == 'hiker://empty') return false;
    if (url.startsWith('hiker://page/') || url.startsWith('hiker://search')) return false;
    if (HikerActionParser.parseRuleAction(url) != null) return false;
    final flags = HikerPageFlags.parse(url);
    if (flags.readTheme || flags.fullTheme || flags.gameTheme) return false;
    final script = HikerActionParser.parseScriptAction(url);
    if (script != null && (script.marker == 'lazyRule' || script.marker == 'webLazyRule')) return true;
    final nav = HikerActionParser.parseNavigation(url);
    return nav.kind == HikerNavKind.video ||
        (nav.kind == HikerNavKind.webview &&
            RegExp(r'(?:/play/|/vodplay/|/vod-play/|\.m3u8|\.mp4)', caseSensitive: false).hasMatch(url));
  }

  static int _matchEpisodeByNormalizedTitle(List<Map<String, String>> eps, String targetTitle) {
    final targetKey = MultiLineAggregator.extractUniversalEpisodeKey(targetTitle).key;
    final cleanTarget = MultiLineAggregator.stripDecorations(targetTitle).toLowerCase();
    for (int i = 0; i < eps.length; i++) {
      final t = eps[i]['title'] ?? '';
      if (t == targetTitle) return i;
      if (MultiLineAggregator.extractUniversalEpisodeKey(t).key == targetKey) return i;
      final clean = MultiLineAggregator.stripDecorations(t).toLowerCase();
      if (cleanTarget.isNotEmpty && (clean == cleanTarget || clean.contains(cleanTarget) || cleanTarget.contains(clean))) {
        return i;
      }
    }
    return -1;
  }

  static String formatSeriesEpisodeTitle(PageFrame frame, String episodeTitle) {
    final series = HikerRichText.getPlainText(frame.pageTitle).trim();
    return (series.isNotEmpty && !episodeTitle.contains(series)) ? '$series - $episodeTitle' : episodeTitle;
  }

  static InlinePlaybackRequest toInlinePlaybackRequest({
    required PageFrame frame,
    required HomeFrameAutoPlayTarget target,
    required String? ruleTitle,
    required Map<String, dynamic>? detailExtra,
  }) {
    final series = HikerRichText.getPlainText(frame.pageTitle).trim();
    return InlinePlaybackRequest(
      sessionKey: frame.sessionId,
      frameSessionId: frame.sessionId,
      videoUrl: target.fusedUrl,
      sourceUrl: target.fusedUrl,
      title: formatSeriesEpisodeTitle(frame, target.episodeTitle),
      seriesTitle: series.isNotEmpty ? series : null,
      ruleTitle: ruleTitle,
      detailUrl: frame.targetUrl,
      detailInlineRule: (frame.inlineRule ?? '').trim().isNotEmpty ? frame.inlineRule : null,
      detailExtra: detailExtra,
      episodes: target.episodes,
      initialEpisodeIndex: target.episodeIndex,
      initialPosition: target.initialPosition,
    );
  }

  /// 一键调度首页详情帧自动起播（自动识别聚合开关与历史续播，并在 TV/宽屏之间安全分流）
  static Future<void> dispatchHomeFrameAutoPlay({
    required BuildContext context,
    required PageFrame topFrame,
    required String? ruleTitle,
    required List<RuleItem> items,
    required bool isTv,
    required bool forceManual,
    required bool hasActiveInlinePlayer,
    required Set<String> autoPlayedFrameIds,
    required Map<String, dynamic>? detailExtra,
    required bool Function() isCurrentFrameActive,
    required void Function(InlinePlaybackRequest req) onStartInline,
  }) async {
    final aggEnabled = AppSettings.instance.isAggregationEnabledForRule(ruleTitle ?? topFrame.rule.title);
    if (hasActiveInlinePlayer || !aggEnabled || AppSettings.isExplicitNonVideoRule(topFrame.rule)) return;
    if (!forceManual && (!AppSettings.instance.autoPlayOnDetailEnter || autoPlayedFrameIds.contains(topFrame.sessionId))) {
      return;
    }
    if (!forceManual) autoPlayedFrameIds.add(topFrame.sessionId);
    final target = await resolveHomeFrameTarget(
      ruleTitle: ruleTitle ?? '',
      detailUrl: topFrame.targetUrl,
      items: items,
      multiLineAggregation: aggEnabled,
      multiLineData: topFrame.multiLineData,
    );
    if (target == null || !isCurrentFrameActive() || !context.mounted) return;
    final req = toInlinePlaybackRequest(
      frame: topFrame,
      target: target,
      ruleTitle: ruleTitle,
      detailExtra: detailExtra,
    );
    if (!isTv) {
      onStartInline(req);
      return;
    }
    Navigator.of(context).pushNamed('/player', arguments: {
      'videoUrl': req.videoUrl, 'sourceUrl': req.sourceUrl, 'title': req.title,
      if (req.seriesTitle != null) 'seriesTitle': req.seriesTitle,
      'ruleTitle': req.ruleTitle, 'detailUrl': req.detailUrl,
      'episodes': req.episodes, 'initialEpisodeIndex': req.initialEpisodeIndex,
      if (req.initialPosition != null) 'initialPosition': req.initialPosition,
    });
  }

  /// 按 Agent 自然语言集数指令解析目标集数下标
  static int matchAgentEpisodeIndex(
    List<Map<String, String>> eps,
    String epQuery,
    int Function(List<Map<String, String>>, String) fallbackMatcher,
  ) {
    if (eps.isEmpty) return -1;
    final norm = AgentFuzzyMatcher.normalizeEpisode(epQuery);
    if (norm.isLatestOrLast) return eps.length - 1;
    if (norm.oneBasedIndex != null) return (norm.oneBasedIndex! - 1).clamp(0, eps.length - 1);
    if (norm.relativeOffset != 0) return (norm.relativeOffset > 0 ? 1 : 0).clamp(0, eps.length - 1);
    return fallbackMatcher(eps, epQuery);
  }
}
