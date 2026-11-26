import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/database/app_database.dart';
import '../../../core/network/http_client.dart';
import '../../../core/player/m3u8_quality_service.dart';
import '../../../core/player/hiker_media_action.dart';
import '../../../core/player/multi_line_racing_engine.dart';
import '../../../core/player/video_fast_loader_service.dart';
import '../../../core/router/hiker_action_parser.dart';

/// 播放器多轨道切换与异常自愈中枢
///
/// 专职负责 M3U8 清晰度切轨、主备线路平滑故障切换 (Failover) 与短效凭据自动重新求值自愈。
class PlayerTrackController {
  PlayerTrackController._();

  /// 格式化原生底层播放报错为简洁提示语（统一输出「播放失败」，屏蔽底层冗杂堆栈）
  static String formatPlaybackError(String rawErr, String? playUrl) => '播放失败';

  /// 遭遇播放流受阻时自动重新求值 lazyRule 刷新凭据
  static Future<bool> trySelfHealWithFreshLazyUrl({
    required bool hasRetriedLazyResolve,
    required String? ruleTitle,
    required String? detailUrl,
    required List<dynamic>? episodes,
    required int currentEpIndex,
    required String defaultVideoUrl,
    required M3u8Track? currentTrack,
    required List<M3u8Track> m3u8Tracks,
    required Completer<void>? episodeRequest,
    required Duration position,
    required Duration? pendingResumePosition,
    required bool isMounted,
    required Future<void> Function(String url, {Duration? inheritPosition}) initPlayer,
    required void Function(String text, IconData? icon) showOsd,
    required bool Function(Completer<void> req) isCurrentEpisode,
  }) async {
    if (hasRetriedLazyResolve || ruleTitle == null) return false;

    String? originalTarget;
    if (episodes != null && currentEpIndex >= 0 && currentEpIndex < episodes.length) {
      originalTarget = episodes[currentEpIndex]['url'];
    } else {
      originalTarget = defaultVideoUrl;
    }

    if (originalTarget == null || originalTarget.isEmpty) return false;

    String evalTarget = originalTarget;
    final entries = HikerActionParser.parsePlaybackPayload(originalTarget);
    if (entries.isNotEmpty) {
      HikerPlaybackEntry? matched;
      if (currentTrack != null) {
        final curUrl = HikerActionParser.extractUrlAndHeaders(currentTrack.url).url;
        for (final e in entries) {
          final eu = HikerActionParser.extractUrlAndHeaders(e.rawUrl ?? e.url).url;
          if (eu == curUrl || M3u8QualityService.sanitizeRouteLabel(e.label) == M3u8QualityService.sanitizeRouteLabel(currentTrack.label)) {
            matched = e;
            break;
          }
        }
      }
      evalTarget = (matched ?? entries.first).rawUrl ?? (matched ?? entries.first).url;
    }

    final scriptAction = HikerActionParser.parseScriptAction(evalTarget);
    if (scriptAction == null) return false;

    debugPrint('[PlayerTrackController] 触发短效凭据自动自愈刷新: $ruleTitle');

    try {
      final request = episodeRequest;
      if (request == null) return false;
      await AppDatabase.instance.clearVarsByPrefix('$ruleTitle@bdjm_play_');
      final resolved = await resolveHikerMediaAction(
        evalTarget,
        ruleTitle: ruleTitle,
        detailUrl: detailUrl,
        position: currentEpIndex,
        cancelled: request.future,
        bypassCache: true,
      );
      if (resolved != null && isCurrentEpisode(request)) {
        final currentPos = position > Duration.zero ? position : pendingResumePosition;
        await initPlayer(resolved, inheritPosition: currentPos);
        return true;
      }
    } catch (e) {
      debugPrint('[PlayerTrackController] 凭据自动自愈异常: $e');
    }
    return false;
  }

  /// 尝试故障平滑切轨或切换至备用数据源
  static Future<bool> tryFailoverToBackup({
    required Completer<void>? episodeRequest,
    required M3u8Track? currentTrack,
    required List<M3u8Track> m3u8Tracks,
    required Set<String> failedTrackUrls,
    required List<dynamic>? episodes,
    required int currentEpIndex,
    required int currentBackupIndex,
    required String? resolvedPlayUrl,
    required Duration position,
    required Duration? pendingResumePosition,
    required bool Function(Completer<void> req) isCurrentEpisode,
    required Future<bool> Function(M3u8Track track, Completer<void> request) openAlternateTrack,
    required Future<void> Function(String url, {Duration? inheritPosition}) initPlayer,
    required void Function(int newBackupIndex) onBackupIndexChanged,
    required void Function(String text, IconData? icon) showOsd,
  }) async {
    final request = episodeRequest;
    if (request == null || !isCurrentEpisode(request)) return false;
    if (currentTrack != null) failedTrackUrls.add(currentTrack.url);

    for (final track in List<M3u8Track>.of(m3u8Tracks)) {
      if (!failedTrackUrls.add(track.url)) continue;
      if (await openAlternateTrack(track, request)) return true;
      if (!isCurrentEpisode(request)) return false;
    }

    if (episodes == null || currentEpIndex < 0 || currentEpIndex >= episodes.length) {
      return false;
    }

    final ep = episodes[currentEpIndex];
    if (ep['backupSources'] != null) {
      try {
        final rawBackups = jsonDecode(ep['backupSources']!) as List;
        final backups = rawBackups.where((b) {
          final u = b['url']?.toString().trim() ?? '';
          return u.isNotEmpty && !failedTrackUrls.contains(u) && u != resolvedPlayUrl;
        }).toList();

        if (currentBackupIndex < backups.length) {
          final nextSource = backups[currentBackupIndex];
          final nextUrl = nextSource['url']?.toString() ?? '';
          if (nextUrl.isNotEmpty) {
            onBackupIndexChanged(currentBackupIndex + 1);
            await Future.delayed(const Duration(milliseconds: 350));
            if (!isCurrentEpisode(request)) return false;
            final currentPos = position > Duration.zero ? position : pendingResumePosition;
            initPlayer(nextUrl, inheritPosition: currentPos);
            return true;
          }
        }
      } catch (_) {}
    }
    return false;
  }

  /// 多线并发兜底解析：全部线路同时发起解析，首条有效直链就绪即起播，避免被最慢线路拖死
  static Future<({M3u8Track chosen, List<M3u8Track> tracks})?> resolveFallbackTracksFastFirst({
    required List<M3u8Track> initialTracks,
    required Completer<void> request,
    required bool Function(Completer<void> req) isCurrentEpisode,
    required Future<List<M3u8Track>> Function(M3u8Track track, Completer<void> request) resolveTrack,
    required Set<String> failedTrackUrls,
  }) async {
    if (initialTracks.isEmpty) return null;
    if (initialTracks.length > 1 && initialTracks.every((t) => !needsHikerVideoResolution(t.url))) {
      final first = await VideoFastLoaderService.instance.raceFastestTrack(initialTracks);
      if (!isCurrentEpisode(request)) return null;
      final ordered = [first, ...initialTracks.where((t) => !identical(t, first))];
      return (chosen: ordered.first, tracks: ordered);
    }

    final updated = List<M3u8Track>.of(initialTracks);
    final winnerCompleter = Completer<({M3u8Track chosen, List<M3u8Track> tracks})?>();
    var remaining = updated.length;

    for (final rawTrack in initialTracks) {
      unawaited(() async {
        final resolved = await resolveTrack(rawTrack, request);
        if (!isCurrentEpisode(request)) {
          if (!winnerCompleter.isCompleted) winnerCompleter.complete(null);
          return;
        }
        if (resolved.isNotEmpty) {
          if (!winnerCompleter.isCompleted) {
            final idx = updated.indexOf(rawTrack);
            if (idx >= 0) updated.replaceRange(idx, idx + 1, resolved);
            winnerCompleter.complete((chosen: resolved.first, tracks: updated));
          }
        } else {
          failedTrackUrls.add(rawTrack.url);
        }
        remaining--;
        if (remaining == 0 && !winnerCompleter.isCompleted) {
          winnerCompleter.complete(null);
        }
      }());
    }
    return winnerCompleter.future;
  }

  /// 解析单条轨道流媒体地址并提取挂载外挂字幕
  static Future<List<M3u8Track>> resolveSingleTrack({
    required M3u8Track track,
    required Completer<void> request,
    required String? ruleTitle,
    required String? detailUrl,
    required int currentEpIndex,
    required bool Function(Completer<void> req) isCurrentEpisode,
    required void Function(List<HikerSubtitleItem> subs) onSubtitlesFound,
  }) async {
    try {
      final choices = await resolveHikerVideoSource(
        HikerPlaybackEntry(label: track.label, url: track.url, headers: track.headers),
        ruleTitle: ruleTitle, detailUrl: detailUrl,
        position: currentEpIndex, cancelled: request.future,
      );
      if (!isCurrentEpisode(request)) return const [];
      final subs = [for (final s in choices) ...s.subtitles];
      if (subs.isNotEmpty) onSubtitlesFound(subs);
      return choices.map((source) {
        final headers = {...source.headers};
        if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
          headers['User-Agent'] = AppHttpClient.platformDefaultUa;
        }
        return M3u8Track(
          label: source.label, url: source.url, bandwidth: track.bandwidth,
          resolution: track.resolution, isDefault: track.isDefault, headers: headers,
        );
      }).toList();
    } catch (error) {
      if (isCurrentEpisode(request)) debugPrint('[PlayerTrackController] 线路解析异常: ${error.runtimeType}');
      return const [];
    }
  }

  /// 探测其余线路画质并返回合并后的列表与可选高画质自动升级目标
  static Future<({List<M3u8Track> tracks, M3u8Track? upgradeTarget})?> discoverAndPickUpgrade({
    required List<M3u8Track> currentTracks,
    required M3u8Track? activeTrack,
    required Set<String> failedTrackUrls,
    required String? preferredQuality,
    required bool manualQualityLocked,
    required Future<List<M3u8Track>> Function(M3u8Track track) resolveTrack,
    required bool Function() isCancelled,
  }) async {
    final discovery = await PlayerTrackQualityEnricher.discoverRemainingTracks(
      candidateTracks: List<M3u8Track>.of(currentTracks),
      activeTrack: activeTrack,
      resolveTrack: resolveTrack,
      analyzeM3u8: (url, headers) => M3u8QualityService.instance.fetchAndAnalyze(url, headers: headers),
      probePlayableStream: MultiLineRacingEngine.instance.probePlayableStream,
      isSensitiveAuthUrl: VideoFastLoaderService.hasSensitiveAuthToken,
      isCancelled: isCancelled,
    );
    if ((discovery.replacements.isEmpty && discovery.failedUrls.isEmpty) || isCancelled()) return null;
    final merged = PlayerTrackQualityEnricher.mergeDiscoveredTracks(
      currentTracks: currentTracks, activeTrack: activeTrack,
      replacementsByRawUrl: discovery.replacements, failedRawUrls: discovery.failedUrls,
    );
    final best = PlayerQualityMemory.pickBestOrPreferredTrack(
      merged, preferredQuality: preferredQuality, failedUrls: failedTrackUrls,
    );
    final shouldUpgrade = !PlayerTrackQualityEnricher.isSameTrackUrl(best, activeTrack) &&
        PlayerQualityMemory.shouldAutoUpgrade(
          current: activeTrack, candidate: best, preferredQuality: preferredQuality, manualLocked: manualQualityLocked,
        );
    return (tracks: merged, upgradeTarget: shouldUpgrade ? best : null);
  }
}
