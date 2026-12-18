import '../../core/config/app_settings.dart';
import '../../core/database/app_database.dart';
import '../../core/history/history_episode_matcher.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/hiker_rich_text.dart';
import '../pages/player/inline_player_bridge.dart';

/// DeepApp / DSL 详情页历史续播提示状态
class DslDetailResumeHint {
  final String episodeTitle;
  final int progressSeconds;
  final String? videoUrl;
  final bool isPlaying;

  const DslDetailResumeHint({
    this.episodeTitle = '',
    this.progressSeconds = 0,
    this.videoUrl,
    this.isPlaying = false,
  });

  bool get hasEpisode => episodeTitle.trim().isNotEmpty;

  DslDetailResumeHint copyWith({
    String? episodeTitle,
    int? progressSeconds,
    String? videoUrl,
    bool? isPlaying,
  }) =>
      DslDetailResumeHint(
        episodeTitle: episodeTitle ?? this.episodeTitle,
        progressSeconds: progressSeconds ?? this.progressSeconds,
        videoUrl: videoUrl ?? this.videoUrl,
        isPlaying: isPlaying ?? this.isPlaying,
      );
}

/// 在多线路分集矩阵中定位到的目标集坐标
class DslEpisodeMatchResult {
  final int lineIndex;
  final int episodeIndex;
  final int chunkIndex;
  final Map<String, dynamic> episode;

  const DslEpisodeMatchResult({
    required this.lineIndex,
    required this.episodeIndex,
    required this.chunkIndex,
    required this.episode,
  });
}

typedef DslDetailHistoryLookup = Future<Map<String, dynamic>?> Function(
  String ruleTitle,
  String detailUrl, {
  String? seriesTitle,
});

/// DeepApp / DSL 详情页历史选集匹配、Tab/分页定位与单次自动续播协调器
class DslDetailResumeHelper {
  DslDetailResumeHelper._();

  static const String stateHintKey = '__resumeHint';

  static DslDetailResumeHint? readHintFromState(Map<String, dynamic> state) {
    final raw = state[stateHintKey];
    if (raw is DslDetailResumeHint) return raw;
    if (raw is Map) {
      return DslDetailResumeHint(
        episodeTitle: raw['episodeTitle']?.toString() ?? '',
        progressSeconds: int.tryParse('${raw['progressSeconds'] ?? 0}') ?? 0,
        videoUrl: raw['videoUrl']?.toString(),
        isPlaying: raw['isPlaying'] == true,
      );
    }
    return null;
  }

  static List<String> stripSharedEpisodePrefix(List<String> names) {
    final normalized = [
      for (final raw in names)
        raw.trim().replaceFirst(RegExp(r'^F\^'), '').replaceFirst(RegExp(r'\.(?:mp4|mkv|avi|ts|flv|mov|wmv|rmvb|webm)$', caseSensitive: false), '').trim(),
    ];
    if (normalized.length < 2) return normalized;
    final minMatches = (normalized.length * 0.6).ceil().clamp(2, normalized.length);
    String? sharedPrefix;
    for (final re in [RegExp(r'^([《【\[（(][^》】\]）)]+[》】\]）)]\s*[-:|：_—·]*\s*)'), RegExp(r'^(.{2,}?(?:\s+|[-:|：_—·]\s*))')]) {
      final counts = <String, int>{};
      for (final n in normalized) {
        final m = re.firstMatch(n);
        if (m != null && n.length > m.group(1)!.length) counts[m.group(1)!] = (counts[m.group(1)!] ?? 0) + 1;
      }
      for (final e in counts.entries) {
        if (e.value >= minMatches && (sharedPrefix == null || e.key.length > sharedPrefix.length)) sharedPrefix = e.key;
      }
      if (sharedPrefix != null) break;
    }
    if (sharedPrefix == null) return normalized;
    final digitsOnly = RegExp(r'^\d{1,4}$');
    return [
      for (final n in normalized)
        if (!n.startsWith(sharedPrefix) || n.substring(sharedPrefix.length).trim().isEmpty) n else (digitsOnly.hasMatch(n.substring(sharedPrefix.length).trim()) ? '第${n.substring(sharedPrefix.length).trim()}集' : n.substring(sharedPrefix.length).trim()),
    ];
  }

  static bool isDetailTree(DeepNodeDefinition root) {
    if (root.type == 'DetailHeader' || root.type == 'EpisodeMatrix') return true;
    for (final c in root.children) {
      if (isDetailTree(c)) return true;
    }
    return false;
  }

  static DeepNodeDefinition? findEpisodeMatrixNode(DeepNodeDefinition node) {
    if (node.type == 'EpisodeMatrix') return node;
    for (final c in node.children) {
      final hit = findEpisodeMatrixNode(c);
      if (hit != null) return hit;
    }
    return null;
  }

  static String resolveSeriesTitle({
    required Map<String, dynamic> state,
    required Map<String, dynamic> routeParams,
  }) {
    final detail = state['detail'] is Map ? state['detail'] as Map : const {};
    for (final cand in [
      detail['title'],
      detail['name'],
      state['title'],
      routeParams['seriesTitle'],
      routeParams['title'],
    ]) {
      final s = '${cand ?? ''}'.trim();
      if (s.isNotEmpty) return s;
    }
    return '';
  }

  static String formatQuickPlayLabel({
    String? resumeEpisodeTitle,
    int resumeProgressSeconds = 0,
  }) {
    final ep = (resumeEpisodeTitle ?? '').trim();
    if (ep.isEmpty) return '立即播放正片';
    if (resumeProgressSeconds > 5) {
      final mmSs = HistoryEpisodeMatcher.formatDurationShort(resumeProgressSeconds);
      return '继续播放 $ep · $mmSs';
    }
    return '继续播放 $ep';
  }

  static Future<DslDetailResumeHint?> resolveResumeHint({
    required String appTitle,
    required Map<String, dynamic> state,
    required Map<String, dynamic> routeParams,
    DslDetailHistoryLookup? historyLookupOverride,
  }) async {
    final routeEp = '${routeParams['autoPlayEpisodeTitle'] ?? ''}'.trim();
    final routeProgress = int.tryParse('${routeParams['initialProgress'] ?? 0}') ?? 0;
    if (routeEp.isNotEmpty) {
      return DslDetailResumeHint(
        episodeTitle: routeEp,
        progressSeconds: routeProgress,
        videoUrl: routeParams['videoUrl']?.toString(),
      );
    }

    final series = resolveSeriesTitle(state: state, routeParams: routeParams);
    final detailUrl = '${routeParams['detailUrl'] ?? routeParams['url'] ?? routeParams['id'] ?? ''}'.trim();
    if (series.isEmpty && detailUrl.isEmpty) return null;

    final hist = await (historyLookupOverride != null
        ? historyLookupOverride(appTitle, detailUrl, seriesTitle: series.isNotEmpty ? series : null)
        : AppDatabase.instance.getDetailHistory(
            appTitle,
            detailUrl,
            seriesTitle: series.isNotEmpty ? series : null,
          ));
    if (hist == null) return null;

    final ep = '${hist['episode_title'] ?? hist['subtitle'] ?? ''}'.trim();
    if (ep.isEmpty) return null;
    final progress = (hist['progress'] as int?) ?? int.tryParse('${hist['progress'] ?? 0}') ?? 0;
    return DslDetailResumeHint(
      episodeTitle: ep,
      progressSeconds: progress,
      videoUrl: hist['video_url']?.toString(),
    );
  }

  static List<Map<String, dynamic>> normalizePlaylists(dynamic raw) {
    if (raw is! List) return const [];
    final out = <Map<String, dynamic>>[];
    for (final pl in raw) {
      if (pl is Map) {
        final eps = pl['episodes'];
        if (eps is List && eps.isNotEmpty) {
          out.add(Map<String, dynamic>.from(pl));
        }
      }
    }
    return out;
  }

  static DslEpisodeMatchResult? locateEpisodeInPlaylists({
    required List<Map<String, dynamic>> playlists,
    String? episodeTitle,
    String? videoUrl,
    int pageSize = 30,
  }) {
    final epText = (episodeTitle ?? '').trim();
    final urlText = (videoUrl ?? '').trim();
    if (playlists.isEmpty || (epText.isEmpty && urlText.isEmpty)) return null;

    for (var lIdx = 0; lIdx < playlists.length; lIdx++) {
      final rawEps = playlists[lIdx]['episodes'];
      if (rawEps is! List || rawEps.isEmpty) continue;
      final epMaps = rawEps
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .toList(growable: false);
      final idx = HistoryEpisodeMatcher.findBestEpisodeIndex(
        epMaps,
        episodeTitle: epText,
        sourceUrl: urlText,
      );
      if (idx >= 0 && idx < epMaps.length) {
        return DslEpisodeMatchResult(
          lineIndex: lIdx,
          episodeIndex: idx,
          chunkIndex: pageSize > 0 ? idx ~/ pageSize : 0,
          episode: epMaps[idx],
        );
      }
    }
    return null;
  }

  /// 解析详情页 Hero 快捷播放按钮及自动续播对应的目标节点、分集数据与文案
  static ({
    DeepNodeDefinition epNode,
    Map<String, dynamic> episode,
    int episodeIndex,
    String label,
    int progressSeconds,
  })? findQuickPlayTarget({
    required DeepNodeDefinition root,
    required Map<String, dynamic> state,
    dynamic Function(DeepNodeDefinition node)? resolvePlaylists,
  }) {
    final epNode = findEpisodeMatrixNode(root);
    if (epNode == null || epNode.onClick.isEmpty) return null;

    final rawPls = resolvePlaylists != null
        ? resolvePlaylists(epNode)
        : (state['detail'] is Map ? (state['detail'] as Map)['playlists'] : null) ?? state['playlists'];
    final pls = normalizePlaylists(rawPls);
    if (pls.isEmpty) return null;

    final hint = readHintFromState(state);
    if (hint != null && hint.hasEpisode) {
      final matched = locateEpisodeInPlaylists(
        playlists: pls,
        episodeTitle: hint.episodeTitle,
        videoUrl: hint.videoUrl,
      );
      if (matched != null) {
        final matchedTitle = '${matched.episode['title'] ?? hint.episodeTitle}'.trim();
        return (
          epNode: epNode,
          episode: matched.episode,
          episodeIndex: matched.episodeIndex,
          label: formatQuickPlayLabel(
            resumeEpisodeTitle: matchedTitle.isNotEmpty ? matchedTitle : hint.episodeTitle,
            resumeProgressSeconds: hint.progressSeconds,
          ),
          progressSeconds: hint.progressSeconds,
        );
      }
    }

    final eps = (pls.first['episodes'] as List).whereType<Map>().toList(growable: false);
    if (eps.isEmpty) return null;
    final firstEp = Map<String, dynamic>.from(eps.first);
    return (
      epNode: epNode,
      episode: firstEp,
      episodeIndex: 0,
      label: '立即播放正片',
      progressSeconds: 0,
    );
  }

  static String resolveInlineTitle(InlinePlaybackRequest? activeReq, int epIdx) {
    final epList = activeReq?.episodes;
    if (epList == null || epIdx < 0 || epIdx >= epList.length) return '';
    return HikerRichText.getPlainText(epList[epIdx]['title'] ?? '').trim();
  }

  static Map<String, dynamic> effectiveBuildState(
    Map<String, dynamic> state,
    InlinePlaybackRequest? activeReq,
    int epIdx,
  ) {
    if (activeReq == null) return state;
    final epTitle = resolveInlineTitle(activeReq, epIdx);
    if (epTitle.isEmpty) return state;
    final prev = readHintFromState(state) ?? const DslDetailResumeHint();
    return {
      ...state,
      stateHintKey: prev.copyWith(episodeTitle: epTitle, isPlaying: true),
    };
  }

  /// 详情页加载完成后更新历史提示，并在开启 `autoPlayOnDetailEnter` 时执行单次自动续播
  static Future<void> syncResumeAndMaybeAutoPlay({
    required DeepNodeDefinition root,
    required String appTitle,
    required Map<String, dynamic> state,
    required Map<String, dynamic> routeParams,
    required Set<String> autoPlayedDetailKeys,
    required bool isMounted,
    required void Function(DslDetailResumeHint? hint) applyHint,
    required Future<void> Function(
      List<Map<String, dynamic>> actions, {
      Map<String, dynamic>? item,
      int? index,
      Map<String, dynamic>? event,
    }) triggerActions,
    bool allowAutoPlay = true,
    DslDetailHistoryLookup? historyLookupOverride,
  }) async {
    if (!isDetailTree(root)) return;
    final hint = await resolveResumeHint(
      appTitle: appTitle,
      state: state,
      routeParams: routeParams,
      historyLookupOverride: historyLookupOverride,
    );
    if (!isMounted) return;
    applyHint(hint);

    if (!allowAutoPlay || !AppSettings.instance.autoPlayOnDetailEnter) return;
    final detailMap = state['detail'] is Map ? state['detail'] as Map : const {};
    final mediaKind = '${detailMap['mediaKind'] ?? routeParams['mediaKind'] ?? ''}'.trim().toUpperCase();
    if (const {'COMIC', 'MANGA', 'NOVEL', 'READ', 'AUDIO', 'PIC', 'PICS'}.contains(mediaKind)) {
      return;
    }
    final series = resolveSeriesTitle(state: state, routeParams: routeParams);
    final detailUrl = '${routeParams['detailUrl'] ?? routeParams['url'] ?? routeParams['id'] ?? ''}'.trim();
    final dedupeKey = '$appTitle|$detailUrl|$series';
    if (autoPlayedDetailKeys.contains(dedupeKey)) return;

    final nextState = hint != null ? {...state, stateHintKey: hint} : state;
    final target = findQuickPlayTarget(root: root, state: nextState);
    if (target == null) return;
    final isNonVideoAction = target.epNode.onClick.any((act) {
      final op = '${act['type'] ?? act['op'] ?? ''}'.trim().toLowerCase();
      final url = '${act['url'] ?? act['target'] ?? ''}'.trim().toLowerCase();
      return op == 'opencomic' || op == 'openreader' || url.contains('pics://') || url.contains('read://');
    });
    if (isNonVideoAction) return;
    autoPlayedDetailKeys.add(dedupeKey);
    await triggerActions(
      target.epNode.onClick,
      item: target.episode,
      index: target.episodeIndex,
      event: {
        if (target.progressSeconds > 0) 'initialProgress': target.progressSeconds,
      },
    );
  }
}
