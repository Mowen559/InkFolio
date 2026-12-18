part of '../player_page.dart';

/// 播放器流媒体初始化、轨道解析、弹幕装载、防盗链短效缓存清理自愈与备用源故障转移切片
extension _PlayerSourceHealPart on _PlayerPageState {
  Future<List<M3u8Track>> _resolveTrack(M3u8Track track, Completer<void> request, [Future<void>? cancelled, bool Function(Completer<void> req)? isValidRequest]) =>
      PlayerTrackController.resolveSingleTrack(
        track: track, request: request, ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl,
        pageParams: DslEpisodePlayResolver.withEpisodeParams(widget.detailExtra, _episodes, _currentEpIndex), currentEpIndex: _currentEpIndex, isCurrentEpisode: isValidRequest ?? _isCurrentEpisode,
        onSubtitlesFound: (subs) => _pendingRuleSubtitles = [..._pendingRuleSubtitles, ...subs],
        cancelled: cancelled,
      );

  Future<bool> _configureAndOpenMedia(String mediaUrl, Map<String, String> headers, Duration? startOffset, Completer<void> request, {bool forceProxy = false, String? audioUrl}) async {
    final mpd = await DashMpdResolver.unwrapForPlayback(mediaUrl, existingAudioUrl: audioUrl ?? _currentTrack?.audioUrl, headers: headers);
    if (!_isCurrentEpisode(request) || mpd.blocked) return false;
    final prepared = await PlayerRecoveryCoordinator.prepareMediaTarget(mpd.videoUrl, headers: headers, ruleTitle: widget.ruleTitle, forceProxy: forceProxy);
    if (DslEpisodePlayResolver.isOpaqueNetdiskToken(prepared.url)) return false;
    final preparedAudio = await PlayerRecoveryCoordinator.prepareExternalAudioTarget(mpd.audioUrl, headers: headers, ruleTitle: widget.ruleTitle);
    if (!_isCurrentEpisode(request)) return false;
    _resolvedPlayUrl = prepared.url;
    if (!prepared.proxied) _currentHeaders = prepared.headers;
    if (_player.state.playlist.medias.isNotEmpty) await _player.stop().catchError((_) {});
    await configurePlayerExternalAudio(_player, audioUrl: null);
    if (!_isCurrentEpisode(request)) return false;
    final isP2p = PlayerStallWatchdog.isLocalTorrentStreamUrl(prepared.url) || MagnetStreamingManager.isMagnetOrThunder(mediaUrl);
    final isCloud = PlayerRecoveryCoordinator.needsCloudProxyForUrl(mpd.videoUrl);
    _stallWatchdog.setStreamMode(isP2pStream: isP2p, isCloudStream: isCloud, isLiveStream: PlayerStallWatchdog.isLikelyLiveUrl(mpd.videoUrl));
    debugPrint('[PlayerPage] 打开媒体流: proxied=${prepared.proxied}, cloud=$isCloud, host=${Uri.tryParse(mpd.videoUrl)?.host ?? ''}');
    try { await _controller.platform.future.timeout(const Duration(seconds: 2)); } catch (_) {}
    if (!_isCurrentEpisode(request)) return false;
    final isLocalTarget = !prepared.url.startsWith('http://') && !prepared.url.startsWith('https://');
    if (!isLocalTarget && !_stallWatchdog.isLiveStream && !isCloud && M3u8QualityService.instance.isM3u8(mpd.videoUrl)) {
      final prewarmHeaders = headers.isNotEmpty ? headers : _currentHeaders;
      unawaited(VideoFastLoaderService.instance.prewarmM3u8Segments(mpd.videoUrl, headers: prewarmHeaders.isNotEmpty ? prewarmHeaders : null, cancelled: request.future));
    }
    await configurePlayerDirectAndUa(_player, userAgent: headers['User-Agent'] ?? headers['user-agent'] ?? prepared.headers['User-Agent'], targetUrl: prepared.url, playbackRate: _playbackRate, networkTimeoutSeconds: isP2p ? 90 : (prepared.proxied ? 45 : 15), isLocalFile: isLocalTarget, isLiveStream: _stallWatchdog.isLiveStream, isCancelled: () => _isPageDisposed || !mounted);
    await configurePlayerExternalAudio(_player, audioUrl: preparedAudio);
    await _applyPlaybackRate();
    if (startOffset != null && startOffset.inSeconds > 3 && !_stallWatchdog.isLiveStream && !_isResumePending) _setupResumeGuard(startOffset.inSeconds);
    if (_isPageDisposed || isPlayerDisposed(_player) || !_isCurrentEpisode(request)) return false;
    try { await _player.open(Media(prepared.url, httpHeaders: prepared.headers.isNotEmpty ? prepared.headers : null, start: startOffset)); } catch (_) { return false; }
    if (_isPageDisposed || isPlayerDisposed(_player) || !_isCurrentEpisode(request)) { unawaited(_player.stop().catchError((_) {})); return false; }
    _mutateState(() => _resolvingSource = false); _syncAutoPipPolicy();
    if (_pendingRuleSubtitles.isNotEmpty) unawaited(_avTrackController.mountRuleSubtitles(_pendingRuleSubtitles));
    if (!_isCurrentEpisode(request)) return false;
    if (_duration > Duration.zero) _checkAndApplyResumeIfReady();
    return true;
  }

  Future<void> _initPlayer(String targetUrl, {Duration? inheritPosition, bool preserveExistingTracks = false}) async {
    final preTracks = preserveExistingTracks ? List<M3u8Track>.of(_m3u8Tracks) : const <M3u8Track>[];
    final preTrack = preserveExistingTracks ? _currentTrack : null;
    if (!(_episodeRequest?.isCompleted ?? true)) _episodeRequest?.complete();
    _qualitySwitchEpoch++;
    if (!(_qualityPrepareRequest?.isCompleted ?? true)) _qualityPrepareRequest?.complete();
    final request = _episodeRequest = Completer<void>();
    _resolvingSource = true; _recoveringPlayback = false; _preloadedNextForCurrent = false;
    _stallWatchdog.resetForNewEpisode();
    _stallCheckTimer?.cancel();
    _stallCheckTimer = Timer.periodic(const Duration(seconds: 2), (_) => _evaluateStallWatchdog());
    _resolvedPlayUrl = null; _isSeekingResume = false;
    if (!preserveExistingTracks) { _manualQualityLocked = false; _stallDowngradedThisEpisode = false; _resetEpisodeRecoveryState(); }
    if (!mounted) return;
    _resetStreamLoadState(); _clock.updateBuffer(Duration.zero, controlsVisible: _showControls, force: true); _attachPlayerListeners();

    final trimmedTarget = targetUrl.trim();
    if (MagnetStreamingManager.isMagnetOrThunder(trimmedTarget)) {
      if (_player.state.playlist.medias.isNotEmpty) await _player.stop().catchError((_) {});
      if (_isCurrentEpisode(request)) _handleMagnetTarget(trimmedTarget, request, inheritPosition);
      return;
    }
    if (DiscPlaybackResolver.isDiscTarget(trimmedTarget)) {
      unawaited(_handleDiscTarget(trimmedTarget, request, inheritPosition));
      return;
    }

    final isInitialLive = PlayerStallWatchdog.isLikelyLiveUrl(trimmedTarget) || PlayerStallWatchdog.isLikelyLiveUrl(_effectiveVideoUrl);
    final resumeFuture = isInitialLive ? Future<int?>.value(null) : _lookupSavedResumeSeconds(trimmedTarget, trimmedTarget, inheritPosition);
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

    var savedProgress = await resumeFuture.timeout(const Duration(milliseconds: 90), onTimeout: () => null);
    final isResolvedLive = isInitialLive || PlayerStallWatchdog.isLikelyLiveUrl(openTarget);
    if (isResolvedLive) {
      savedProgress = null;
      _clearResumeGuard();
    } else if (savedProgress == null) {
      unawaited(resumeFuture.then((lateVal) {
        if (_isCurrentEpisode(request) && !_isEffectiveLivePlayback && _position.inSeconds <= 5 && !_isUserSeeking && lateVal != null && lateVal > 3 && !_hasAppliedResume && _pendingResumePosition == null) {
          _setupResumeGuard(lateVal); _checkAndApplyResumeIfReady();
        }
      }).catchError((_) {}));
    } else if (savedProgress <= 3 && openTarget != trimmedTarget) {
      savedProgress = await _lookupSavedResumeSeconds(trimmedTarget, openTarget, inheritPosition).timeout(const Duration(milliseconds: 50), onTimeout: () => null);
    }
    if (!_isCurrentEpisode(request)) return;

    if (!isResolvedLive) _setupResumeGuard(savedProgress);
    final startOffset = (!isResolvedLive && _pendingResumePosition != null && _pendingResumePosition!.inSeconds > 3) ? _pendingResumePosition : null;
    if (!await _configureAndOpenMedia(openTarget, _currentHeaders, startOffset, request)) return;
    if (mounted) {
      _mutateState(() => _isInitialized = true); _checkFirstFrameRendered(); _startHideTimer();
    }
    unawaited(_postOpenAnalyzeAndEnrich(openTarget, request, preserveExistingTracks: preserveExistingTracks));
  }

  void _resetStreamLoadState({bool clearInit = true}) {
    _lastPositionAdvanceAt = null; _recoveryTracker.resetAudioOnlyHealth();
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

  Future<void> _handleDiscTarget(String target, Completer<void> req, Duration? inheritPosition) async {
    final res = await DiscPlaybackResolver.openAsPlaylist(target, headers: _currentHeaders);
    if (!_isCurrentEpisode(req)) return;
    if (res == null) { _mutateState(() { _resolvingSource = false; _isBuffering = false; _playbackError = '未能解析盘片标题'; }); return; }
    _mutateState(() { _episodesOverride = res.episodes; _currentEpIndex = 0; });
    unawaited(_initPlayer(res.primaryUrl, inheritPosition: inheritPosition));
  }

  void _handleMagnetTarget(String trimmedTarget, Completer<void> request, Duration? inheritPosition) {
    if (MagnetStreamingManager.instance.getSupportedDrivers().isEmpty) {
      _mutateState(() { _resolvingSource = false; _isBuffering = false; _playbackError = '当前运行环境暂无可用的磁力流媒体解析引擎。'; });
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isCurrentEpisode(request)) return;
      MagnetEpisodeSheet.show(context, magnetUrl: trimmedTarget, title: _effectiveTitle,
          onStreamReady: (s) { if (mounted) _initPlayer(s.streamUrl, inheritPosition: inheritPosition); });
    });
  }

  void _rememberCurrentEpisodeTracks([String? rawTarget]) {
    final raw = (rawTarget ?? _effectiveVideoUrl).trim();
    if (raw.isEmpty || _m3u8Tracks.isEmpty) return;
    PlayerQualityMemory.instance.rememberEpisodeTracks(ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl, rawPlayUrl: raw, tracks: _m3u8Tracks, activeTrack: _currentTrack, episodeIndex: _currentEpIndex);
  }
  Future<String?> _resolveInitialTrackUrl(String trimmedTarget, Completer<void> request) async {
    final preloaded = await EpisodePreloaderService.instance.waitOrPeekFresh(ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl, episodeIndex: _currentEpIndex, rawUrl: trimmedTarget);
    final prefQ = PlayerQualityMemory.instance.getCachedPreferredQuality(ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl) ?? await PlayerQualityMemory.instance.loadPreferredQuality(ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl);
    if (!_isCurrentEpisode(request)) return null;
    if (preloaded != null) {
      _failedTrackUrls.clear(); _m3u8Tracks = List<M3u8Track>.from(preloaded.candidateTracks);
      _currentTrack = PlayerQualityMemory.pickBestOrPreferredTrack(_m3u8Tracks, preferredQuality: prefQ); _currentHeaders = _currentTrack!.headers;
      if (preloaded.subtitles.isNotEmpty) _pendingRuleSubtitles = List<HikerSubtitleItem>.from(preloaded.subtitles);
      _rememberCurrentEpisodeTracks(trimmedTarget);
      return _currentTrack!.url;
    }
    final recalled = PlayerQualityMemory.instance.recallEpisodeTracks(ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl, rawPlayUrl: trimmedTarget, episodeIndex: _currentEpIndex);
    if (recalled != null && recalled.tracks.isNotEmpty) {
      final best = PlayerQualityMemory.pickBestOrPreferredTrack(recalled.tracks, preferredQuality: prefQ, failedUrls: _failedTrackUrls);
      final recallParams = DslEpisodePlayResolver.withEpisodeParams(widget.detailExtra, _episodes, _currentEpIndex);
      if (!needsHikerVideoResolution(best.url, pageParams: recallParams)) { _m3u8Tracks = recalled.tracks; _currentTrack = best; _currentHeaders = best.headers; return best.url; }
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
        _currentTrack = built.winnerTrack; _currentHeaders = built.headers; _m3u8Tracks = built.tracks;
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
    _currentTrack = null; _currentHeaders = {}; _m3u8Tracks = tracks;

    final resolvedResult = await PlayerTrackController.resolveFallbackTracksFastFirst(
      initialTracks: tracks, request: request, isCurrentEpisode: _isCurrentEpisode,
      resolveTrack: _resolveTrack, resolveTrackWithCancel: _resolveTrack, failedTrackUrls: _failedTrackUrls, pageParams: DslEpisodePlayResolver.withEpisodeParams(widget.detailExtra, _episodes, _currentEpIndex),
    );
    if (!_isCurrentEpisode(request) || resolvedResult == null) return null;
    _m3u8Tracks = resolvedResult.tracks; _currentTrack = resolvedResult.chosen; _currentHeaders = resolvedResult.chosen.headers;
    _rememberCurrentEpisodeTracks(trimmedTarget);
    return resolvedResult.chosen.url;
  }

  /// 在流已开始解码后异步分析 Master M3U8 子画质并探测其余线路，兼顾秒播与零抢带宽防卡顿
  Future<void> _postOpenAnalyzeAndEnrich(String openTarget, Completer<void> request, {required bool preserveExistingTracks}) async {
    final beforeTracks = _m3u8Tracks.length;
    final upgradedUrl = await _analyzeM3u8IfNeeded(openTarget, request);
    if (!_isCurrentEpisode(request)) return;
    final hasNewVariant = _m3u8Tracks.length > beforeTracks && _m3u8Tracks.length > 1;
    final hasExplicitPref = (PlayerQualityMemory.instance.getCachedPreferredQuality(ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl) ?? '').isNotEmpty;
    if (hasExplicitPref && !_hasRenderedFirstFrame && !_isPlaying && _position <= const Duration(seconds: 1) && hasNewVariant && !_manualQualityLocked && !_stallDowngradedThisEpisode && _currentTrack != null &&
        HikerActionParser.extractUrlAndHeaders(upgradedUrl).url.trim() != HikerActionParser.extractUrlAndHeaders(openTarget).url.trim()) {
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
        final prefQ = PlayerQualityMemory.instance.getCachedPreferredQuality(ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl);
        final merged = PlayerTrackQualityEnricher.mergeAnalyzedMasterTracks(
          existingTracks: _m3u8Tracks,
          sourceTrack: _currentTrack ?? M3u8Track(label: '自动画质', url: cleanUrl, bandwidth: 0, isDefault: true, headers: _currentHeaders),
          analyzedSubTracks: analyzed, fallbackHeaders: _currentHeaders, preferredQuality: (_manualQualityLocked || _stallDowngradedThisEpisode) ? null : prefQ,
        );
        _mutateState(() { _m3u8Tracks = merged.tracks; if (!_manualQualityLocked && !_stallDowngradedThisEpisode) _currentTrack = merged.selected; });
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
      preferredQuality: prefQ, manualQualityLocked: _manualQualityLocked || _stallDowngradedThisEpisode,
      resolveTrack: (t) => _resolveTrack(t, request), isCancelled: () => !_isCurrentEpisode(request),
    );
    if (outcome == null || !_isCurrentEpisode(request)) return;
    _mutateState(() => _m3u8Tracks = outcome.tracks);
    _rememberCurrentEpisodeTracks();
  }

  void _evaluateStallWatchdog() {
    final req = _episodeRequest;
    if (!mounted || req == null || _handedOffToPip || _resolvingSource || _recoveringPlayback || _isUserSeeking || _isScrubbingSlider || _playbackError != null) return;
    if (!_isEffectiveLivePlayback && _bufferPosition >= _position + const Duration(seconds: 3)) return;
    if (_maybeRecoverAudioWithoutVideo(req)) return;
    final act = _stallWatchdog.evaluate(
      isBuffering: _isBuffering, isPlaying: _isPlaying, isInitialized: _isInitialized,
      hasRenderedFirstFrame: _hasRenderedFirstFrame, isResolving: _resolvingSource,
      isRecovering: _recoveringPlayback, isSeeking: _isUserSeeking || _isScrubbingSlider, position: _position,
      isLiveStream: _stallWatchdog.isLiveStream || PlayerStallWatchdog.isConfirmedLiveUrl(_resolvedPlayUrl) || (_hasRenderedFirstFrame && _duration == Duration.zero && _position > Duration.zero),
    );
    if (act == StallRecoveryAction.none) return;
    _recoveringPlayback = true;
    final swPos = _progressGuard.effectiveResumePosition(currentPosition: _position, pendingResumePosition: _pendingResumePosition) ?? _position;
    unawaited(PlayerTrackController.tryStallRecovery(
      watchdog: _stallWatchdog, action: act, episodeRequest: req, currentTrack: _currentTrack, m3u8Tracks: _m3u8Tracks, failedTrackUrls: _failedTrackUrls,
      episodes: _episodes, currentEpIndex: _currentEpIndex, currentBackupIndex: _currentBackupIndex, resolvedPlayUrl: _resolvedPlayUrl,
      position: swPos, pendingResumePosition: _pendingResumePosition, isCurrentEpisode: _isCurrentEpisode,
      openAlternateTrack: (t, r) => _openAlternateTrack(t, r, skipProbe: true), initPlayer: _initPlayerPreservingTracks,
      onBackupIndexChanged: (i) => _currentBackupIndex = i, showOsd: (text, icon) => _showOsd(text: text, icon: icon),
      hasRenderedFirstFrame: _hasRenderedFirstFrame, recoveryTracker: _recoveryTracker,
      trySoftwareDecodeReopen: () => PlayerTrackController.reopenWithSoftwareDecode(
        player: _player, request: req, targetUrl: _currentTrack?.url ?? _resolvedPlayUrl, headers: _currentHeaders,
        resumePosition: swPos, isLivePlayback: _isEffectiveLivePlayback, isCurrentEpisode: _isCurrentEpisode,
        resetLoadState: () => _resetStreamLoadState(clearInit: false), openMedia: _configureAndOpenMedia, audioUrl: _currentTrack?.audioUrl,
      ),
    ).catchError((_) => false).then((recovered) {
      if (recovered && _isCurrentEpisode(req)) _stallDowngradedThisEpisode = true;
      if (!recovered && act == StallRecoveryAction.hardStallFailover && !_hasRenderedFirstFrame && mounted && _isCurrentEpisode(req)) {
        final activelyPlaying = _player.state.playing && (_player.state.width ?? 0) > 0 && _player.state.position > Duration.zero;
        final timeoutMsg = PlayerStallWatchdog.isLocalTorrentStreamUrl(_resolvedPlayUrl ?? '') ? '磁力做种连接较慢或超时，请重试或切换其他资源' : '起播超时，请切换线路或重试';
        _mutateState(() { _isBuffering = false; _isInitialized = true; _hasRenderedFirstFrame = true; if (!activelyPlaying) _playbackError ??= timeoutMsg; }); _syncAutoPipPolicy();
      }
    }).whenComplete(() => _recoveringPlayback = false));
  }

  String _normalizeFileTarget(String cleanUrl) {
    final t = cleanUrl.trim();
    return (t.startsWith('file://') && Platform.isWindows) ? (Uri.tryParse(t)?.toFilePath(windows: true) ?? t.replaceFirst(RegExp(r'^file://+'), '')) : PlayerTrackController.normalizeFileTarget(t);
  }

  Future<int?> _lookupSavedResumeSeconds(String targetUrl, String openTarget, Duration? inheritPosition) async {
    try {
      if (inheritPosition != null && inheritPosition > Duration.zero) return inheritPosition.inSeconds;
      if (_currentEpIndex == widget.initialEpisodeIndex && widget.initialPosition != null && widget.initialPosition! > Duration.zero) return widget.initialPosition!.inSeconds;
      final epTitle = _episodes != null && _currentEpIndex < _episodes!.length ? _episodes![_currentEpIndex]['title'] : null;
      final series = _displaySeriesTitle;
      var saved = await AppDatabase.instance.getPlaybackProgress(targetUrl, detailUrl: widget.detailUrl, episodeTitle: epTitle, seriesTitle: series);
      if ((saved == null || saved <= 3) && openTarget != targetUrl) {
        saved = await AppDatabase.instance.getPlaybackProgress(openTarget, detailUrl: widget.detailUrl, episodeTitle: epTitle, seriesTitle: series);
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
      final rawTarget = _effectiveVideoUrl.trim().startsWith('{') ? _effectiveVideoUrl : (_resolvedPlayUrl ?? _currentTrack?.url ?? _effectiveVideoUrl);
      final matchResult = await _danmakuCoordinator.loadEpisodeDanmakuIfNeeded(
        episodeKey: epKey, readCurrentEpisodeKey: () => mounted ? _currentDanmakuEpisodeKey() : '',
        loader: () => DanmakuPluginProvider.instance.loadDanmaku(
          videoUrl: rawTarget, seriesTitle: effectiveSeries, episodeTitle: effectiveEp, extra: widget.detailExtra,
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
    _stallWatchdog.resetRecoveryExhausted();
    _manualQualityLocked = true;
    unawaited(PlayerQualityMemory.instance.rememberUserSelectedQuality(track, ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl));
    final badge = M3u8QualityService.isGenericRouteLabel(track.label)
        ? M3u8QualityService.resolveDisplayBadgeLabel(trackLabel: track.label, trackUrl: track.url)
        : M3u8QualityService.sanitizeRouteLabel(track.label);
    if (await PlayerQualitySwitchCoordinator.tryNativeTrackSwitch(player: _player, target: track, currentTrack: _currentTrack)) {
      _mutateState(() => _currentTrack = track);
      _showOsd(text: '已无缝切换至: $badge', icon: Icons.high_quality);
      return;
    }
    final epoch = ++_qualitySwitchEpoch;
    if (!(_qualityPrepareRequest?.isCompleted ?? true)) _qualityPrepareRequest?.complete();
    final prepReq = _qualityPrepareRequest = Completer<void>();
    _showOsd(text: '正在准备画质: $badge...', icon: Icons.high_quality);
    final prep = await PlayerQualitySwitchCoordinator.prepareCrossSourceInBackground(
      track: track, prepareRequest: prepReq, existingTracks: _m3u8Tracks, failedTrackUrls: _failedTrackUrls,
      ruleTitle: widget.ruleTitle, currentPlaybackIsLive: _isEffectiveLivePlayback,
      resolveTrack: (t, r) => _resolveTrack(t, r, r.future, (req) => mounted && !_handedOffToPip && identical(req, prepReq) && !req.isCompleted && epoch == _qualitySwitchEpoch),
    );
    if (!mounted || _handedOffToPip || epoch != _qualitySwitchEpoch) return;
    if (prep == null) {
      _failedTrackUrls.add(track.url);
      _mutateState(() => _m3u8Tracks = PlayerTrackQualityEnricher.pruneFailedTrack(_m3u8Tracks, track));
      _showOsd(text: '该线路已失效，已保留原线路', icon: Icons.warning_amber);
      return;
    }
    final prevTrack = _currentTrack;
    final prevUrl = prevTrack?.url ?? _resolvedPlayUrl;
    final prevHeaders = Map<String, String>.from(_currentHeaders);
    if (!(_episodeRequest?.isCompleted ?? true)) _episodeRequest?.complete();
    final nextReq = _episodeRequest = Completer<void>();
    final cutPos = prep.isLive ? null : (_position > Duration.zero ? _position : null);
    _currentHeaders = prep.chosen.headers; _resolvedPlayUrl = prep.chosen.url;
    _mutateState(() { _m3u8Tracks = prep.mergedTracks; _currentTrack = prep.chosen; _playbackError = null; _resolvingSource = true; _clearResumeGuard(); });
    _rememberCurrentEpisodeTracks();
    final ok = await _configureAndOpenMedia(prep.chosen.url, prep.chosen.headers, cutPos, nextReq, audioUrl: prep.audioUrl);
    if (!_isCurrentEpisode(nextReq)) return;
    if (ok) { _showOsd(text: '已切换至: $badge', icon: Icons.high_quality); return; }
    _failedTrackUrls.add(prep.chosen.url);
    final rollbackTracks = PlayerTrackQualityEnricher.pruneFailedTrack(_m3u8Tracks, prep.chosen);
    var restoredPrev = false;
    if (prevUrl != null && prevUrl.isNotEmpty && prevUrl != prep.chosen.url) {
      _currentHeaders = prevHeaders; _resolvedPlayUrl = prevUrl;
      _mutateState(() { _m3u8Tracks = rollbackTracks; _currentTrack = prevTrack; });
      restoredPrev = await _configureAndOpenMedia(prevUrl, prevHeaders, cutPos, nextReq, audioUrl: prevTrack?.audioUrl);
    }
    if (!mounted || !_isCurrentEpisode(nextReq)) return;
    if (!restoredPrev) _mutateState(() { _resolvingSource = false; _isBuffering = false; _playbackError = '切换线路失败，请重试或选择其他线路'; });
    _showOsd(text: restoredPrev ? '该线路已失效，已切回原线路' : '该线路已失效', icon: Icons.warning_amber);
  }
  Future<bool> _openAlternateTrack(M3u8Track track, Completer<void> request, {bool skipProbe = false}) async {
    _mutateState(() { _resolvingSource = true; _isBuffering = true; _playbackError = null; });
    final resolvedList = await _resolveTrack(track, request);
    if (!_isCurrentEpisode(request)) return false;
    final firstResolved = resolvedList.isNotEmpty ? resolvedList.first : null;
    final bypassProbe = skipProbe || (firstResolved != null && ((firstResolved.audioUrl?.isNotEmpty ?? false) || VideoFastLoaderService.hasSensitiveAuthToken(firstResolved.url)));
    final probeOk = firstResolved != null && (bypassProbe || await MultiLineRacingEngine.instance.probePlayableStream(firstResolved.url, firstResolved.headers));
    if (!_isCurrentEpisode(request)) return false;
    if (!probeOk) {
      _failedTrackUrls.add(track.url);
      if (resolvedList.isNotEmpty) _failedTrackUrls.add(resolvedList.first.url);
      _mutateState(() { _resolvingSource = false; _isBuffering = false; _m3u8Tracks = PlayerTrackQualityEnricher.pruneFailedTrack(_m3u8Tracks, track); });
      return false;
    }
    final merged = PlayerTrackQualityEnricher.mergePreservedTracksAfterSwitch(preservedTracks: _m3u8Tracks, switchedFrom: track, resolvedBatch: resolvedList, failedTrackUrls: _failedTrackUrls);
    final chosen = merged.currentTrack ?? resolvedList.first;
    final isLiveSwitch = _isEffectiveLivePlayback || PlayerStallWatchdog.isLikelyLiveUrl(chosen.url);
    final curPos = isLiveSwitch ? Duration.zero : (_progressGuard.effectiveResumePosition(currentPosition: _position, pendingResumePosition: _pendingResumePosition) ?? _position);
    _currentHeaders = chosen.headers; _resolvedPlayUrl = chosen.url;
    _pipRestoreGuard.disarm(clearSuppression: true);
    _resetStreamLoadState(clearInit: false);
    _mutateState(() {
      _m3u8Tracks = merged.tracks; _currentTrack = chosen; _hasRenderedFirstFrame = false; _isBuffering = true;
      if (isLiveSwitch) { _clearResumeGuard(); }
      else if (curPos > Duration.zero) { _pendingResumePosition = curPos; _isResumePending = true; _hasAppliedResume = false; }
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
    _recoveryTracker.reset(); _triedVideoTrackIds.clear();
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
        initPlayer: _initPlayerPreservingTracks, onBackupIndexChanged: (nextIdx) => _currentBackupIndex = nextIdx,
        showOsd: (text, icon) => _showOsd(text: text, icon: icon), ruleTitle: widget.ruleTitle,
      );
  String _formatPlaybackError(String rawErr, String? playUrl) => PlayerTrackController.formatPlaybackError(rawErr, playUrl);
  void _retryCurrentEpisode() async {
    _qualitySwitchEpoch++;
    if (!(_qualityPrepareRequest?.isCompleted ?? true)) _qualityPrepareRequest?.complete();
    if (!(_episodeRequest?.isCompleted ?? true)) _episodeRequest?.complete();
    final retryReq = _episodeRequest = Completer<void>();
    final curRaw = (_episodes != null && _currentEpIndex < _episodes!.length) ? (_episodes![_currentEpIndex]['url'] ?? _effectiveVideoUrl) : _effectiveVideoUrl;
    clearHikerMediaActionCache();
    EpisodePreloaderService.instance.invalidate(ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl, episodeIndex: _currentEpIndex, rawUrl: curRaw);
    PlayerQualityMemory.instance.invalidateEpisodeTracks(ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl, rawPlayUrl: curRaw, episodeIndex: _currentEpIndex);
    _resetEpisodeRecoveryState(); _currentBackupIndex = 0; _failedTrackUrls.clear(); _resetStreamLoadState(clearInit: false);
    if (await _trySelfHealWithFreshLazyUrl() || !_isCurrentEpisode(retryReq)) return;
    _initPlayer(curRaw, inheritPosition: _isEffectiveLivePlayback ? null : (_position > Duration.zero ? _position : _pendingResumePosition));
  }
}
