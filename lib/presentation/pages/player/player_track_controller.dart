import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import '../../../core/browser/hiker_browser_service.dart';
import '../../../core/database/app_database.dart';
import '../../../core/dsl/dsl_episode_play_resolver.dart';
import '../../../core/engine/isolate/isolate_assets_and_storage.dart';
import '../../../core/engine/isolate/isolate_warm_pool.dart';
import '../../../core/network/http_client.dart';
import '../../../core/player/external_playback_fallback.dart';
import '../../../core/player/m3u8_quality_service.dart';
import '../../../core/player/hiker_media_action.dart';
import '../../../core/player/multi_line_racing_engine.dart';
import '../../../core/player/player_recovery_coordinator.dart';
import '../../../core/player/player_stall_watchdog.dart';
import '../../../core/player/video_fast_loader_service.dart';
import '../../../core/router/hiker_action_parser.dart';
import 'player_stall_recovery_helper.dart';
export '../../../core/player/player_stall_watchdog.dart' show PlayerStallWatchdog, StallRecoveryAction;

/// 播放器多轨道切换与异常自愈中枢
///
/// 专职负责 M3U8 清晰度切轨、主备线路平滑故障切换 (Failover) 与短效凭据自动重新求值自愈。
class PlayerTrackController {
  PlayerTrackController._();
  static final Expando<bool> _errorRecoveryInFlight = Expando<bool>('dc_error_recovery_inflight');

  /// 格式化原生底层播放报错为简洁提示语（统一输出「播放失败」，屏蔽底层冗杂堆栈）
  static String formatPlaybackError(String rawErr, String? playUrl) => '播放失败';

  /// 遭遇播放流受阻时自动重新求值 lazyRule 刷新凭据
  static Future<bool> trySelfHealWithFreshLazyUrl({
    required bool hasRetriedLazyResolve,
    required String? ruleTitle,
    required String? detailUrl,
    Map<String, dynamic>? pageParams,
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
    String? failedPlayUrl,
  }) async {
    if (hasRetriedLazyResolve || ruleTitle == null) return false;

    final originalTarget = (episodes != null && currentEpIndex >= 0 && currentEpIndex < episodes.length) ? episodes[currentEpIndex]['url'] : defaultVideoUrl;
    final evalTarget = resolveEpisodeRawActionTarget(
      episodes: episodes, currentEpIndex: currentEpIndex, defaultVideoUrl: originalTarget ?? defaultVideoUrl, currentTrack: currentTrack,
    );
    if (evalTarget == null) return false;
    final effParams = DslEpisodePlayResolver.withEpisodeParams(pageParams, episodes, currentEpIndex);
    final isDsl = HikerActionParser.parseScriptAction(evalTarget) == null && DslEpisodePlayResolver.needsDslResolution(evalTarget, pageParams: effParams);
    if (HikerActionParser.parseScriptAction(evalTarget) == null && !isDsl) return false;
    debugPrint('[PlayerTrackController] 触发短效凭据自动自愈刷新: $ruleTitle');
    try {
      final request = episodeRequest;
      if (request == null) return false;
      clearHikerMediaActionCache();
      await IsolateAssetsAndStorage.waitForPendingWrites(timeout: const Duration(milliseconds: 400));
      await AppDatabase.instance.clearRulePlayCachesForUrl(ruleTitle, [if (failedPlayUrl != null) failedPlayUrl, if (currentTrack != null) currentTrack.url]);
      HikerIsolateWarmPool.instance.invalidateRule(ruleTitle);
      final resolved = isDsl
          ? (await DslEpisodePlayResolver.resolveSingleUrl(evalTarget, pageParams: effParams, cancelled: request.future, bypassCache: true))?.url
          : await resolveHikerMediaAction(evalTarget, ruleTitle: ruleTitle, detailUrl: detailUrl, position: currentEpIndex, pageParams: effParams, cancelled: request.future, bypassCache: true);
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
    required Future<bool> Function(String url, {Duration? inheritPosition}) initPlayer,
    required void Function(int newBackupIndex) onBackupIndexChanged,
    required void Function(String text, IconData? icon) showOsd,
    String? ruleTitle,
    BackupLineProbeFn? probeBackup,
  }) =>
      PlayerStallRecoveryHelper.tryFailoverToBackup(
        episodeRequest: episodeRequest,
        currentTrack: currentTrack,
        m3u8Tracks: m3u8Tracks,
        failedTrackUrls: failedTrackUrls,
        episodes: episodes,
        currentEpIndex: currentEpIndex,
        currentBackupIndex: currentBackupIndex,
        resolvedPlayUrl: resolvedPlayUrl,
        position: position,
        pendingResumePosition: pendingResumePosition,
        isCurrentEpisode: isCurrentEpisode,
        openAlternateTrack: openAlternateTrack,
        initPlayer: initPlayer,
        onBackupIndexChanged: onBackupIndexChanged,
        showOsd: showOsd,
        ruleTitle: ruleTitle,
        probeBackup: probeBackup,
      );

  /// 多线并发兜底解析：全部线路同时发起解析，首条有效直链就绪即起播，超时与外部切集均立即取消在途分支
  static Future<({M3u8Track chosen, List<M3u8Track> tracks})?> resolveFallbackTracksFastFirst({
    required List<M3u8Track> initialTracks,
    required Completer<void> request,
    required bool Function(Completer<void> req) isCurrentEpisode,
    required Future<List<M3u8Track>> Function(M3u8Track track, Completer<void> request) resolveTrack,
    required Set<String> failedTrackUrls,
    Duration overallTimeout = const Duration(seconds: 12),
    Future<List<M3u8Track>> Function(M3u8Track track, Completer<void> request, Future<void> cancelled)? resolveTrackWithCancel,
    Map<String, dynamic>? pageParams,
  }) async {
    if (initialTracks.isEmpty || request.isCompleted) return null;
    if (initialTracks.length > 1 && initialTracks.every((t) => !needsHikerVideoResolution(t.url, pageParams: pageParams))) {
      final first = await VideoFastLoaderService.instance.raceFastestTrack(initialTracks);
      if (!isCurrentEpisode(request)) return null;
      final ordered = [first, ...initialTracks.where((t) => !identical(t, first))];
      return (chosen: ordered.first, tracks: ordered);
    }

    final candidates = initialTracks.where((t) => !failedTrackUrls.contains(t.url)).toList();
    if (candidates.isEmpty) return null;

    final updated = List<M3u8Track>.of(initialTracks);
    final winnerCompleter = Completer<({M3u8Track chosen, List<M3u8Track> tracks})?>();
    final workersCancelled = Completer<void>();
    Timer? overallTimer;
    var remaining = candidates.length;
    var nextIndex = 0;

    void settle(({M3u8Track chosen, List<M3u8Track> tracks})? res) {
      overallTimer?.cancel();
      if (!workersCancelled.isCompleted) workersCancelled.complete();
      if (!winnerCompleter.isCompleted) winnerCompleter.complete(res);
    }

    unawaited(request.future.whenComplete(() => settle(null)).catchError((_) {}));
    if (overallTimeout > Duration.zero) overallTimer = Timer(overallTimeout, () => settle(null));

    Future<void> runWorker() async {
      while (!workersCancelled.isCompleted && nextIndex < candidates.length) {
        final rawTrack = candidates[nextIndex++];
        try {
          final resolved = resolveTrackWithCancel != null
              ? await resolveTrackWithCancel(rawTrack, request, workersCancelled.future)
              : await resolveTrack(rawTrack, request);
          if (!isCurrentEpisode(request) || workersCancelled.isCompleted) {
            if (!isCurrentEpisode(request)) settle(null);
            return;
          }
          if (resolved.isNotEmpty) {
            final idx = updated.indexOf(rawTrack);
            if (idx >= 0) updated.replaceRange(idx, idx + 1, resolved);
            return settle((chosen: resolved.first, tracks: updated));
          }
        } catch (_) {}
        failedTrackUrls.add(rawTrack.url);
        if (--remaining == 0) return settle(null);
      }
    }

    for (var w = 0; w < (candidates.length < 4 ? candidates.length : 4); w++) {
      unawaited(runWorker());
    }
    return winnerCompleter.future;
  }

  /// 解析单条轨道流媒体地址并提取挂载外挂字幕
  static Future<List<M3u8Track>> resolveSingleTrack({
    required M3u8Track track,
    required Completer<void> request,
    required String? ruleTitle,
    required String? detailUrl,
    Map<String, dynamic>? pageParams,
    required int currentEpIndex,
    required bool Function(Completer<void> req) isCurrentEpisode,
    required void Function(List<HikerSubtitleItem> subs) onSubtitlesFound,
    Future<void>? cancelled,
  }) async {
    try {
      final choices = await resolveHikerVideoSource(
        HikerPlaybackEntry(label: track.label, url: track.url, headers: track.headers, audioUrl: track.audioUrl),
        ruleTitle: ruleTitle, detailUrl: detailUrl, pageParams: pageParams,
        position: currentEpIndex, cancelled: cancelled ?? request.future,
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
          resolution: track.resolution, isDefault: track.isDefault,
          headers: headers, audioUrl: source.audioUrl ?? track.audioUrl,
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

  /// 清理当前集所有缓存以便重连（剧集预热 + 短效 lazy 缓存 + 轨道记忆）
  static void clearAllEpisodeCaches({
    required String? ruleTitle,
    required String? detailUrl,
    required int episodeIndex,
    required String rawUrl,
    required void Function() clearActionCache,
    required void Function() invalidatePreload,
    required void Function() invalidateTracks,
  }) {
    clearActionCache();
    invalidatePreload();
    invalidateTracks();
  }

  /// 规范化 file:// 本地文件路径（兼容 Windows 盘符路径）
  static String normalizeFileTarget(String cleanUrl) {
    final openTarget = cleanUrl.trim();
    if (!openTarget.startsWith('file://')) return openTarget;
    try {
      final uri = Uri.parse(openTarget);
      if (uri.scheme == 'file' && uri.authority.isEmpty) return uri.toFilePath(windows: Platform.isWindows);
    } catch (_) {}
    return openTarget.replaceFirst(RegExp(r'^file://+'), '');
  }

  /// 卡顿看门狗自愈裁决：优先尝试软解（Android 重复抖动）、同源降码率与备用源，保留播放断点
  static Future<bool> tryStallRecovery({
    required PlayerStallWatchdog watchdog,
    required StallRecoveryAction action,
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
    required Future<bool> Function(String url, {Duration? inheritPosition}) initPlayer,
    required void Function(int newBackupIndex) onBackupIndexChanged,
    required void Function(String text, IconData? icon) showOsd,
    Map<String, String>? headers,
    String? title,
    bool hasRenderedFirstFrame = false,
    EpisodeRecoveryTracker? recoveryTracker,
    Future<bool> Function()? trySoftwareDecodeReopen,
    /// 外部播放器兜底开关：内置内核彻底自愈失败后，把直链交给系统播放器
    bool allowExternalPlayerFallback = true,
    bool? isAndroidOverride,
  }) =>
      PlayerStallRecoveryHelper.tryStallRecovery(
        watchdog: watchdog,
        action: action,
        episodeRequest: episodeRequest,
        currentTrack: currentTrack,
        m3u8Tracks: m3u8Tracks,
        failedTrackUrls: failedTrackUrls,
        episodes: episodes,
        currentEpIndex: currentEpIndex,
        currentBackupIndex: currentBackupIndex,
        resolvedPlayUrl: resolvedPlayUrl,
        position: position,
        pendingResumePosition: pendingResumePosition,
        isCurrentEpisode: isCurrentEpisode,
        openAlternateTrack: openAlternateTrack,
        initPlayer: initPlayer,
        onBackupIndexChanged: onBackupIndexChanged,
        showOsd: showOsd,
        hasRenderedFirstFrame: hasRenderedFirstFrame,
        recoveryTracker: recoveryTracker,
        trySoftwareDecodeReopen: trySoftwareDecodeReopen,
        fallbackToExternalPlayer: allowExternalPlayerFallback
            ? () => ExternalPlaybackFallback.handOffOnExhausted(
                  url: currentTrack?.url ?? resolvedPlayUrl,
                  headers: headers,
                  title: title,
                )
            : null,
        isAndroidOverride: isAndroidOverride,
      );

  static Future<bool> reopenWithSoftwareDecode({
    required Player player,
    required Completer<void> request,
    required String? targetUrl,
    required Map<String, String> headers,
    required Duration? resumePosition,
    required bool isLivePlayback,
    required bool Function(Completer<void> req) isCurrentEpisode,
    required void Function() resetLoadState,
    required Future<bool> Function(String url, Map<String, String> headers, Duration? startOffset, Completer<void> req, {String? audioUrl}) openMedia,
    String? audioUrl,
  }) =>
      PlayerStallRecoveryHelper.reopenWithSoftwareDecode(
        player: player, request: request, targetUrl: targetUrl, headers: headers,
        resumePosition: resumePosition, isLivePlayback: isLivePlayback,
        isCurrentEpisode: isCurrentEpisode, resetLoadState: resetLoadState,
        openMedia: openMedia, audioUrl: audioUrl,
      );

  /// 提取当前分集或匹配轨道对应的原始规则动作目标（用于 lazyRule 识别与重求值）
  static String? resolveEpisodeRawActionTarget({
    required List<dynamic>? episodes,
    required int currentEpIndex,
    required String defaultVideoUrl,
    required M3u8Track? currentTrack,
  }) {
    final originalTarget = (episodes != null && currentEpIndex >= 0 && currentEpIndex < episodes.length)
        ? (episodes[currentEpIndex]['url']?.toString() ?? defaultVideoUrl)
        : defaultVideoUrl;
    if (originalTarget.isEmpty) return null;
    final entries = HikerActionParser.parsePlaybackPayload(originalTarget);
    if (entries.isEmpty) return originalTarget;
    HikerPlaybackEntry? matched;
    if (currentTrack != null) {
      final curUrl = HikerActionParser.extractUrlAndHeaders(currentTrack.url).url;
      final curLabel = M3u8QualityService.sanitizeRouteLabel(currentTrack.label);
      for (final e in entries) {
        final eu = HikerActionParser.extractUrlAndHeaders(e.rawUrl ?? e.url).url;
        if (eu == curUrl || M3u8QualityService.sanitizeRouteLabel(e.label) == curLabel) {
          matched = e;
          break;
        }
      }
    }
    return (matched ?? entries.first).rawUrl ?? (matched ?? entries.first).url;
  }

  /// 判断当前是否仍有未尝试的清晰度轨道或备用数据源
  static bool hasRemainingBackupOptions({
    required M3u8Track? currentTrack,
    required List<M3u8Track> m3u8Tracks,
    required Set<String> failedTrackUrls,
    required List<dynamic>? episodes,
    required int currentEpIndex,
    required int currentBackupIndex,
    required String? resolvedPlayUrl,
  }) {
    final curUrl = currentTrack?.url;
    if (m3u8Tracks.any((t) => t.url != curUrl && !failedTrackUrls.contains(t.url))) {
      return true;
    }
    if (episodes != null && currentEpIndex >= 0 && currentEpIndex < episodes.length) {
      final raw = episodes[currentEpIndex]['backupSources'];
      if (raw is String && raw.isNotEmpty) {
        try {
          final list = jsonDecode(raw) as List;
          final valid = list.where((b) {
            final u = b['url']?.toString().trim() ?? '';
            return u.isNotEmpty && !failedTrackUrls.contains(u) && u != resolvedPlayUrl;
          }).length;
          return valid > 0;
        } catch (_) {}
      }
    }
    return false;
  }

  /// 分级播放异常自愈调度：软解兜底 -> 本地代理兜底 -> 备用轨道/数据源 -> 短效 lazyRule 重求值
  static Future<bool> handlePlaybackError({
    required String errorText, required Completer<void> request, required EpisodeRecoveryTracker tracker,
    required String? resolvedPlayUrl, required M3u8Track? currentTrack, required List<M3u8Track> m3u8Tracks,
    required Set<String> failedTrackUrls, required List<dynamic>? episodes, required int currentEpIndex,
    required int currentBackupIndex, required String defaultVideoUrl,
    required bool Function(Completer<void> req) isCurrentEpisode,
    required Future<void> Function() disableHwDecode,
    required Future<bool> Function(String mediaUrl, {required bool forceProxy}) reopenMedia,
    required void Function(M3u8Track failed) markTrackFailed,
    required Future<bool> Function() tryFailoverToBackup,
    required Future<bool> Function() trySelfHealLazy,
    Future<bool> Function(String mediaUrl, Map<String, String> headers)? trySniffAndReopen,
  }) async {
    if (_errorRecoveryInFlight[request] == true) return true;
    _errorRecoveryInFlight[request] = true;
    try {
      await Future.delayed(const Duration(milliseconds: 220));
      if (!isCurrentEpisode(request)) return true;

      final rawTarget = resolveEpisodeRawActionTarget(
        episodes: episodes, currentEpIndex: currentEpIndex, defaultVideoUrl: defaultVideoUrl, currentTrack: currentTrack,
      );
      final hasLazyAction = rawTarget != null &&
          (HikerActionParser.parseScriptAction(rawTarget) != null ||
              DslEpisodePlayResolver.needsDslResolution(rawTarget));
      final activeUrl = resolvedPlayUrl ?? currentTrack?.url;
      final upstreamUrl = currentTrack?.url ??
          (PlayerRecoveryCoordinator.isLoopbackProxyUrl(activeUrl)
              ? Uri.tryParse(activeUrl ?? '')?.queryParameters['url']
              : activeUrl);
      final step = PlayerRecoveryCoordinator.decideRecoveryStep(
        errorText: errorText, activeUrl: activeUrl, upstreamUrl: upstreamUrl, tracker: tracker,
        hasRemainingTracksOrBackups: hasRemainingBackupOptions(currentTrack: currentTrack, m3u8Tracks: m3u8Tracks, failedTrackUrls: failedTrackUrls, episodes: episodes, currentEpIndex: currentEpIndex, currentBackupIndex: currentBackupIndex, resolvedPlayUrl: resolvedPlayUrl),
        hasLazyAction: hasLazyAction,
      );

      if (step == RecoveryStep.ignore) return true;
      if (step == RecoveryStep.softwareDecodeFallback && activeUrl != null) {
        tracker.hasTriedSwDecode = true;
        await disableHwDecode();
        if (!isCurrentEpisode(request)) return true;
        if (await reopenMedia(activeUrl, forceProxy: false)) return true;
      } else if (step == RecoveryStep.noCleanM3u8Fallback && activeUrl != null) {
        tracker.hasTriedNoCleanM3u8 = true;
        final sep = activeUrl.contains('?') ? '&' : '?';
        if (await reopenMedia('$activeUrl${sep}no_clean=1', forceProxy: false)) return true;
      } else if (step == RecoveryStep.headlessSniffFallback && upstreamUrl != null && trySniffAndReopen != null) {
        tracker.hasTriedSniffFallback = true;
        final parsed = HikerActionParser.extractUrlAndHeaders(upstreamUrl, initialHeaders: currentTrack?.headers ?? const {});
        final sniffed = await HikerBrowserService.instance.sniffMediaUrl(
          targetUrl: parsed.url, headers: parsed.headers, cancelled: request.future,
        );
        if (!isCurrentEpisode(request)) return true;
        if (sniffed != null && await trySniffAndReopen(sniffed.url, sniffed.headers)) return true;
      } else if (step == RecoveryStep.localProxyFallback) {
        final upstream = currentTrack?.url ?? activeUrl;
        if (upstream != null) {
          tracker.hasTriedProxyFallback = true;
          if (await reopenMedia(upstream, forceProxy: true)) return true;
        }
      }
      if (!isCurrentEpisode(request)) return true;

      if (currentTrack != null) markTrackFailed(currentTrack);
      if (await tryFailoverToBackup()) return true;
      if (!isCurrentEpisode(request)) return true;
      if (hasLazyAction && tracker.canRetryLazyRefresh() && await trySelfHealLazy()) return true;
      if (!isCurrentEpisode(request)) return true;

      final upstream = currentTrack?.url ?? activeUrl;
      if (!tracker.hasTriedProxyFallback &&
          upstream != null &&
          PlayerRecoveryCoordinator.isHttpUrl(upstream) &&
          !PlayerRecoveryCoordinator.isLoopbackProxyUrl(activeUrl)) {
        tracker.hasTriedProxyFallback = true;
        if (await reopenMedia(upstream, forceProxy: true)) return true;
      }
      return false;
    } finally {
      _errorRecoveryInFlight[request] = false;
    }
  }
}
