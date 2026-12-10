part of '../player_page.dart';

/// 播放器流媒体初始化、轨道解析、弹幕装载、防盗链短效缓存清理自愈与备用源故障转移切片
extension _PlayerSourceHealPart on _PlayerPageState {
  Future<List<M3u8Track>> _resolveTrack(M3u8Track track, Completer<void> request, [Future<void>? cancelled]) =>
      PlayerTrackController.resolveSingleTrack(
        track: track, request: request, ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
        pageParams: DslEpisodePlayResolver.withEpisodeParams(widget.detailExtra, _episodes, _currentEpIndex), currentEpIndex: _currentEpIndex, isCurrentEpisode: _isCurrentEpisode,
        onSubtitlesFound: (subs) => _pendingRuleSubtitles = [..._pendingRuleSubtitles, ...subs],
        cancelled: cancelled,
      );

  Future<bool> _configureAndOpenMedia(String mediaUrl, Map<String, String> headers, Duration? startOffset, Completer<void> request, {bool forceProxy = false, String? audioUrl}) async {
    final mpd = await DashMpdResolver.unwrapForPlayback(mediaUrl, existingAudioUrl: audioUrl ?? _currentTrack?.audioUrl, headers: headers);
    if (!_isCurrentEpisode(request) || mpd.blocked) return false;
    final prepared = await PlayerRecoveryCoordinator.prepareMediaTarget(mpd.videoUrl, headers: headers, ruleTitle: widget.ruleTitle, forceProxy: forceProxy);
    final preparedAudio = await PlayerRecoveryCoordinator.prepareExternalAudioTarget(mpd.audioUrl, headers: headers, ruleTitle: widget.ruleTitle);
    if (!_isCurrentEpisode(request)) return false;
    _resolvedPlayUrl = prepared.url;
    if (!prepared.proxied) _currentHeaders = prepared.headers;
    if (_player.state.playlist.medias.isNotEmpty) await _player.stop().catchError((_) {});
    await configurePlayerExternalAudio(_player, audioUrl: null);
    if (!_isCurrentEpisode(request)) return false;
    final isP2p = PlayerStallWatchdog.isLocalTorrentStreamUrl(prepared.url) || MagnetStreamingManager.isMagnetOrThunder(mediaUrl);
    final isCloud = PlayerRecoveryCoordinator.needsCloudProxyForUrl(mpd.videoUrl);
    _stallWatchdog.setStreamMode(isP2pStream: isP2p, isCloudStream: isCloud);
    debugPrint('[PlayerPage] 打开媒体流: proxied=${prepared.proxied}, cloud=$isCloud, host=${Uri.tryParse(mpd.videoUrl)?.host ?? ''}');
    await _controller.platform.future.timeout(const Duration(seconds: 2)).catchError((_) => null);
    if (!_isCurrentEpisode(request)) return false;
    final isLocalTarget = !prepared.url.startsWith('http://') && !prepared.url.startsWith('https://');
    await configurePlayerDirectAndUa(_player, userAgent: headers['User-Agent'] ?? headers['user-agent'] ?? prepared.headers['User-Agent'], playbackRate: _playbackRate, networkTimeoutSeconds: isP2p ? 90 : (prepared.proxied ? 45 : 15), isLocalFile: isLocalTarget, isCancelled: () => _isPageDisposed || !mounted);
    await configurePlayerExternalAudio(_player, audioUrl: preparedAudio);
    if (_isPageDisposed || isPlayerDisposed(_player) || !_isCurrentEpisode(request)) return false;
    try {
      await _player.open(Media(prepared.url, httpHeaders: prepared.headers.isNotEmpty ? prepared.headers : null, start: startOffset));
    } catch (_) { return false; }
    if (_isPageDisposed || isPlayerDisposed(_player) || !_isCurrentEpisode(request)) { unawaited(_player.stop().catchError((_) {})); return false; }
    _mutateState(() => _resolvingSource = false);
    _syncAutoPipPolicy();
    if (_pendingRuleSubtitles.isNotEmpty) unawaited(_avTrackController.mountRuleSubtitles(_pendingRuleSubtitles));
    await _applyPlaybackRate();
    if (!_isCurrentEpisode(request)) return false;
    if (_duration > Duration.zero) _checkAndApplyResumeIfReady();
    return true;
  }

  Future<void> _initPlayer(String targetUrl, {Duration? inheritPosition, bool preserveExistingTracks = false}) async {
    final preTracks = preserveExistingTracks ? List<M3u8Track>.of(_m3u8Tracks) : const <M3u8Track>[];
    final preTrack = preserveExistingTracks ? _currentTrack : null;
    if (!(_episodeRequest?.isCompleted ?? true)) _episodeRequest?.complete();
    final request = _episodeRequest = Completer<void>();
    _resolvingSource = true;
    _recoveringPlayback = false;
    _preloadedNextForCurrent = false;
    _stallWatchdog.resetForNewEpisode();
    _stallCheckTimer?.cancel();
    _stallCheckTimer = Timer.periodic(const Duration(seconds: 2), (_) => _evaluateStallWatchdog());
    _resolvedPlayUrl = null;
    _isSeekingResume = false;
    if (!preserveExistingTracks) { _manualQualityLocked = false; _resetEpisodeRecoveryState(); }
    if (!mounted) return;
    _resetStreamLoadState();
    _clock.updateBuffer(Duration.zero, controlsVisible: _showControls, force: true);
    _attachPlayerListeners();

    final trimmedTarget = targetUrl.trim();
    if (MagnetStreamingManager.isMagnetOrThunder(trimmedTarget)) {
      if (_player.state.playlist.medias.isNotEmpty) await _player.stop().catchError((_) {});
      if (_isCurrentEpisode(request)) _handleMagnetTarget(trimmedTarget, request, inheritPosition);
      return;
    }

    final resumeFuture = _lookupSavedResumeSeconds(trimmedTarget, trimmedTarget, inheritPosition);
    final cleanUrl = await _resolveInitialTrackUrl(trimmedTarget, request);
    if (!_isCurrentEpisode(request)) return;
    if (cleanUrl == null) {
      if (_player.state.playlist.medias.isNotEmpty) await _player.stop().catchError((_) {});
      if (_isCurrentEpisode(request)) {
        final detailErr = DslEpisodePlayResolver.consumeLastError();
        _resolvingSource = false;
        _mutateState(() {
          _isBuffering = false;
          _isInitialized = true;
          _playbackError = (detailErr != null && detailErr.isNotEmpty) ? detailErr : '未能解析出有效播放地址';
        });
        _syncAutoPipPolicy();
      }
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
    _lastPositionAdvanceAt = null;
    _mutateState(() {
      _playbackError = null;
      if (clearInit) _isInitialized = false;
      _hasRenderedFirstFrame = false;
      _isBuffering = true;
      _duration = Duration.zero;
      if (clearInit) _bufferPosition = Duration.zero;
    });
    _syncAutoPipPolicy();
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
      rawPlayUrl: raw, tracks: _m3u8Tracks, activeTrack: _currentTrack, episodeIndex: _currentEpIndex,
    );
  }

  Future<String?> _resolveInitialTrackUrl(String trimmedTarget, Completer<void> request) async {
    final preloaded = await EpisodePreloaderService.instance.waitOrPeekFresh(
      ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
      episodeIndex: _currentEpIndex, rawUrl: trimmedTarget,
    );
    final prefQ = PlayerQualityMemory.instance.getCachedPreferredQuality(
          ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
        ) ??
        await PlayerQualityMemory.instance.loadPreferredQuality(
          ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
        );
    if (!_isCurrentEpisode(request)) return null;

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
      ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl, rawPlayUrl: trimmedTarget, episodeIndex: _currentEpIndex,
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

    Set<String> failedFromRace = const {};
    if (entries.length > 1) {
      final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
        rawPlayUrl: trimmedTarget, ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
        position: _currentEpIndex, pageParams: DslEpisodePlayResolver.withEpisodeParams(widget.detailExtra, _episodes, _currentEpIndex), preferredQuality: prefQ,
        cancelled: request.future,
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
      failedFromRace = winner.failedUrls;
    }

    final tracks = [
      for (int i = 0; i < entries.length; i++)
        M3u8Track(label: entries[i].label, url: entries[i].rawUrl ?? entries[i].url, bandwidth: 0, isDefault: i == 0, headers: entries[i].headers, audioUrl: entries[i].audioUrl),
    ];
    _failedTrackUrls..clear()..addAll(failedFromRace);
    _currentTrack = null;
    _currentHeaders = {};
    _m3u8Tracks = tracks;

    final resolvedResult = await PlayerTrackController.resolveFallbackTracksFastFirst(
      initialTracks: tracks, request: request, isCurrentEpisode: _isCurrentEpisode,
      resolveTrack: _resolveTrack, resolveTrackWithCancel: _resolveTrack, failedTrackUrls: _failedTrackUrls, pageParams: DslEpisodePlayResolver.withEpisodeParams(widget.detailExtra, _episodes, _currentEpIndex),
    );
    if (!_isCurrentEpisode(request) || resolvedResult == null) return null;
    _m3u8Tracks = resolvedResult.tracks;
    _currentTrack = resolvedResult.chosen;
    _currentHeaders = resolvedResult.chosen.headers;
    _rememberCurrentEpisodeTracks(trimmedTarget);
    return resolvedResult.chosen.url;
  }

  /// 在流已开始解码后异步分析 Master M3U8 子画质并探测其余线路，兼顾秒播与零抢带宽防卡顿
  Future<void> _postOpenAnalyzeAndEnrich(
    String openTarget,
    Completer<void> request, {
    required bool preserveExistingTracks,
  }) async {
    final beforeTracks = _m3u8Tracks.length;
    final upgradedUrl = await _analyzeM3u8IfNeeded(openTarget, request);
    if (!_isCurrentEpisode(request)) return;
    final hasNewVariant = _m3u8Tracks.length > beforeTracks && _m3u8Tracks.length > 1;
    if (hasNewVariant && !_manualQualityLocked && _currentTrack != null &&
        HikerActionParser.extractUrlAndHeaders(upgradedUrl).url.trim() !=
            HikerActionParser.extractUrlAndHeaders(openTarget).url.trim()) {
      await _openAlternateTrack(_currentTrack!, request);
      if (!_isCurrentEpisode(request)) return;
    }
    if (_m3u8Tracks.length > 1) {
      await Future.delayed(const Duration(milliseconds: 1400));
      if (_isCurrentEpisode(request)) await _enrichRemainingTracksInBackground(request);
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
    final prefQ = PlayerQualityMemory.instance.getCachedPreferredQuality(ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl);
    final outcome = await PlayerTrackController.discoverAndPickUpgrade(
      currentTracks: _m3u8Tracks, activeTrack: _currentTrack, failedTrackUrls: _failedTrackUrls,
      preferredQuality: prefQ, manualQualityLocked: _manualQualityLocked,
      resolveTrack: (t) => _resolveTrack(t, request), isCancelled: () => !_isCurrentEpisode(request),
    );
    if (outcome == null || !_isCurrentEpisode(request)) return;
    _mutateState(() => _m3u8Tracks = outcome.tracks);
    _rememberCurrentEpisodeTracks();
    final target = outcome.upgradeTarget;
    final canInterruptForUpgrade = !_hasRenderedFirstFrame || _isBuffering;
    if (target != null && canInterruptForUpgrade && await _openAlternateTrack(target, request) && _isCurrentEpisode(request)) {
      final badge = M3u8QualityService.resolveDisplayBadgeLabel(trackLabel: target.label, trackUrl: target.url, trackResolution: target.resolution, trackBandwidth: target.bandwidth);
      _showOsd(text: '已自动切换至更高画质: $badge', icon: Icons.high_quality);
    }
  }

  void _evaluateStallWatchdog() {
    final req = _episodeRequest;
    if (!mounted || req == null || _handedOffToPip || _resolvingSource || _recoveringPlayback || _playbackError != null) return;
    if (_maybeRecoverAudioWithoutVideo(req)) return;
    final act = _stallWatchdog.evaluate(
      isBuffering: _isBuffering, isPlaying: _isPlaying, isInitialized: _isInitialized,
      hasRenderedFirstFrame: _hasRenderedFirstFrame, isResolving: _resolvingSource,
      isRecovering: _recoveringPlayback, isSeeking: _isUserSeeking || _isScrubbingSlider, position: _position,
    );
    if (act == StallRecoveryAction.none) return;
    _recoveringPlayback = true;
    unawaited(PlayerTrackController.tryStallRecovery(
      watchdog: _stallWatchdog, action: act, episodeRequest: req,
      currentTrack: _currentTrack, m3u8Tracks: _m3u8Tracks, failedTrackUrls: _failedTrackUrls,
      episodes: _episodes, currentEpIndex: _currentEpIndex, currentBackupIndex: _currentBackupIndex,
      resolvedPlayUrl: _resolvedPlayUrl, position: _position, pendingResumePosition: _pendingResumePosition,
      isCurrentEpisode: _isCurrentEpisode,
      openAlternateTrack: (t, r) => _openAlternateTrack(t, r, skipProbe: true),
      initPlayer: _initPlayerPreservingTracks, onBackupIndexChanged: (i) => _currentBackupIndex = i,
      showOsd: (text, icon) => _showOsd(text: text, icon: icon),
    ).catchError((_) => false).then((recovered) {
      if (!recovered && act == StallRecoveryAction.hardStallFailover && !_hasRenderedFirstFrame && mounted && _isCurrentEpisode(req)) {
        final activelyPlaying = _player.state.playing && (_player.state.width ?? 0) > 0 && _player.state.position > Duration.zero;
        final timeoutMsg = PlayerStallWatchdog.isLocalTorrentStreamUrl(_resolvedPlayUrl ?? '') ? '磁力做种连接较慢或超时，请重试或切换其他资源' : '起播超时，请切换线路或重试';
        _mutateState(() { _isBuffering = false; _isInitialized = true; _hasRenderedFirstFrame = true; if (!activelyPlaying) _playbackError ??= timeoutMsg; }); _syncAutoPipPolicy();
      }
    }).whenComplete(() => _recoveringPlayback = false));
  }

  String _normalizeFileTarget(String cleanUrl) {
    final t = cleanUrl.trim();
    if (t.startsWith('file://') && Platform.isWindows) return Uri.tryParse(t)?.toFilePath(windows: true) ?? t.replaceFirst(RegExp(r'^file://+'), '');
    return PlayerTrackController.normalizeFileTarget(t);
  }

  Future<int?> _lookupSavedResumeSeconds(String targetUrl, String openTarget, Duration? inheritPosition) async {
    try {
      if (inheritPosition != null && inheritPosition > Duration.zero) return inheritPosition.inSeconds;
      if (_currentEpIndex == widget.initialEpisodeIndex && widget.initialPosition != null && widget.initialPosition! > Duration.zero) return widget.initialPosition!.inSeconds;
      final epTitle = _episodes != null && _currentEpIndex < _episodes!.length ? _episodes![_currentEpIndex]['title'] : null;
      var saved = await AppDatabase.instance.getPlaybackProgress(targetUrl, detailUrl: widget.detailUrl, episodeTitle: epTitle);
      if ((saved == null || saved <= 3) && openTarget != targetUrl) {
        saved = await AppDatabase.instance.getPlaybackProgress(openTarget, detailUrl: widget.detailUrl, episodeTitle: epTitle);
      }
      return saved;
    } catch (_) { return null; }
  }

  void _setupResumeGuard(int? savedProgress) {
    _firstShortDurationAt = _resumePendingStartedAt = null;
    _isSeekingResume = _hasAppliedResume = false;
    final hasResume = savedProgress != null && savedProgress > 3;
    _pendingResumePosition = hasResume ? Duration(seconds: savedProgress) : null;
    _initialResumeTarget = _pendingResumePosition; _isResumePending = hasResume;
  }

  String _danmakuEpisodeKeyFor(int epIndex, [String? s, String? e]) {
    final pair = (s != null && e != null) ? (s, e) : _extractSeriesAndEpisodeAt(epIndex);
    return DanmakuSessionCoordinator.buildEpisodeKey(detailUrl: widget.detailUrl, seriesTitle: pair.$1, episodeIndex: epIndex, episodeTitle: pair.$2);
  }

  String _currentDanmakuEpisodeKey([String? s, String? e]) => _danmakuEpisodeKeyFor(_currentEpIndex, s, e);

  Future<void> _loadDanmaku() async {
    final (effectiveSeries, effectiveEp) = _extractEffectiveSeriesAndEpisode();
    final epKey = _currentDanmakuEpisodeKey(effectiveSeries, effectiveEp);
    try {
      final matchResult = await _danmakuCoordinator.loadEpisodeDanmakuIfNeeded(
        episodeKey: epKey, readCurrentEpisodeKey: () => mounted ? _currentDanmakuEpisodeKey() : '',
        loader: () => DanmakuPluginProvider.instance.loadDanmaku(
          videoUrl: _resolvedPlayUrl ?? _currentTrack?.url ?? _effectiveVideoUrl,
          seriesTitle: effectiveSeries, episodeTitle: effectiveEp, extra: widget.detailExtra,
        ),
      );
      if (mounted && matchResult != null && matchResult.items.isNotEmpty) {
        _mutateState(() { _danmakuList = matchResult.items; _danmakuSourceLabel = matchResult.sourceLabel; });
        _syncClockForDanmaku();
      }
    } catch (e) { debugPrint('[PlayerPage] 自动匹配弹幕异常: $e'); }
  }

  Future<void> _switchTrack(M3u8Track track) async {
    final prevRequest = _episodeRequest;
    if (prevRequest == null || PlayerTrackQualityEnricher.isSameTrackUrl(track, _currentTrack)) return;
    if (!prevRequest.isCompleted) prevRequest.complete();
    final nextRequest = _episodeRequest = Completer<void>();
    await _player.pause().catchError((_) {});
    _manualQualityLocked = true;
    unawaited(PlayerQualityMemory.instance.rememberUserSelectedQuality(track, ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl));
    final badge = M3u8QualityService.isGenericRouteLabel(track.label) ? M3u8QualityService.resolveDisplayBadgeLabel(trackLabel: track.label, trackUrl: track.url) : M3u8QualityService.sanitizeRouteLabel(track.label);
    _showOsd(text: '正在切换至: $badge...', icon: Icons.high_quality);
    final ok = await _openAlternateTrack(track, nextRequest);
    if (_isCurrentEpisode(nextRequest)) _showOsd(text: ok ? '已切换至: $badge' : '该线路已失效，已保留原线路', icon: ok ? Icons.high_quality : Icons.warning_amber);
  }

  Future<bool> _openAlternateTrack(M3u8Track track, Completer<void> request, {bool skipProbe = false}) async {
    _mutateState(() { _resolvingSource = true; _isBuffering = true; _playbackError = null; });
    final resolvedList = await _resolveTrack(track, request);
    if (!_isCurrentEpisode(request)) return false;
    final firstResolved = resolvedList.isNotEmpty ? resolvedList.first : null;
    final bypassProbe = skipProbe || (firstResolved != null && ((firstResolved.audioUrl?.isNotEmpty ?? false) || VideoFastLoaderService.hasSensitiveAuthToken(firstResolved.url)));
    final probeOk = firstResolved != null &&
        (bypassProbe || await MultiLineRacingEngine.instance.probePlayableStream(firstResolved.url, firstResolved.headers));
    if (!_isCurrentEpisode(request)) return false;
    if (!probeOk) {
      _failedTrackUrls.add(track.url);
      if (resolvedList.isNotEmpty) _failedTrackUrls.add(resolvedList.first.url);
      _mutateState(() { _resolvingSource = false; _isBuffering = false; _m3u8Tracks = PlayerTrackQualityEnricher.pruneFailedTrack(_m3u8Tracks, track); });
      return false;
    }

    final merged = PlayerTrackQualityEnricher.mergePreservedTracksAfterSwitch(
      preservedTracks: _m3u8Tracks, switchedFrom: track, resolvedBatch: resolvedList, failedTrackUrls: _failedTrackUrls,
    );
    final chosen = merged.currentTrack ?? resolvedList.first;
    final curPos = _position;
    _currentHeaders = chosen.headers;
    _resolvedPlayUrl = chosen.url;
    _resetStreamLoadState(clearInit: false);
    _mutateState(() {
      _m3u8Tracks = merged.tracks; _currentTrack = chosen; _hasRenderedFirstFrame = false; _isBuffering = true;
      if (curPos > Duration.zero) { _pendingResumePosition = curPos; _isResumePending = true; _hasAppliedResume = false; }
    });
    _rememberCurrentEpisodeTracks();
    final ok = await _configureAndOpenMedia(chosen.url, chosen.headers, curPos > Duration.zero ? curPos : null, request, audioUrl: chosen.audioUrl);
    if (ok && mounted) _checkFirstFrameRendered();
    return ok;
  }

  Future<void> _initPlayerPreservingTracks(String targetUrl, {Duration? inheritPosition}) =>
      _initPlayer(targetUrl, inheritPosition: inheritPosition, preserveExistingTracks: true);

  void _resetEpisodeRecoveryState() {
    final restoreHw = _recoveryTracker.hasTriedSwDecode;
    _recoveryTracker.reset();
    _triedVideoTrackIds.clear();
    if (restoreHw) unawaited(setPlayerHardwareDecodeEnabled(_player, enabled: true));
  }

  Future<bool> _trySelfHealWithFreshLazyUrl() {
    if (!_recoveryTracker.canRetryLazyRefresh() || widget.ruleTitle == null) return Future.value(false);
    _recoveryTracker.markLazyRefreshAttempted();
    final safePos = _progressGuard.effectiveResumePosition(currentPosition: _position, pendingResumePosition: _pendingResumePosition) ?? _position;
    return PlayerTrackController.trySelfHealWithFreshLazyUrl(
      hasRetriedLazyResolve: false, ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl, pageParams: widget.detailExtra, episodes: _episodes, currentEpIndex: _currentEpIndex,
      defaultVideoUrl: _effectiveVideoUrl, currentTrack: _currentTrack, m3u8Tracks: _m3u8Tracks, episodeRequest: _episodeRequest, position: safePos,
      pendingResumePosition: _pendingResumePosition, isMounted: mounted, initPlayer: _initPlayerPreservingTracks, showOsd: (text, icon) => _showOsd(text: text, icon: icon),
      isCurrentEpisode: _isCurrentEpisode, failedPlayUrl: _resolvedPlayUrl,
    );
  }

  Future<bool> _tryFailoverToBackup() => PlayerTrackController.tryFailoverToBackup(
        episodeRequest: _episodeRequest, currentTrack: _currentTrack, m3u8Tracks: _m3u8Tracks, failedTrackUrls: _failedTrackUrls, episodes: _episodes,
        currentEpIndex: _currentEpIndex, currentBackupIndex: _currentBackupIndex, resolvedPlayUrl: _resolvedPlayUrl, pendingResumePosition: _pendingResumePosition,
        position: _progressGuard.effectiveResumePosition(currentPosition: _position, pendingResumePosition: _pendingResumePosition) ?? _position,
        isCurrentEpisode: _isCurrentEpisode, openAlternateTrack: (track, req) => _openAlternateTrack(track, req, skipProbe: true),
        initPlayer: _initPlayerPreservingTracks, onBackupIndexChanged: (nextIdx) => _currentBackupIndex = nextIdx, showOsd: (text, icon) => _showOsd(text: text, icon: icon),
      );

  String _formatPlaybackError(String rawErr, String? playUrl) => PlayerTrackController.formatPlaybackError(rawErr, playUrl);

  void _retryCurrentEpisode() async {
    final curRaw = (_episodes != null && _currentEpIndex < _episodes!.length) ? (_episodes![_currentEpIndex]['url'] ?? _effectiveVideoUrl) : _effectiveVideoUrl;
    clearHikerMediaActionCache();
    EpisodePreloaderService.instance.invalidate(ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl, episodeIndex: _currentEpIndex, rawUrl: curRaw);
    PlayerQualityMemory.instance.invalidateEpisodeTracks(ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl, rawPlayUrl: curRaw, episodeIndex: _currentEpIndex);
    _resetEpisodeRecoveryState(); _currentBackupIndex = 0; _failedTrackUrls.clear();
    _resetStreamLoadState(clearInit: false);
    if (await _trySelfHealWithFreshLazyUrl()) return;
    _initPlayer(curRaw, inheritPosition: _position > Duration.zero ? _position : _pendingResumePosition);
  }
}
