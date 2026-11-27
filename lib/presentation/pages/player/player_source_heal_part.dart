part of '../player_page.dart';

/// 播放器流媒体初始化、轨道解析、弹幕装载、防盗链短效缓存清理自愈与备用源故障转移切片
extension _PlayerSourceHealPart on _PlayerPageState {
  Future<List<M3u8Track>> _resolveTrack(M3u8Track track, Completer<void> request) =>
      PlayerTrackController.resolveSingleTrack(
        track: track, request: request, ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
        currentEpIndex: _currentEpIndex, isCurrentEpisode: _isCurrentEpisode,
        onSubtitlesFound: (subs) => _pendingRuleSubtitles = [..._pendingRuleSubtitles, ...subs],
      );

  Future<bool> _configureAndOpenMedia(
    String mediaUrl,
    Map<String, String> headers,
    Duration? startOffset,
    Completer<void> request,
  ) async {
    await configurePlayerDirectAndUa(
      _player,
      userAgent: headers['User-Agent'] ?? headers['user-agent'],
      playbackRate: _playbackRate,
    );
    if (!_isCurrentEpisode(request)) return false;
    _resolvingSource = false;

    await _player.open(
      Media(mediaUrl, httpHeaders: headers.isNotEmpty ? headers : null, start: startOffset),
    );
    if (!_isCurrentEpisode(request)) return false;
    if (_pendingRuleSubtitles.isNotEmpty) {
      unawaited(_avTrackController.mountRuleSubtitles(_pendingRuleSubtitles));
    }
    await _applyPlaybackRate();
    if (!_isCurrentEpisode(request)) return false;

    if (_duration > Duration.zero) _checkAndApplyResumeIfReady();
    return true;
  }

  Future<void> _initPlayer(String targetUrl, {Duration? inheritPosition, bool preserveExistingTracks = false}) async {
    final preTracks = preserveExistingTracks ? List<M3u8Track>.of(_m3u8Tracks) : const <M3u8Track>[];
    final preTrack = preserveExistingTracks ? _currentTrack : null;
    _episodeRequest?.complete();
    final request = _episodeRequest = Completer<void>();
    _resolvingSource = true;
    _recoveringPlayback = false;
    _resolvedPlayUrl = null;
    _isSeekingResume = false;
    if (!preserveExistingTracks) _manualQualityLocked = false;
    if (!mounted) return;
    _resetStreamLoadState();
    _clock.updateBuffer(Duration.zero, controlsVisible: _showControls, force: true);
    _attachPlayerListeners();
    if (_player.state.playlist.medias.isNotEmpty) await _player.stop();
    if (!_isCurrentEpisode(request)) return;

    final trimmedTarget = targetUrl.trim();
    if (MagnetStreamingManager.isMagnetOrThunder(trimmedTarget)) {
      _handleMagnetTarget(trimmedTarget, request, inheritPosition);
      return;
    }

    final resumeFuture = _lookupSavedResumeSeconds(trimmedTarget, trimmedTarget, inheritPosition);
    final cleanUrl = await _resolveInitialTrackUrl(trimmedTarget, request);
    if (!_isCurrentEpisode(request)) return;
    if (cleanUrl == null) {
      _resolvingSource = false;
      _mutateState(() {
        _isBuffering = false;
        _isInitialized = true;
        _playbackError = '未能解析出有效播放地址';
      });
      return;
    }

    if (preserveExistingTracks && preTracks.isNotEmpty) {
      final restored = PlayerTrackQualityEnricher.mergePreservedTracksAfterSwitch(
        preservedTracks: preTracks,
        switchedFrom: preTrack ?? _currentTrack,
        resolvedBatch: _m3u8Tracks,
        failedTrackUrls: _failedTrackUrls,
      );
      _mutateState(() {
        _m3u8Tracks = restored.tracks;
        if (restored.currentTrack != null) _currentTrack = restored.currentTrack;
      });
    }

    final openTarget = _normalizeFileTarget(cleanUrl);
    _resolvedPlayUrl = openTarget;
    unawaited(_loadDanmaku());

    var savedProgress = await resumeFuture;
    if ((savedProgress == null || savedProgress <= 3) && openTarget != trimmedTarget) {
      savedProgress = await _lookupSavedResumeSeconds(trimmedTarget, openTarget, inheritPosition);
    }
    if (!_isCurrentEpisode(request)) return;

    _setupResumeGuard(savedProgress);
    final startOffset = (_pendingResumePosition != null && _pendingResumePosition!.inSeconds > 3)
        ? _pendingResumePosition
        : null;
    if (!await _configureAndOpenMedia(openTarget, _currentHeaders, startOffset, request)) return;

    if (mounted) {
      _mutateState(() => _isInitialized = true);
      _checkFirstFrameRendered();
      _startHideTimer();
    }
    unawaited(_postOpenAnalyzeAndEnrich(openTarget, request, preserveExistingTracks: preserveExistingTracks));
  }

  void _resetStreamLoadState({bool clearInit = true}) {
    _mutateState(() {
      _playbackError = null;
      if (clearInit) _isInitialized = false;
      _hasRenderedFirstFrame = false;
      _isBuffering = true;
      _duration = Duration.zero;
      if (clearInit) _bufferPosition = Duration.zero;
    });
  }

  void _handleMagnetTarget(String trimmedTarget, Completer<void> request, Duration? inheritPosition) {
    if (MagnetStreamingManager.instance.getSupportedDrivers().isEmpty) {
      _mutateState(() {
        _resolvingSource = false;
        _isBuffering = false;
        _playbackError = '当前运行环境暂无可用的磁力流媒体解析引擎。';
      });
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isCurrentEpisode(request)) return;
      MagnetEpisodeSheet.show(
        context,
        magnetUrl: trimmedTarget,
        title: _effectiveTitle,
        onStreamReady: (streamRes) {
          if (mounted) _initPlayer(streamRes.streamUrl, inheritPosition: inheritPosition);
        },
      );
    });
  }

  void _rememberCurrentEpisodeTracks([String? rawTarget]) {
    final raw = (rawTarget ?? _effectiveVideoUrl).trim();
    if (raw.isEmpty || _m3u8Tracks.isEmpty) return;
    PlayerQualityMemory.instance.rememberEpisodeTracks(
      ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
      rawPlayUrl: raw, tracks: _m3u8Tracks, activeTrack: _currentTrack,
    );
  }

  Future<String?> _resolveInitialTrackUrl(String trimmedTarget, Completer<void> request) async {
    final prefQ = await PlayerQualityMemory.instance.loadPreferredQuality(
      ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
    );
    if (!_isCurrentEpisode(request)) return null;

    final preloaded = EpisodePreloaderService.instance.peekFresh(
      ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
      episodeIndex: _currentEpIndex, rawUrl: trimmedTarget,
    );
    if (preloaded != null) {
      _failedTrackUrls.clear();
      _m3u8Tracks = List<M3u8Track>.from(preloaded.candidateTracks);
      _currentTrack = PlayerQualityMemory.pickBestOrPreferredTrack(_m3u8Tracks, preferredQuality: prefQ);
      _currentHeaders = _currentTrack!.headers;
      if (preloaded.subtitles.isNotEmpty) _pendingRuleSubtitles = List<HikerSubtitleItem>.from(preloaded.subtitles);
      _rememberCurrentEpisodeTracks(trimmedTarget);
      return _currentTrack!.url;
    }

    final recalled = PlayerQualityMemory.instance.recallEpisodeTracks(
      ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl, rawPlayUrl: trimmedTarget,
    );
    if (recalled != null && recalled.tracks.isNotEmpty) {
      final best = PlayerQualityMemory.pickBestOrPreferredTrack(
        recalled.tracks, preferredQuality: prefQ, failedUrls: _failedTrackUrls,
      );
      if (!needsHikerVideoResolution(best.url)) {
        _m3u8Tracks = recalled.tracks;
        _currentTrack = best;
        _currentHeaders = best.headers;
        return best.url;
      }
    }

    final entries = hikerVideoChoices(trimmedTarget);
    for (final e in entries) {
      if (e.subtitles.isNotEmpty) _pendingRuleSubtitles = [..._pendingRuleSubtitles, ...e.subtitles];
    }

    if (entries.length > 1) {
      final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
        rawPlayUrl: trimmedTarget, ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
        position: _currentEpIndex, preferredQuality: prefQ,
      );
      if (!_isCurrentEpisode(request)) return null;
      if (winner.isDirectlyPlayable) {
        final built = PlayerTrackQualityEnricher.buildTracksFromRaceWinner(winner);
        _failedTrackUrls.clear();
        _currentTrack = built.winnerTrack;
        _currentHeaders = built.headers;
        _m3u8Tracks = built.tracks;
        _rememberCurrentEpisodeTracks(trimmedTarget);
        return built.winnerTrack.url;
      }
    }

    final tracks = List<M3u8Track>.generate(entries.length, (index) {
      final source = entries[index];
      return M3u8Track(
        label: source.label, url: source.rawUrl ?? source.url, bandwidth: 0,
        isDefault: index == 0, headers: source.headers,
      );
    });
    _failedTrackUrls.clear();
    _currentTrack = null;
    _currentHeaders = {};
    _m3u8Tracks = tracks;

    final resolvedResult = await PlayerTrackController.resolveFallbackTracksFastFirst(
      initialTracks: tracks, request: request, isCurrentEpisode: _isCurrentEpisode,
      resolveTrack: _resolveTrack, failedTrackUrls: _failedTrackUrls,
    );
    if (!_isCurrentEpisode(request) || resolvedResult == null) return null;
    _m3u8Tracks = resolvedResult.tracks;
    _currentTrack = resolvedResult.chosen;
    _currentHeaders = resolvedResult.chosen.headers;
    _rememberCurrentEpisodeTracks(trimmedTarget);
    return resolvedResult.chosen.url;
  }

  /// 在流已开始解码后异步分析 Master M3U8 子画质并探测其余线路，兼顾秒播与优先高画质
  Future<void> _postOpenAnalyzeAndEnrich(
    String openTarget,
    Completer<void> request, {
    required bool preserveExistingTracks,
  }) async {
    final upgradedUrl = await _analyzeM3u8IfNeeded(openTarget, request);
    if (!_isCurrentEpisode(request)) return;
    if (!_manualQualityLocked &&
        _currentTrack != null &&
        HikerActionParser.extractUrlAndHeaders(upgradedUrl).url.trim() !=
            HikerActionParser.extractUrlAndHeaders(openTarget).url.trim()) {
      await _openAlternateTrack(_currentTrack!, request);
      if (!_isCurrentEpisode(request)) return;
    }
    if (_m3u8Tracks.length > 1) {
      await _enrichRemainingTracksInBackground(request);
    }
  }

  Future<String> _analyzeM3u8IfNeeded(String cleanUrl, Completer<void> request) async {
    final isSensitiveAuth = VideoFastLoaderService.hasSensitiveAuthToken(cleanUrl);
    if (!isSensitiveAuth && !cleanUrl.contains('/download-live/') && M3u8QualityService.instance.isM3u8(cleanUrl)) {
      final analyzed = await M3u8QualityService.instance.fetchAndAnalyze(cleanUrl, headers: _currentHeaders);
      if (!_isCurrentEpisode(request)) return cleanUrl;
      if (analyzed.isNotEmpty) {
        final prefQ = PlayerQualityMemory.instance.getCachedPreferredQuality(
          ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
        );
        final merged = PlayerTrackQualityEnricher.mergeAnalyzedMasterTracks(
          existingTracks: _m3u8Tracks,
          sourceTrack: _currentTrack ?? M3u8Track(label: '自动画质', url: cleanUrl, bandwidth: 0, isDefault: true, headers: _currentHeaders),
          analyzedSubTracks: analyzed,
          fallbackHeaders: _currentHeaders,
          preferredQuality: _manualQualityLocked ? null : prefQ,
        );
        _mutateState(() {
          _m3u8Tracks = merged.tracks;
          if (!_manualQualityLocked) _currentTrack = merged.selected;
        });
        _rememberCurrentEpisodeTracks();
        return merged.selected.url;
      }
    }
    return cleanUrl;
  }

  Future<void> _enrichRemainingTracksInBackground(Completer<void> request) async {
    final prefQ = PlayerQualityMemory.instance.getCachedPreferredQuality(
      ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
    );
    final outcome = await PlayerTrackController.discoverAndPickUpgrade(
      currentTracks: _m3u8Tracks, activeTrack: _currentTrack, failedTrackUrls: _failedTrackUrls,
      preferredQuality: prefQ, manualQualityLocked: _manualQualityLocked,
      resolveTrack: (t) => _resolveTrack(t, request), isCancelled: () => !_isCurrentEpisode(request),
    );
    if (outcome == null || !_isCurrentEpisode(request)) return;
    _mutateState(() => _m3u8Tracks = outcome.tracks);
    _rememberCurrentEpisodeTracks();
    final target = outcome.upgradeTarget;
    if (target != null && await _openAlternateTrack(target, request) && _isCurrentEpisode(request)) {
      final badge = M3u8QualityService.resolveDisplayBadgeLabel(
        trackLabel: target.label, trackUrl: target.url, trackResolution: target.resolution, trackBandwidth: target.bandwidth,
      );
      _showOsd(text: '已自动切换至更高画质: $badge', icon: Icons.high_quality);
    }
  }

  String _normalizeFileTarget(String cleanUrl) {
    final openTarget = cleanUrl.trim();
    if (!openTarget.startsWith('file://')) return openTarget;
    try {
      final uri = Uri.parse(openTarget);
      if (uri.scheme == 'file' && uri.authority.isEmpty) {
        return uri.toFilePath(windows: Platform.isWindows);
      }
    } catch (_) {}
    return openTarget.replaceFirst(RegExp(r'^file://+'), '');
  }

  Future<int?> _lookupSavedResumeSeconds(String targetUrl, String openTarget, Duration? inheritPosition) async {
    try {
      if (inheritPosition != null && inheritPosition > Duration.zero) return inheritPosition.inSeconds;
      if (_currentEpIndex == widget.initialEpisodeIndex && widget.initialPosition != null && widget.initialPosition! > Duration.zero) {
        return widget.initialPosition!.inSeconds;
      }
      final currentEpTitle = _episodes != null && _currentEpIndex < _episodes!.length ? _episodes![_currentEpIndex]['title'] : null;
      var saved = await AppDatabase.instance.getPlaybackProgress(targetUrl, detailUrl: widget.detailUrl, episodeTitle: currentEpTitle);
      if ((saved == null || saved <= 3) && openTarget != targetUrl) {
        saved = await AppDatabase.instance.getPlaybackProgress(openTarget, detailUrl: widget.detailUrl, episodeTitle: currentEpTitle);
      }
      return saved;
    } catch (e) {
      debugPrint('[PlayerPage] 查询历史播放进度异常: $e');
      return null;
    }
  }

  void _setupResumeGuard(int? savedProgress) {
    _firstShortDurationAt = null;
    _resumePendingStartedAt = null;
    _isSeekingResume = false;
    _hasAppliedResume = false;
    final hasResume = savedProgress != null && savedProgress > 3;
    _pendingResumePosition = hasResume ? Duration(seconds: savedProgress) : null;
    _initialResumeTarget = _pendingResumePosition;
    _isResumePending = hasResume;
  }

  String _danmakuEpisodeKeyFor(int epIndex, [String? seriesOverride, String? epOverride]) {
    final (s, e) = (seriesOverride != null && epOverride != null)
        ? (seriesOverride, epOverride)
        : _extractSeriesAndEpisodeAt(epIndex);
    return DanmakuSessionCoordinator.buildEpisodeKey(
      detailUrl: widget.detailUrl,
      seriesTitle: s,
      episodeIndex: epIndex,
      episodeTitle: e,
    );
  }

  String _currentDanmakuEpisodeKey([String? seriesOverride, String? epOverride]) =>
      _danmakuEpisodeKeyFor(_currentEpIndex, seriesOverride, epOverride);

  Future<void> _loadDanmaku() async {
    final (effectiveSeries, effectiveEp) = _extractEffectiveSeriesAndEpisode();
    final epKey = _currentDanmakuEpisodeKey(effectiveSeries, effectiveEp);
    try {
      final matchResult = await _danmakuCoordinator.loadEpisodeDanmakuIfNeeded(
        episodeKey: epKey,
        readCurrentEpisodeKey: () => mounted ? _currentDanmakuEpisodeKey() : '',
        loader: () => DanmakuPluginProvider.instance.loadDanmaku(
          videoUrl: _resolvedPlayUrl ?? _currentTrack?.url ?? _effectiveVideoUrl,
          seriesTitle: effectiveSeries,
          episodeTitle: effectiveEp,
          extra: widget.detailExtra,
        ),
      );
      if (mounted && matchResult != null && matchResult.items.isNotEmpty) {
        _mutateState(() {
          _danmakuList = matchResult.items;
          _danmakuSourceLabel = matchResult.sourceLabel;
        });
        _syncClockForDanmaku();
      }
    } catch (e) {
      debugPrint('[PlayerPage] 自动匹配弹幕异常: $e');
    }
  }

  void _switchTrack(M3u8Track track) async {
    final request = _episodeRequest;
    if (request == null || PlayerTrackQualityEnricher.isSameTrackUrl(track, _currentTrack)) return;
    _manualQualityLocked = true;
    unawaited(PlayerQualityMemory.instance.rememberUserSelectedQuality(
      track, ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
    ));
    _showOsd(text: '切换至: ${M3u8QualityService.resolveDisplayBadgeLabel(trackLabel: track.label, trackUrl: track.url)}', icon: Icons.high_quality);
    if (!await _openAlternateTrack(track, request) && _isCurrentEpisode(request)) {
      _showOsd(text: '该清晰度源已失效，已自动保留其余画质', icon: Icons.warning_amber);
    }
  }

  Future<bool> _openAlternateTrack(M3u8Track track, Completer<void> request, {bool skipProbe = false}) async {
    _resolvingSource = true;
    final resolvedList = await _resolveTrack(track, request);
    if (!_isCurrentEpisode(request)) return false;
    final probeOk = resolvedList.isNotEmpty &&
        (skipProbe || await MultiLineRacingEngine.instance.probePlayableStream(resolvedList.first.url, resolvedList.first.headers));
    if (!_isCurrentEpisode(request)) return false;
    if (!probeOk) {
      _resolvingSource = false;
      _failedTrackUrls.add(track.url);
      if (resolvedList.isNotEmpty) _failedTrackUrls.add(resolvedList.first.url);
      _mutateState(() => _m3u8Tracks = PlayerTrackQualityEnricher.pruneFailedTrack(_m3u8Tracks, track));
      return false;
    }

    final merged = PlayerTrackQualityEnricher.mergePreservedTracksAfterSwitch(
      preservedTracks: _m3u8Tracks,
      switchedFrom: track,
      resolvedBatch: resolvedList,
      failedTrackUrls: _failedTrackUrls,
    );
    final chosen = merged.currentTrack ?? resolvedList.first;
    final curPos = _position;
    _currentHeaders = chosen.headers;
    _resolvedPlayUrl = chosen.url;
    _resetStreamLoadState(clearInit: false);
    _mutateState(() {
      _m3u8Tracks = merged.tracks;
      _currentTrack = chosen;
      if (curPos > Duration.zero) {
        _pendingResumePosition = curPos;
        _isResumePending = true;
        _hasAppliedResume = false;
      }
    });
    _rememberCurrentEpisodeTracks();
    final ok = await _configureAndOpenMedia(chosen.url, chosen.headers, curPos > Duration.zero ? curPos : null, request);
    if (ok && mounted) _checkFirstFrameRendered();
    return ok;
  }

  Future<void> _initPlayerPreservingTracks(String targetUrl, {Duration? inheritPosition}) =>
      _initPlayer(targetUrl, inheritPosition: inheritPosition, preserveExistingTracks: true);

  /// 遭遇播放流受阻时，前置清理短效防盗链缓存并重新求值 lazyRule 刷新凭据
  Future<bool> _trySelfHealWithFreshLazyUrl() {
    if (_hasRetriedLazyResolve || widget.ruleTitle == null) return Future.value(false);
    _hasRetriedLazyResolve = true;
    return PlayerTrackController.trySelfHealWithFreshLazyUrl(
      hasRetriedLazyResolve: false,
      ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl, episodes: _episodes,
      currentEpIndex: _currentEpIndex, defaultVideoUrl: _effectiveVideoUrl,
      currentTrack: _currentTrack, m3u8Tracks: _m3u8Tracks, episodeRequest: _episodeRequest,
      position: _position, pendingResumePosition: _pendingResumePosition,
      isMounted: mounted, initPlayer: _initPlayerPreservingTracks,
      showOsd: (text, icon) => _showOsd(text: text, icon: icon),
      isCurrentEpisode: _isCurrentEpisode,
    );
  }

  Future<bool> _tryFailoverToBackup() => PlayerTrackController.tryFailoverToBackup(
        episodeRequest: _episodeRequest, currentTrack: _currentTrack,
        m3u8Tracks: _m3u8Tracks, failedTrackUrls: _failedTrackUrls,
        episodes: _episodes, currentEpIndex: _currentEpIndex,
        currentBackupIndex: _currentBackupIndex, resolvedPlayUrl: _resolvedPlayUrl,
        position: _position, pendingResumePosition: _pendingResumePosition,
        isCurrentEpisode: _isCurrentEpisode,
        openAlternateTrack: (track, req) => _openAlternateTrack(track, req, skipProbe: true),
        initPlayer: _initPlayerPreservingTracks,
        onBackupIndexChanged: (nextIdx) => _currentBackupIndex = nextIdx,
        showOsd: (text, icon) => _showOsd(text: text, icon: icon),
      );

  String _formatPlaybackError(String rawErr, String? playUrl) =>
      PlayerTrackController.formatPlaybackError(rawErr, playUrl);

  void _retryCurrentEpisode() async {
    final curRaw = (_episodes != null && _currentEpIndex < _episodes!.length)
        ? (_episodes![_currentEpIndex]['url'] ?? _effectiveVideoUrl)
        : _effectiveVideoUrl;
    clearHikerMediaActionCache();
    EpisodePreloaderService.instance.invalidate(
      ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
      episodeIndex: _currentEpIndex, rawUrl: curRaw,
    );
    PlayerQualityMemory.instance.invalidateEpisodeTracks(
      ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl, rawPlayUrl: curRaw,
    );
    _hasRetriedLazyResolve = false;
    _currentBackupIndex = 0;
    _failedTrackUrls.clear();
    _resetStreamLoadState(clearInit: false);
    if (await _trySelfHealWithFreshLazyUrl()) return;
    final currentPos = _position > Duration.zero ? _position : _pendingResumePosition;
    _initPlayer(curRaw, inheritPosition: currentPos);
  }
}
