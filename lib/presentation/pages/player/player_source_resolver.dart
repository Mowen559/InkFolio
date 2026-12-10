import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import '../../../core/database/app_database.dart';
import '../../../core/download/download_service.dart';
import '../../../core/network/http_client.dart';
import '../../../core/player/dash_mpd_resolver.dart';
import '../../../core/player/hiker_media_action.dart';
import '../../../core/player/m3u8_quality_service.dart';
import '../../../core/player/player_config.dart';
import '../../../core/player/player_lifecycle_guard.dart';
import '../../../core/player/player_recovery_coordinator.dart';
import '../../../core/player/video_fast_loader_service.dart';
import '../../../core/player/multi_line_racing_engine.dart';
import '../../../core/router/hiker_action_parser.dart';

/// 播放器视频源解析、测速选线、画质探测与断点起播服务
///
/// 专职负责流媒体 URL 解析、多线路测速、M3U8 Master 码率探测、本地路径标准化与切轨重开。
class PlayerSourceResolver {
  final Player player;
  final String? ruleTitle;
  final String? detailUrl;
  final List<Map<String, String>>? episodes;
  final int initialEpisodeIndex;
  final Duration? initialPosition;

  final int Function() currentEpIndexProvider;
  final Duration Function() positionProvider;
  final Duration Function() durationProvider;
  final double Function() playbackRateProvider;
  final bool Function() isMountedProvider;
  final bool Function(Completer<void> request) isCurrentEpisode;

  final Completer<void>? Function() episodeRequestProvider;
  final void Function(Completer<void>?) setEpisodeRequest;
  final List<M3u8Track> Function() m3u8TracksProvider;
  final void Function(List<M3u8Track>) setM3u8Tracks;
  final void Function(M3u8Track?) setCurrentTrack;
  final Map<String, String> Function() currentHeadersProvider;
  final void Function(Map<String, String>) setCurrentHeaders;
  final Set<String> failedTrackUrls;
  final void Function(String?) setResolvedPlayUrl;
  final void Function(bool) setResolvingSource;
  final void Function(bool) setRecoveringPlayback;
  final void Function(Duration? pendingPos, bool isPending, bool hasApplied, bool isSeeking) updateResumeState;
  final void Function(VoidCallback fn) setState;
  final void Function({required bool isBuffering, bool? isInitialized, String? playbackError, Duration? bufferPos}) updatePlayerUiState;
  final VoidCallback onAttachListeners;
  final VoidCallback onCheckAndApplyResume;
  final VoidCallback onStartHideTimer;

  PlayerSourceResolver({
    required this.player,
    required this.ruleTitle,
    required this.detailUrl,
    required this.episodes,
    required this.initialEpisodeIndex,
    required this.initialPosition,
    required this.currentEpIndexProvider,
    required this.positionProvider,
    required this.durationProvider,
    required this.playbackRateProvider,
    required this.isMountedProvider,
    required this.isCurrentEpisode,
    required this.episodeRequestProvider,
    required this.setEpisodeRequest,
    required this.m3u8TracksProvider,
    required this.setM3u8Tracks,
    required this.setCurrentTrack,
    required this.currentHeadersProvider,
    required this.setCurrentHeaders,
    required this.failedTrackUrls,
    required this.setResolvedPlayUrl,
    required this.setResolvingSource,
    required this.setRecoveringPlayback,
    required this.updateResumeState,
    required this.setState,
    required this.updatePlayerUiState,
    required this.onAttachListeners,
    required this.onCheckAndApplyResume,
    required this.onStartHideTimer,
  });

  /// 解析单个播放轨道并补齐标准 User-Agent
  Future<List<M3u8Track>> resolveTrack(M3u8Track track, Completer<void> request) async {
    try {
      final choices = await resolveHikerVideoSource(
        HikerPlaybackEntry(label: track.label, url: track.url, headers: track.headers, audioUrl: track.audioUrl),
        ruleTitle: ruleTitle,
        detailUrl: detailUrl,
        position: currentEpIndexProvider(),
        cancelled: request.future,
      );
      if (!isCurrentEpisode(request)) return [];
      return choices.map((source) {
        final headers = {...source.headers};
        if (!headers.keys.any((key) => key.toLowerCase() == 'user-agent')) {
          headers['User-Agent'] = AppHttpClient.platformDefaultUa;
        }
        return M3u8Track(
          label: source.label,
          url: source.url,
          bandwidth: track.bandwidth,
          resolution: track.resolution,
          isDefault: track.isDefault,
          headers: headers,
          audioUrl: source.audioUrl ?? track.audioUrl,
        );
      }).toList();
    } catch (error) {
      if (isCurrentEpisode(request)) {
        debugPrint('[PlayerSourceResolver] 线路解析异常: ${error.runtimeType}');
      }
      return [];
    }
  }

  /// 初始化并加载视频流（多线路选线 + M3U8 画质探测 + 断点注入起播）
  Future<void> initPlayer(String targetUrl, {Duration? inheritPosition}) async {
    episodeRequestProvider()?.complete();
    final request = Completer<void>();
    setEpisodeRequest(request);
    setResolvingSource(true);
    setRecoveringPlayback(false);
    setResolvedPlayUrl(null);
    updateResumeState(null, false, false, false);

    if (!isMountedProvider()) return;
    updatePlayerUiState(
      playbackError: null,
      isBuffering: true,
      isInitialized: false,
      bufferPos: Duration.zero,
    );
    onAttachListeners();
    if (!isCurrentEpisode(request) || isPlayerDisposed(player)) return;
    if (player.state.playlist.medias.isNotEmpty) {
      await player.stop().catchError((_) {});
    }
    if (!isCurrentEpisode(request) || isPlayerDisposed(player)) return;

    String openTarget;
    final offlineMatch = await DownloadService.instance.findMatchingTask(url: targetUrl);
    final localOfflinePath = offlineMatch?['local_path']?.toString() ?? '';
    final liveReadyUrl = offlineMatch != null
        ? await DownloadService.instance.getStreamableUrlIfReady(offlineMatch['id'] as String)
        : null;

    if (offlineMatch != null &&
        offlineMatch['status'] == 'completed' &&
        localOfflinePath.isNotEmpty &&
        File(localOfflinePath).existsSync()) {
      openTarget = _normalizeLocalFilePath('file://$localOfflinePath');
      setCurrentHeaders(const {});
    } else if (liveReadyUrl != null && liveReadyUrl.isNotEmpty) {
      openTarget = liveReadyUrl;
      setCurrentHeaders(const {});
    } else {
      final current = await _resolveInitialTracks(targetUrl, request);
      if (!isCurrentEpisode(request)) return;

      if (current == null) {
        setResolvingSource(false);
        updatePlayerUiState(
          isBuffering: false,
          isInitialized: true,
          playbackError: '未能解析出有效播放地址',
        );
        return;
      }

      openTarget = _normalizeLocalFilePath(current.url);
    }
    setResolvedPlayUrl(openTarget);
    _prewarmM3u8IfNeeded(openTarget, currentHeadersProvider(), request);

    final savedProgress = await _querySavedProgress(targetUrl, inheritPosition);
    if (!isCurrentEpisode(request)) return;

    Duration? pendingResume;
    if (savedProgress != null && savedProgress > 3) {
      pendingResume = Duration(seconds: savedProgress);
      updateResumeState(pendingResume, true, false, false);
    } else {
      updateResumeState(null, false, false, false);
    }

    final headers = currentHeadersProvider();
    final activeTracks = m3u8TracksProvider();
    final currentAudioUrl = activeTracks.isNotEmpty ? activeTracks.first.audioUrl : null;
    final preparedAudio = await PlayerRecoveryCoordinator.prepareExternalAudioTarget(
      currentAudioUrl,
      headers: headers,
      ruleTitle: ruleTitle,
    );
    if (!isCurrentEpisode(request) || isPlayerDisposed(player)) return;
    bool aborted() => !isCurrentEpisode(request) || isPlayerDisposed(player);
    final isLocalTarget = !openTarget.startsWith('http://') && !openTarget.startsWith('https://');
    await configurePlayerDirectAndUa(
      player,
      userAgent: headers['User-Agent'] ?? headers['user-agent'],
      isLocalFile: isLocalTarget,
      isCancelled: aborted,
    );
    if (aborted()) return;
    await configurePlayerExternalAudio(
      player,
      audioUrl: preparedAudio,
      isCancelled: aborted,
    );
    if (aborted()) return;
    setResolvingSource(false);

    await player.open(
      Media(
        openTarget,
        httpHeaders: headers.isNotEmpty ? headers : null,
        start: pendingResume,
      ),
    );
    if (aborted()) return;
    await player.setRate(playbackRateProvider());
    if (aborted()) return;

    if (durationProvider() > Duration.zero) {
      onCheckAndApplyResume();
    }

    if (isMountedProvider()) {
      updatePlayerUiState(isBuffering: true, isInitialized: true);
      onStartHideTimer();
    }
    unawaited(_analyzeM3u8MasterIfApplicable(openTarget, request));
  }

  /// 切换清晰度或备用线路并继承当前播放进度
  Future<bool> openAlternateTrack(M3u8Track track, Completer<void> request) async {
    setResolvingSource(true);
    final tracks = await resolveTrack(track, request);
    if (!isCurrentEpisode(request)) return false;
    if (tracks.isEmpty) {
      setResolvingSource(false);
      return false;
    }

    final resolved = tracks.first;
    final curPos = positionProvider();
    final currentTracks = List<M3u8Track>.of(m3u8TracksProvider());
    final idx = currentTracks.indexOf(track);
    if (idx >= 0) {
      currentTracks.replaceRange(idx, idx + 1, tracks);
      setM3u8Tracks(currentTracks);
    }
    setCurrentHeaders(resolved.headers);
    setResolvedPlayUrl(resolved.url);
    setState(() {
      setCurrentTrack(resolved);
      if (curPos > Duration.zero) {
        updateResumeState(curPos, true, false, false);
      }
    });

    bool aborted() => !isCurrentEpisode(request) || isPlayerDisposed(player);
    if (aborted()) return false;
    await player.stop().catchError((_) {});
    await configurePlayerExternalAudio(player, audioUrl: null, isCancelled: aborted);
    if (aborted()) return false;

    final mpd = await DashMpdResolver.unwrapForPlayback(resolved.url, existingAudioUrl: resolved.audioUrl, headers: resolved.headers);
    if (aborted() || mpd.blocked) return false;
    final preparedAudio = await PlayerRecoveryCoordinator.prepareExternalAudioTarget(
      mpd.audioUrl,
      headers: resolved.headers,
      ruleTitle: ruleTitle,
    );
    if (aborted()) return false;
    await configurePlayerDirectAndUa(
      player,
      userAgent: resolved.headers['User-Agent'] ?? resolved.headers['user-agent'],
      isCancelled: aborted,
    );
    await configurePlayerExternalAudio(player, audioUrl: preparedAudio, isCancelled: aborted);
    if (aborted()) return false;
    setResolvingSource(false);

    await player.open(
      Media(
        mpd.videoUrl,
        httpHeaders: resolved.headers,
        start: curPos > Duration.zero ? curPos : null,
      ),
    );
    if (aborted()) return false;
    if (durationProvider() > Duration.zero) onCheckAndApplyResume();
    return true;
  }

  // --- 私有辅助解析方法 ---

  Future<M3u8Track?> _resolveInitialTracks(String targetUrl, Completer<void> request) async {
    final entries = hikerVideoChoices(targetUrl.trim());

    // 存在多线路时优先启动高并发异步赛马
    if (entries.length > 1) {
      final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
        rawPlayUrl: targetUrl.trim(),
        ruleTitle: ruleTitle,
        detailUrl: detailUrl,
        cancelled: request.future,
      );
      if (!isCurrentEpisode(request)) return null;
      if (winner.isMultiLine && winner.playUrl.isNotEmpty) {
        final winnerTrack = M3u8Track(
          label: winner.lineName,
          url: winner.playUrl,
          bandwidth: 0,
          isDefault: true,
          headers: winner.headers,
          audioUrl: winner.audioUrl,
        );
        setCurrentTrack(winnerTrack);
        setCurrentHeaders(winner.headers);
        setM3u8Tracks([winnerTrack, ...winner.candidateTracks.where((t) => t.url != winnerTrack.url)]);
        return winnerTrack;
      }
    }

    var tracks = List<M3u8Track>.generate(entries.length, (index) {
      final source = entries[index];
      return M3u8Track(
        label: source.label,
        url: source.rawUrl ?? source.url,
        bandwidth: 0,
        isDefault: index == 0,
        headers: source.headers,
        audioUrl: source.audioUrl,
      );
    });

    failedTrackUrls.clear();
    setCurrentTrack(null);
    setCurrentHeaders({});

    if (tracks.length > 1 && tracks.every((t) => !needsHikerVideoResolution(t.url))) {
      final batches = await Future.wait(tracks.map((t) => resolveTrack(t, request)));
      if (!isCurrentEpisode(request)) return null;
      tracks = [for (final batch in batches) ...batch];
    }

    final mutableTracks = List<M3u8Track>.of(tracks);
    setM3u8Tracks(mutableTracks);

    for (final track in List<M3u8Track>.of(tracks)) {
      final resolved = await resolveTrack(track, request);
      if (!isCurrentEpisode(request)) return null;
      if (resolved.isEmpty) {
        failedTrackUrls.add(track.url);
        continue;
      }
      final idx = mutableTracks.indexOf(track);
      if (idx >= 0) {
        mutableTracks.replaceRange(idx, idx + 1, resolved);
        setM3u8Tracks(mutableTracks);
      }
      setCurrentTrack(resolved.first);
      setCurrentHeaders(resolved.first.headers);
      return resolved.first;
    }
    return null;
  }

  Future<String> _analyzeM3u8MasterIfApplicable(String cleanUrl, Completer<void> request) async {
    final isSensitiveAuth = VideoFastLoaderService.hasSensitiveAuthToken(cleanUrl);
    final tracksNow = m3u8TracksProvider();
    final headers = currentHeadersProvider();
    if (!isSensitiveAuth && M3u8QualityService.instance.isM3u8(cleanUrl)) {
      final analyzed = await M3u8QualityService.instance.fetchAndAnalyze(cleanUrl, headers: headers);
      if (!isCurrentEpisode(request)) return cleanUrl;
      if (analyzed.isNotEmpty) {
        final merged = PlayerTrackQualityEnricher.mergeAnalyzedMasterTracks(
          existingTracks: tracksNow,
          sourceTrack: tracksNow.isNotEmpty ? tracksNow.first : null,
          analyzedSubTracks: analyzed,
          fallbackHeaders: headers,
        );
        setM3u8Tracks(merged.tracks);
        setCurrentTrack(merged.selected);
        return merged.selected.url;
      }
    }
    return cleanUrl;
  }

  String _normalizeLocalFilePath(String cleanUrl) {
    String openTarget = cleanUrl.trim();
    if (openTarget.startsWith('file://')) {
      try {
        final uri = Uri.parse(openTarget);
        if (uri.scheme == 'file' && uri.authority.isEmpty) {
          openTarget = uri.toFilePath(windows: Platform.isWindows);
        } else {
          openTarget = openTarget.replaceFirst(RegExp(r'^file://+'), '');
        }
      } catch (_) {
        openTarget = openTarget.replaceFirst(RegExp(r'^file://+'), '');
      }
    }
    return openTarget;
  }

  void _prewarmM3u8IfNeeded(
    String openTarget,
    Map<String, String> headers,
    Completer<void> request,
  ) {
    if (openTarget.startsWith('http://') || openTarget.startsWith('https://')) {
      if (openTarget.contains('.m3u8') || openTarget.contains('/hls/')) {
        unawaited(VideoFastLoaderService.instance.prewarmM3u8Segments(
          openTarget,
          headers: headers.isNotEmpty ? headers : null,
          cancelled: request.future,
        ));
      }
    }
  }

  Future<int?> _querySavedProgress(String targetUrl, Duration? inheritPosition) async {
    try {
      if (inheritPosition != null && inheritPosition > Duration.zero) {
        return inheritPosition.inSeconds;
      }
      final curIdx = currentEpIndexProvider();
      if (curIdx == initialEpisodeIndex && initialPosition != null && initialPosition! > Duration.zero) {
        return initialPosition!.inSeconds;
      }
      final currentEpTitle = episodes != null && curIdx < episodes!.length
          ? episodes![curIdx]['title']
          : null;
      return await AppDatabase.instance.getPlaybackProgress(
        targetUrl,
        detailUrl: detailUrl,
        episodeTitle: currentEpTitle,
      );
    } catch (e) {
      debugPrint('[PlayerSourceResolver] 查询历史播放进度异常: $e');
      return null;
    }
  }
}
