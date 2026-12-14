import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import '../dsl/dsl_history_favorite_bridge.dart';
import '../player/hiker_media_action.dart';
import '../player/models/audio_metadata_cleaner.dart';
import '../player/models/music_track.dart';
import '../router/hiker_action_parser.dart';
import '../router/hiker_media_router.dart';
import 'history_episode_snapshot.dart';

/// 播放足迹媒体分类
enum HistoryMediaKind { video, audio, audiobook, novel, comic }

/// 历史回溯路由策略（防过期直链 + 媒体严格分流）
enum HistoryReplayStrategy {
  openAudioLocal,
  openAudioResolvable,
  openAudioFallback,
  openDetailAutoPlay,
  openVideoLocal,
  openVideoResolvable,
  openVideoFallback,
}

/// 单条历史回溯执行计划
class HistoryReplayPlan {
  final HistoryMediaKind kind;
  final HistoryReplayStrategy strategy;
  final String targetUrl;
  final String displayTitle;
  final String seriesTitle;
  final String episodeTitle;
  final String ruleTitle;
  final String detailUrl;
  final String sourceUrl;
  final String? picUrl;
  final int progressSec;
  final HikerRule? matchedRule;
  final AudioTrack? audioTrack;
  final List<AudioTrack> audioPlaylist;
  final Map<String, dynamic> extra;

  const HistoryReplayPlan({
    required this.kind, required this.strategy, required this.targetUrl,
    required this.displayTitle, required this.seriesTitle, required this.episodeTitle,
    required this.ruleTitle, required this.detailUrl, required this.sourceUrl,
    this.picUrl, this.progressSec = 0, this.matchedRule, this.audioTrack,
    this.audioPlaylist = const [], this.extra = const {},
  });
}

/// 统一播放足迹分流、上下文序列化与防过期重解析调度服务
///
/// 对齐原版海阔视界（优先重进二级详情页定位分集）与 Electron 端（按 mediaType 严格分流 +
/// 保留未求值 source_url 实时重算新鲜直链），彻底解决音乐被视频播放与 CDN 直链过期问题。
class HistoryReplayService {
  HistoryReplayService._();

  static final RegExp _directStreamRegex = RegExp(
    r'\.(m3u8|mp4|mkv|flv|ts|mp3|m4a|aac|flac|ogg|wav|opus)(\?|#|$)',
    caseSensitive: false,
  );

  static final RegExp _audiobookKeywordRegex = RegExp(
    r'audiobook|听书|有声|评书|广播剧|相声|全本',
    caseSensitive: false,
  );

  static final RegExp _audioRuleKeywordRegex = RegExp(
    r'audio|music|radio|fm|audiobook|听书|有声|音乐|电台|播客|广播|歌词|酷炫',
    caseSensitive: false,
  );

  static Map<String, dynamic> parseExtraJson(Object? raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    final str = raw?.toString().trim() ?? '';
    if (str.isEmpty || !str.startsWith('{')) return const {};
    try {
      final decoded = jsonDecode(str);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    return const {};
  }

  /// 构建音频历史落盘元数据（供 AudioService 复用）
  static ({String mediaType, String sourceUrl, String extraJson}) buildAudioHistoryMetadata(
    AudioTrack track, {
    List<AudioTrack> playlist = const [],
    int currentIndex = -1,
  }) {
    final mediaType = track.isAudiobook ? 'audiobook' : 'audio';
    final rawCandidate = (track.sourceUrl ?? '').trim();
    final sourceUrl = rawCandidate.isNotEmpty
        ? rawCandidate
        : (isResolvableMediaAction(track.url) ? track.url.trim() : '');
    final playlistSlice = HistoryEpisodeSnapshot.encodeAudioPlaylistSlice(
      playlist,
      currentIndex: currentIndex >= 0 ? currentIndex : (track.chapterIndex ?? 0),
    );
    final extra = <String, dynamic>{
      'mediaType': mediaType, 'isAudio': true, 'isAudiobook': track.isAudiobook, 'artist': track.artist,
      if (track.bookId != null && track.bookId!.isNotEmpty) 'bookId': track.bookId,
      if (track.chapterIndex != null) 'chapterIndex': track.chapterIndex,
      if (track.coverUrl != null && track.coverUrl!.isNotEmpty) 'coverUrl': track.coverUrl,
      if (track.lyricSource != null && track.lyricSource!.isNotEmpty) 'lyricSource': track.lyricSource,
      if (track.pageParams != null && track.pageParams!.isNotEmpty) 'pageParams': track.pageParams,
      ...playlistSlice,
    };
    return (mediaType: mediaType, sourceUrl: sourceUrl, extraJson: jsonEncode(extra));
  }

  static bool isResolvableMediaAction(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return false;
    if (HikerActionParser.parseScriptAction(trimmed) != null) return true;
    final lower = trimmed.toLowerCase();
    return lower.startsWith('js:') ||
        lower.startsWith('.js:') ||
        lower.startsWith('x5rule://') ||
        lower.startsWith('x5lazy://') ||
        lower.startsWith('webrule://');
  }

  static bool isRealDetailUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty || trimmed == 'hiker://empty') return false;
    final lower = trimmed.toLowerCase();
    if (_directStreamRegex.hasMatch(lower) ||
        lower.startsWith('file://') ||
        lower.startsWith('content://') ||
        lower.startsWith('magnet:')) {
      return false;
    }
    return true;
  }

  static String? extractLocalFilePath(String rawUrl) {
    var path = rawUrl.trim();
    if (path.isEmpty) return null;
    final hashIdx = path.indexOf('#');
    if (hashIdx != -1) path = path.substring(0, hashIdx);
    if (path.startsWith('file://')) {
      try {
        path = Uri.parse(path).toFilePath(windows: Platform.isWindows);
      } catch (_) {
        path = path.replaceFirst(RegExp(r'^file://+'), '');
      }
    }
    if (path.startsWith('/') || RegExp(r'^[a-zA-Z]:[/\\]').hasMatch(path)) {
      return path;
    }
    return null;
  }

  static bool _defaultLocalFileExists(String rawUrl) {
    final path = extractLocalFilePath(rawUrl);
    if (path == null) return false;
    try {
      return File(path).existsSync();
    } catch (_) {
      return false;
    }
  }

  /// 权威媒体类型判定（显式字段优先 + 兼容存量历史记录启发式分流）
  static HistoryMediaKind resolveMediaKind(
    Map<String, dynamic> row, {
    HikerRule? matchedRule,
  }) {
    final extra = parseExtraJson(row['extra_json']);
    final explicit = (row['media_type']?.toString().trim().isNotEmpty == true
            ? row['media_type']?.toString()
            : extra['mediaType']?.toString())
        ?.trim()
        .toLowerCase();

    switch (explicit) {
      case 'audiobook':
        return HistoryMediaKind.audiobook;
      case 'audio':
      case 'music':
        final hint = '${row['rule_title'] ?? ''} ${matchedRule?.group ?? ''} ${matchedRule?.title ?? ''} ${row['series_title'] ?? ''}';
        return (extra['isAudiobook'] == true || _audiobookKeywordRegex.hasMatch(hint))
            ? HistoryMediaKind.audiobook
            : HistoryMediaKind.audio;
      case 'video':
        return HistoryMediaKind.video;
      case 'novel':
        return HistoryMediaKind.novel;
      case 'comic':
        return HistoryMediaKind.comic;
    }

    if (extra['isAudiobook'] == true) return HistoryMediaKind.audiobook;
    if (extra['isAudio'] == true) return HistoryMediaKind.audio;

    final ruleTitle = row['rule_title']?.toString() ?? '';
    final videoUrl = row['video_url']?.toString() ?? '';
    final sourceUrl = row['source_url']?.toString() ?? '';
    final seriesTitle = row['series_title']?.toString() ?? '';
    final combinedRuleMeta = '$ruleTitle ${matchedRule?.type ?? ''} ${matchedRule?.colType ?? ''}';
    final prefersAudio = HikerMediaRouter.prefersAudio(matchedRule) ||
        _audioRuleKeywordRegex.hasMatch(combinedRuleMeta);

    for (final candidate in [videoUrl, sourceUrl]) {
      if (candidate.trim().isEmpty) continue;
      final parsed = HikerActionParser.parseMediaNavigation(candidate, preferAudio: prefersAudio);
      if (parsed?.kind == HikerNavKind.audio) {
        return _audiobookKeywordRegex.hasMatch('$combinedRuleMeta $seriesTitle')
            ? HistoryMediaKind.audiobook
            : HistoryMediaKind.audio;
      }
      if (parsed?.kind == HikerNavKind.novel) return HistoryMediaKind.novel;
      if (parsed?.kind == HikerNavKind.comic) return HistoryMediaKind.comic;
    }

    if (prefersAudio) {
      return _audiobookKeywordRegex.hasMatch('$combinedRuleMeta $seriesTitle')
          ? HistoryMediaKind.audiobook
          : HistoryMediaKind.audio;
    }
    return HistoryMediaKind.video;
  }

  /// 生成确定性回溯计划（纯函数，便于单元测试覆盖）
  static HistoryReplayPlan planReplay(
    Map<String, dynamic> row, {
    HikerRule? matchedRule,
    bool Function(String rawUrl)? localFileExists,
  }) {
    final kind = resolveMediaKind(row, matchedRule: matchedRule);
    final extra = parseExtraJson(row['extra_json']);
    final series = row['series_title']?.toString() ?? '未知影片';
    final episode = row['episode_title']?.toString() ?? '';
    final ruleTitle = row['rule_title']?.toString() ?? '';
    final detailUrl = row['detail_url']?.toString().trim() ?? '';
    final videoUrl = row['video_url']?.toString().trim() ?? '';
    final sourceUrl = row['source_url']?.toString().trim() ?? '';
    final picUrl = row['pic_url']?.toString() ?? extra['coverUrl']?.toString();
    final progressSec = (row['progress'] as num?)?.toInt() ?? 0;
    final cleanSeries = series.contains(' - ') ? series.split(' - ').first : series;
    final displayTitle = episode.isNotEmpty && !cleanSeries.contains(episode)
        ? '$cleanSeries - $episode'
        : cleanSeries;

    final checkLocal = localFileExists ?? _defaultLocalFileExists;
    final isLocalVideoUrl = videoUrl.isNotEmpty && checkLocal(videoUrl);
    final hasRealDetail = isRealDetailUrl(detailUrl);
    final rawPageParams = extra['pageParams'];
    final pageParams = rawPageParams is Map ? Map<String, dynamic>.from(rawPageParams) : null;

    if (kind == HistoryMediaKind.audio || kind == HistoryMediaKind.audiobook) {
      final isAudiobook = kind == HistoryMediaKind.audiobook;
      final trackTitle = AudioMetadataCleaner.cleanTitle(
        episode.isNotEmpty ? episode : series,
        fallbackTitle: ruleTitle.isNotEmpty ? ruleTitle : '音频',
      );
      final trackArtist = AudioMetadataCleaner.cleanArtist(
        extra['artist']?.toString() ?? series,
        fallbackArtist: ruleTitle.isNotEmpty ? ruleTitle : '未知歌手',
      );

      AudioTrack makeTrack(String effectiveUrl) => AudioTrack(
            id: sourceUrl.isNotEmpty ? sourceUrl : effectiveUrl,
            title: trackTitle,
            artist: trackArtist,
            album: isAudiobook ? cleanSeries : null,
            url: effectiveUrl,
            coverUrl: picUrl,
            isAudiobook: isAudiobook,
            bookId: (extra['bookId']?.toString().trim().isNotEmpty == true)
                ? extra['bookId'].toString().trim()
                : (isAudiobook && hasRealDetail ? detailUrl : null),
            chapterIndex: (extra['chapterIndex'] as num?)?.toInt(),
            ruleTitle: ruleTitle.isNotEmpty ? ruleTitle : null,
            detailUrl: detailUrl.isNotEmpty ? detailUrl : null,
            sourceUrl: sourceUrl.isNotEmpty ? sourceUrl : null,
            rule: matchedRule,
            pageParams: pageParams,
          );

      HistoryReplayPlan audioPlan(HistoryReplayStrategy strategy, String url) {
        final restored = HistoryEpisodeSnapshot.restoreAudioPlaylist(
          extra, activeTrack: makeTrack(url), matchedRule: matchedRule, ruleTitle: ruleTitle,
          detailUrl: detailUrl, cleanSeries: cleanSeries, picUrl: picUrl, isAudiobook: isAudiobook,
        );
        return HistoryReplayPlan(
          kind: kind, strategy: strategy, targetUrl: url, displayTitle: displayTitle,
          seriesTitle: cleanSeries, episodeTitle: episode, ruleTitle: ruleTitle, detailUrl: detailUrl,
          sourceUrl: sourceUrl, picUrl: picUrl, progressSec: progressSec, matchedRule: matchedRule,
          audioTrack: restored.activeTrack, audioPlaylist: restored.playlist, extra: extra,
        );
      }

      if (isLocalVideoUrl) {
        return audioPlan(HistoryReplayStrategy.openAudioLocal, videoUrl);
      }
      if (isAudiobook && hasRealDetail && matchedRule != null) {
        return HistoryReplayPlan(
          kind: kind,
          strategy: HistoryReplayStrategy.openDetailAutoPlay,
          targetUrl: detailUrl,
          displayTitle: displayTitle,
          seriesTitle: cleanSeries,
          episodeTitle: episode,
          ruleTitle: ruleTitle,
          detailUrl: detailUrl,
          sourceUrl: sourceUrl,
          picUrl: picUrl,
          progressSec: progressSec,
          matchedRule: matchedRule,
          extra: extra,
        );
      }
      if (isResolvableMediaAction(sourceUrl)) {
        return audioPlan(HistoryReplayStrategy.openAudioResolvable, sourceUrl);
      }
      final fallbackUrl = videoUrl.isNotEmpty ? videoUrl : sourceUrl;
      if (fallbackUrl.isEmpty && hasRealDetail && matchedRule != null) {
        return HistoryReplayPlan(
          kind: kind,
          strategy: HistoryReplayStrategy.openDetailAutoPlay,
          targetUrl: detailUrl,
          displayTitle: displayTitle,
          seriesTitle: cleanSeries,
          episodeTitle: episode,
          ruleTitle: ruleTitle,
          detailUrl: detailUrl,
          sourceUrl: sourceUrl,
          picUrl: picUrl,
          progressSec: progressSec,
          matchedRule: matchedRule,
          extra: extra,
        );
      }
      return audioPlan(HistoryReplayStrategy.openAudioFallback, fallbackUrl);
    }

    // 视频分支：本地文件直播 > 原版海阔二级详情页刷新续播 > 原始动作重解析 > 退化直链
    if (isLocalVideoUrl) {
      return HistoryReplayPlan(
        kind: kind,
        strategy: HistoryReplayStrategy.openVideoLocal,
        targetUrl: videoUrl,
        displayTitle: displayTitle,
        seriesTitle: cleanSeries,
        episodeTitle: episode,
        ruleTitle: ruleTitle,
        detailUrl: detailUrl,
        sourceUrl: sourceUrl,
        picUrl: picUrl,
        progressSec: progressSec,
        matchedRule: matchedRule,
        extra: extra,
      );
    }
    final hasSnapshotDetail = HistoryEpisodeSnapshot.extractInlineRule(extra) != null ||
        HistoryEpisodeSnapshot.extractEpisodes(extra).isNotEmpty;
    if ((hasRealDetail || hasSnapshotDetail) && matchedRule != null) {
      final effectiveDetailUrl = detailUrl.isNotEmpty ? detailUrl : 'hiker://empty';
      return HistoryReplayPlan(
        kind: kind,
        strategy: HistoryReplayStrategy.openDetailAutoPlay,
        targetUrl: effectiveDetailUrl,
        displayTitle: displayTitle,
        seriesTitle: cleanSeries,
        episodeTitle: episode,
        ruleTitle: ruleTitle,
        detailUrl: effectiveDetailUrl,
        sourceUrl: sourceUrl,
        picUrl: HistoryEpisodeSnapshot.extractPersistedCoverUrl(extra, rowPicUrl: picUrl),
        progressSec: progressSec,
        matchedRule: matchedRule,
        extra: extra,
      );
    }
    if (sourceUrl.isNotEmpty && needsHikerVideoResolution(sourceUrl)) {
      return HistoryReplayPlan(
        kind: kind,
        strategy: HistoryReplayStrategy.openVideoResolvable,
        targetUrl: sourceUrl,
        displayTitle: displayTitle,
        seriesTitle: cleanSeries,
        episodeTitle: episode,
        ruleTitle: ruleTitle,
        detailUrl: detailUrl,
        sourceUrl: sourceUrl,
        picUrl: picUrl,
        progressSec: progressSec,
        matchedRule: matchedRule,
        extra: extra,
      );
    }
    if (videoUrl.isNotEmpty) {
      return HistoryReplayPlan(
        kind: kind,
        strategy: HistoryReplayStrategy.openVideoFallback,
        targetUrl: videoUrl,
        displayTitle: displayTitle,
        seriesTitle: cleanSeries,
        episodeTitle: episode,
        ruleTitle: ruleTitle,
        detailUrl: detailUrl,
        sourceUrl: sourceUrl,
        picUrl: picUrl,
        progressSec: progressSec,
        matchedRule: matchedRule,
        extra: extra,
      );
    }
    return HistoryReplayPlan(
      kind: kind,
      strategy: HistoryReplayStrategy.openDetailAutoPlay,
      targetUrl: detailUrl,
      displayTitle: displayTitle,
      seriesTitle: cleanSeries,
      episodeTitle: episode,
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      sourceUrl: sourceUrl,
      picUrl: picUrl,
      progressSec: progressSec,
      matchedRule: matchedRule,
      extra: extra,
    );
  }

  static Future<bool> replayWithContext(
    BuildContext context,
    Map<String, dynamic> row, {
    HikerRule? matchedRule,
  }) {
    return replayWithNavigator(Navigator.of(context), row, matchedRule: matchedRule);
  }

  static Future<bool> replayWithNavigator(
    NavigatorState navigator,
    Map<String, dynamic> row, {
    HikerRule? matchedRule,
  }) async {
    final plan = planReplay(row, matchedRule: matchedRule);
    final initPos = plan.progressSec > 3 ? Duration(seconds: plan.progressSec) : null;

    if (plan.strategy != HistoryReplayStrategy.openVideoLocal &&
        plan.strategy != HistoryReplayStrategy.openAudioLocal) {
      final openedDsl = await DslHistoryFavoriteBridge.tryOpenDslDetail(
        navigator,
        detailUrl: plan.detailUrl,
        sourceUrl: plan.sourceUrl,
        extra: plan.extra,
        matchedRule: plan.matchedRule,
        title: plan.seriesTitle,
        cover: plan.picUrl,
        autoPlayEpisodeTitle: plan.episodeTitle,
        progressSec: plan.progressSec,
      );
      if (openedDsl) return true;
    }

    switch (plan.strategy) {
      case HistoryReplayStrategy.openAudioLocal:
      case HistoryReplayStrategy.openAudioResolvable:
      case HistoryReplayStrategy.openAudioFallback:
        final track = plan.audioTrack;
        if (track == null || track.url.trim().isEmpty) return false;
        await HikerMediaRouter.openAudioWithNavigator(
          navigator, track,
          playlist: plan.audioPlaylist.isNotEmpty ? plan.audioPlaylist : null,
          initialPosition: initPos,
        );
        return true;

      case HistoryReplayStrategy.openDetailAutoPlay:
        if (plan.detailUrl.isEmpty) return false;
        await navigator.pushNamed('/detail', arguments: HistoryEpisodeSnapshot.buildDetailRouteArgs(
          matchedRule: plan.matchedRule, ruleTitle: plan.ruleTitle, seriesTitle: plan.seriesTitle,
          detailUrl: plan.detailUrl, episodeTitle: plan.episodeTitle, progressSec: plan.progressSec,
          sourceUrl: plan.sourceUrl, picUrl: plan.picUrl, videoUrl: row['video_url']?.toString(), extra: plan.extra,
        ));
        return true;

      case HistoryReplayStrategy.openVideoLocal:
      case HistoryReplayStrategy.openVideoResolvable:
      case HistoryReplayStrategy.openVideoFallback:
        if (plan.targetUrl.trim().isEmpty) return false;
        await navigator.pushNamed('/player', arguments: HistoryEpisodeSnapshot.buildPlayerRouteArgs(
          targetUrl: plan.targetUrl, displayTitle: plan.displayTitle, seriesTitle: plan.seriesTitle,
          ruleTitle: plan.ruleTitle, detailUrl: plan.detailUrl, episodeTitle: plan.episodeTitle,
          sourceUrl: plan.sourceUrl, initialPosition: initPos, extra: plan.extra,
        ));
        return true;
    }
  }
}
