part of '../player_page.dart';

/// 播放器视频渲染舞台、内嵌控制桥接与全屏双向无损会话交接切片
extension _PlayerStagePart on _PlayerPageState {
  void _setDanmakuEnabled(bool enabled) {
    _mutateState(() => _danmakuEnabled = enabled);
    unawaited(AppSettings.instance.setDanmakuEnabled(enabled));
    _syncClockForDanmaku();
  }

  void _setDanmakuArea(double area) {
    final normalized = area.clamp(0.25, 1.0).toDouble();
    _mutateState(() => _danmakuArea = normalized);
    unawaited(AppSettings.instance.setDanmakuDisplayArea(normalized));
  }

  void _attachInlineBridge() {
    widget.inlineBridge?.attach(
      onSwitchEpisode: _handleExternalSwitchEpisode,
      onHandleBack: () => !_handleBackAction(),
      onPause: () => unawaited(_handleCoordinatorVideoPause()),
    );
  }

  bool get _ownsVideo => ActiveMediaCoordinator.instance.isSlotActive(_mediaSlotToken);

  void _claimVideoForUserPlayback() {
    if (_ownsVideo || _handedOffToPip) return;
    _mediaSlotToken = ActiveMediaCoordinator.instance.claimVideoSlot(
      player: _player, onPause: _handleCoordinatorVideoPause,
    );
    if (_episodeRequest?.isCompleted == true) _episodeRequest = Completer<void>();
  }

  Future<void> _handleCoordinatorVideoPause() async {
    _desiredPlayingBeforeBackground = false;
    _pipRestoreVerifyTimer?.cancel();
    if (!(_episodeRequest?.isCompleted ?? true)) _episodeRequest?.complete();
    if (mounted && !isPlayerDisposed(_player)) {
      await _player.pause().catchError((_) {});
    }
  }

  Widget _buildEmbeddedStage(BuildContext context) {
    if (_handedOffToPip) {
      return const ColoredBox(
        color: Colors.black,
        child: Center(
          child: Text('全屏播放中...', style: TextStyle(color: Colors.white54, fontSize: 12)),
        ),
      );
    }
    final media = MediaQuery.of(context);
    final isTv = DeviceProfile.isTv(context);
    return ColoredBox(
      color: Colors.black,
      child: LayoutBuilder(
        builder: (_, constraints) {
          final viewW = constraints.maxWidth.isFinite ? constraints.maxWidth : media.size.width;
          final viewH = constraints.maxHeight.isFinite ? constraints.maxHeight : viewW * 9 / 16;
          return _buildVideoStage(viewW, viewH, viewW < 560 || viewH < 340, isTv);
        },
      ),
    );
  }

  void _handleExternalSwitchEpisode(
    int index,
    String url, {
    List<Map<String, String>>? episodes,
    String? title,
    String? sourceUrl,
    Duration? initialPosition,
  }) {
    if (!mounted) return;
    _claimVideoForUserPlayback();
    if (index == _currentEpIndex && url.trim().isNotEmpty && url.trim() == _effectiveVideoUrl.trim()) {
      return;
    }
    _mutateState(() {
      if (episodes != null && episodes.isNotEmpty) _episodesOverride = episodes;
      if (title != null && title.isNotEmpty) _titleOverride = title;
      if (sourceUrl != null && sourceUrl.isNotEmpty) _sourceUrlOverride = sourceUrl;
      _videoUrlOverride = url;
    });
    final eps = _episodes;
    if (eps != null && index >= 0 && index < eps.length) {
      if (url.trim().isNotEmpty && (eps[index]['url'] ?? '') != url) {
        final updated = List<Map<String, String>>.from(eps);
        updated[index] = {...updated[index], 'url': url};
        _episodesOverride = updated;
      }
      _switchEpisode(index, initialPosition: initialPosition);
    } else {
      _currentBackupIndex = 0;
      _resetEpisodeRecoveryState();
      _initPlayer(url, inheritPosition: initialPosition);
    }
  }

  void _applyRestoredSession(VideoPipSession restored) {
    _currentEpIndex = restored.currentEpIndex;
    _episodesOverride = restored.episodes;
    _videoUrlOverride = restored.videoUrl;
    _sourceUrlOverride = restored.sourceUrl;
    _titleOverride = restored.title;
    _m3u8Tracks = List<M3u8Track>.from(restored.m3u8Tracks);
    _currentTrack = restored.currentTrack;
    _currentHeaders = Map<String, String>.from(restored.currentHeaders);
    _playbackRate = restored.playbackRate;
    _danmakuList = List<DanmakuItem>.from(restored.danmakuList);
    _danmakuCoordinator.syncRestoredEpisode(
      _currentDanmakuEpisodeKey(),
      hasDanmakuItems: _danmakuList.isNotEmpty,
    );
    _danmakuEnabled = restored.danmakuEnabled;
    _danmakuOpacity = restored.danmakuOpacity;
    _danmakuFontSize = restored.danmakuFontSize;
    _danmakuArea = restored.danmakuDisplayArea;
    _fitMode = restored.fitMode;
    _pinchZoom.reset();
    _volume = restored.volume;
    _resolvedPlayUrl = restored.resolvedPlayUrl;
    final livePos = _player.state.position;
    final anchorPos = livePos.inSeconds > 0 ? livePos : restored.lastPosition;
    _position = anchorPos;
    _bufferPosition = _player.state.buffer > Duration.zero ? _player.state.buffer : restored.bufferPosition;
    _duration = _player.state.duration;
    _clock.syncVisibleControls(currentPosition: _position, currentDuration: _duration, currentBuffer: _bufferPosition);
    _isPlaying = restored.wasPlaying || _player.state.playing;
    if (restored.isMediaOpened) {
      _isInitialized = true;
      _hasRenderedFirstFrame = _player.state.width != null && (_player.state.width ?? 0) > 0 || _position > Duration.zero;
    } else {
      _isInitialized = false;
      _hasRenderedFirstFrame = false;
    }
  }

  VideoPipSession _capturePipSession() => PlayerSessionHandoff.captureSession(
        player: _player,
        controller: _controller,
        videoUrl: _effectiveVideoUrl,
        sourceUrl: _resolveHistorySourceUrl().isNotEmpty ? _resolveHistorySourceUrl() : _effectiveSourceUrl,
        title: _displayFullTitle,
        seriesTitle: _displaySeriesTitle,
        ruleTitle: widget.ruleTitle,
        detailUrl: widget.detailUrl,
        detailInlineRule: widget.detailInlineRule,
        detailExtra: widget.detailExtra,
        episodes: _episodes,
        currentEpIndex: _currentEpIndex,
        m3u8Tracks: _m3u8Tracks,
        currentTrack: _currentTrack,
        currentHeaders: _currentHeaders,
        playbackRate: _playbackRate,
        danmakuList: _danmakuList,
        danmakuEnabled: _danmakuEnabled,
        danmakuOpacity: _danmakuOpacity,
        danmakuFontSize: _danmakuFontSize,
        danmakuDisplayArea: _danmakuArea,
        resolvedPlayUrl: _resolvedPlayUrl,
        fallbackPosition: _position,
        bufferPosition: _bufferPosition,
        isPlaying: _isPlaying,
        fitMode: _fitMode,
        volume: _volume,
        isMediaOpened: _isInitialized && !_resolvingSource && (_hasRenderedFirstFrame || _position > Duration.zero || _resolvedPlayUrl?.isNotEmpty == true || _player.state.playlist.medias.isNotEmpty),
      );

  Future<void> _expandEmbeddedToFullscreen() async {
    if (!mounted || _handedOffToPip || !PlayerLaunchGuard.canPushVideoPlayer()) return;
    _qualitySwitchEpoch++;
    if (!(_qualityPrepareRequest?.isCompleted ?? true)) _qualityPrepareRequest?.complete();
    if (!(_episodeRequest?.isCompleted ?? true)) _episodeRequest?.complete();
    _hideControlsTimer?.cancel();
    _pipRestoreVerifyTimer?.cancel();
    _stallCheckTimer?.cancel();
    _stallCheckTimer = null;
    _avTrackController.disposeSubscriptions();
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
    _listenersAttached = false;
    _mutateState(() => _handedOffToPip = true);

    final session = _capturePipSession();
    final returned = await PlayerSessionHandoff.pushFullscreenPlayer(context, session);
    if (!mounted) return;

    if (returned == null) {
      if (VideoPipManager.instance.session != null) {
        widget.onEmbeddedClose?.call();
        return;
      }
      _mediaSlotToken = ActiveMediaCoordinator.instance.claimVideoSlot(
        player: _player, onPause: _handleCoordinatorVideoPause,
        isHandoff: false,
      );
      _mutateState(() {
        _handedOffToPip = false;
        _isFullscreen = false;
        _isPlaying = false;
      });
      _avTrackController.attach(_player, () => _mutateState(() {}));
      _attachPlayerListeners();
      unawaited(_handleCoordinatorVideoPause());
      return;
    }

    _mediaSlotToken = ActiveMediaCoordinator.instance.claimVideoSlot(
      player: _player, onPause: _handleCoordinatorVideoPause,
      isHandoff: true,
    );
    _handedOffToPip = false;
    _mutateState(() {
      _applyRestoredSession(returned);
      _isFullscreen = false;
      if (returned.isMediaOpened) {
        _resolvingSource = false;
        _playbackError = null;
      }
    });
    _avTrackController.attach(_player, () => _mutateState(() {}));
    if (returned.isMediaOpened) {
      _episodeRequest = Completer<void>();
      _stallCheckTimer ??= Timer.periodic(const Duration(seconds: 2), (_) => _evaluateStallWatchdog());
      _pipRestoreGuard.arm(_position, wasPlaying: returned.wasPlaying);
      _attachPlayerListeners();
      _schedulePipContinuityCheck(wasPlaying: returned.wasPlaying);
    } else {
      _initPlayer(_effectiveVideoUrl, inheritPosition: returned.lastPosition > Duration.zero ? returned.lastPosition : null);
    }
    _registerPlayerAgentHandle();
    _startHideTimer();
    widget.onEpisodeChanged?.call(_currentEpIndex);
  }

  Future<void> _popReturningFullscreenSession() async {
    if (!mounted) return;
    _handedOffToPip = true;
    _syncAutoPipPolicy();
    final session = _capturePipSession();
    DeviceProfile.playerFullscreenNotifier.value = false;
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      _iosLandscapeFallbackTimer?.cancel();
      _iosNativeRotationBlocked = false;
      try {
        if (mounted) SystemUiStyleHelper.restoreFromContext(context);
        if (mounted) {
          await PlayerOrientationHelper.applyMobileOrientations(
            DeviceProfile.preferredOrientationsFor(DeviceProfile.getFormFactor(context)),
            fullscreen: false,
          ).timeout(const Duration(milliseconds: 500));
        }
      } catch (_) {}
    } else if (!kIsWeb && Platform.isWindows && _isFullscreen) {
      try {
        await _PlayerPageState._windowChannel.invokeMethod('setFullscreen', {'fullscreen': false});
      } catch (_) {}
    }
    if (mounted) {
      Navigator.of(context).pop(session);
    }
  }

  Widget _buildVideoStage(double viewWidth, double viewHeight, bool isSmallScreen, bool isTv) {
    return KeyboardListener(
      focusNode: _keyboardFocusNode,
      autofocus: !widget.embeddedMode,
      onKeyEvent: _handleRootKeyEvent,
      child: Listener(
        onPointerDown: _handlePointerDown,
        onPointerUp: _handlePointerUp,
        onPointerCancel: _handlePointerCancel,
        onPointerSignal: _handlePointerSignal,
        child: MouseRegion(
          cursor: (_isFullscreen && !_showControls && !_showEpisodeDrawer)
              ? SystemMouseCursors.none
              : SystemMouseCursors.basic,
          onHover: (event) {
            if (event.kind != PointerDeviceKind.mouse || _isLocked || _showEpisodeDrawer) return;
            if (!_showControls) {
              _clock.syncVisibleControls(currentPosition: _position, currentDuration: _duration, currentBuffer: _bufferPosition);
              _mutateState(() => _showControls = true);
            }
            _startHideTimer();
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            key: const ValueKey('hiker-video-surface'),
            onTap: _toggleControls,
            onDoubleTapDown: (d) => _doubleTapDetails = d,
            onDoubleTap: () => _handleDoubleTap(viewWidth),
            onLongPressStart: _handleLongPressStart,
            onLongPressEnd: _handleLongPressEnd,
            onLongPressCancel: _handleLongPressCancel,
            onScaleStart: (d) => _handleScaleStart(d, viewWidth, viewHeight),
            onScaleUpdate: (d) => _handleScaleUpdate(d, viewWidth, viewHeight),
            onScaleEnd: (d) => _handleScaleEnd(d, viewWidth, viewHeight),
            child: Stack(
              fit: StackFit.expand,
              children: [
                _buildSeekThumbnailWorker(),
                Positioned.fill(
                  child: _handedOffToPip
                      ? const ColoredBox(color: Colors.black)
                      : ClipRect(
                          child: Transform(
                            alignment: Alignment.center,
                            transform: PlayerVideoFitHelper.buildTransformMatrix(_pinchZoom.scale, _pinchZoom.pan),
                            child: RepaintBoundary(
                              child: Video(
                                controller: _controller, width: viewWidth, height: viewHeight,
                                fit: _fitMode, alignment: Alignment.center, fill: Colors.black,
                                controls: NoVideoControls, pauseUponEnteringBackgroundMode: false,
                                subtitleViewConfiguration: _avTrackController.buildSubtitleViewConfig(),
                              ),
                            ),
                          ),
                        ),
                ),
                IgnorePointer(
                  ignoring: _hasRenderedFirstFrame || _playbackError != null,
                  child: AnimatedOpacity(
                    opacity: (_hasRenderedFirstFrame || _playbackError != null) ? 0.0 : 1.0,
                    duration: const Duration(milliseconds: 280),
                    curve: Curves.easeOut,
                    child: _buildLoadingStage(),
                  ),
                ),
                DanmakuView(
                  danmakuList: _danmakuList,
                  positionListenable: _clock.position,
                  enabled: _isDanmakuRenderReady,
                  opacity: _danmakuOpacity,
                  fontSize: _danmakuFontSize,
                  displayArea: _danmakuArea,
                  playbackRate: _playbackRate,
                  topSafeInset: (_showControls && !_isLocked && !_inSystemPip)
                      ? (isSmallScreen ? 52.0 : 62.0)
                      : 0.0,
                  bottomSafeInset: (_showControls && !_isLocked && !_inSystemPip)
                      ? (isSmallScreen ? 76.0 : 96.0)
                      : 0.0,
                ),
                IgnorePointer(
                  child: Container(
                    color: (!kIsWeb && Platform.isAndroid)
                        ? Colors.transparent
                        : Colors.black.withOpacity((1.0 - _brightness) * 0.75),
                  ),
                ),
                ..._buildPlayerOverlayWidgets(viewWidth, viewHeight, isSmallScreen, isTv),
                if (_pinchZoom.isZoomed && !_isLocked && !_inSystemPip)
                  Positioned(
                    bottom: _showControls ? (isSmallScreen ? 86.0 : 104.0) : 24.0, left: 0, right: 0,
                    child: Center(child: PlayerZoomResetPill(scale: _pinchZoom.scale, onReset: _resetPinchZoom)),
                  ),
                _buildExternalSkipCountdownOverlay(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  bool get _isEffectiveLivePlayback =>
      _stallWatchdog.isLiveStream ||
      PlayerStallWatchdog.isLikelyLiveUrl(_resolvedPlayUrl ?? _effectiveVideoUrl) ||
      (_duration == Duration.zero &&
          (_hasRenderedFirstFrame ||
              (_isPlaying && (_player.state.width ?? 0) > 0 && (_player.state.height ?? 0) > 0)));

  Future<void> _handleLiveStreamEof() async {
    final request = _episodeRequest;
    if (_recoveringPlayback || request == null) return;
    _recoveringPlayback = true;
    _pipRestoreGuard.disarm();
    _clearResumeGuard();
    if (_clock.autoNextRemainingSeconds.value >= 0) {
      _clock.autoNextRemainingSeconds.value = -1;
    }
    try {
      final wasActive = _hasRenderedFirstFrame || _position.inSeconds >= 2;
      if (await _tryFailoverToBackup()) return;
      if (await _trySelfHealWithFreshLazyUrl()) return;
      if (wasActive && _isCurrentEpisode(request) && mounted) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!mounted || !_isCurrentEpisode(request)) return;
        final curRaw = (_episodes != null && _currentEpIndex < _episodes!.length)
            ? (_episodes![_currentEpIndex]['url'] ?? _effectiveVideoUrl)
            : _effectiveVideoUrl;
        unawaited(_initPlayer(curRaw));
        return;
      }
      if (mounted && _isCurrentEpisode(request)) {
        _mutateState(() {
          _isBuffering = false;
          _isInitialized = true;
          _playbackError = '直播信号中断，请重试或换台';
        });
        _syncAutoPipPolicy();
      }
    } finally {
      if (_isCurrentEpisode(request)) _recoveringPlayback = false;
    }
  }

  LanPlaybackHandoffPayload _buildCastHandoffPayload() => LanPlaybackHandoffPayload(
        title: _displayFullTitle,
        seriesTitle: _displaySeriesTitle,
        episodeTitle: _displayEpisodeSubtitle,
        videoUrl: _resolvedPlayUrl ?? _currentTrack?.url ?? _effectiveVideoUrl,
        sourceUrl: _resolveHistorySourceUrl(),
        detailUrl: widget.detailUrl ?? '',
        ruleTitle: widget.ruleTitle ?? '',
        positionSeconds: _position.inSeconds,
        durationSeconds: _duration.inSeconds,
        headers: _currentHeaders,
        episodes: _episodes ?? const [],
        episodeIndex: _currentEpIndex,
      );

  void _escalatePrematureEofToRecovery() {
    final req = _episodeRequest;
    if (_recoveringPlayback || req == null || !_isCurrentEpisode(req)) return;
    _recoveringPlayback = true;
    debugPrint('[PlayerPage] 流媒体早产 EOF 跳转耗尽，转入异常自愈恢复');
    unawaited(_runStreamErrorRecovery('Premature stream EOF', req).whenComplete(() {
      if (_isCurrentEpisode(req)) _recoveringPlayback = false;
    }));
  }

  Future<void> _runStreamErrorRecovery(String errText, Completer<void> request) async {
    _pipRestoreGuard.disarm(clearSuppression: true);
    final isLive = _isEffectiveLivePlayback;
    final resumePos = isLive
        ? null
        : _progressGuard.effectiveResumePosition(
            currentPosition: _position,
            pendingResumePosition: _pendingResumePosition,
          );
    final recovered = await PlayerTrackController.handlePlaybackError(
      errorText: errText,
      request: request,
      tracker: _recoveryTracker,
      resolvedPlayUrl: _resolvedPlayUrl,
      currentTrack: _currentTrack,
      m3u8Tracks: _m3u8Tracks,
      failedTrackUrls: _failedTrackUrls,
      episodes: _episodes,
      currentEpIndex: _currentEpIndex,
      currentBackupIndex: _currentBackupIndex,
      defaultVideoUrl: (_effectiveSourceUrl?.isNotEmpty == true) ? _effectiveSourceUrl! : _effectiveVideoUrl,
      isCurrentEpisode: _isCurrentEpisode,
      disableHwDecode: () => setPlayerHardwareDecodeEnabled(_player, enabled: false),
      reopenMedia: (url, {required bool forceProxy}) =>
          _configureAndOpenMedia(url, _currentHeaders, resumePos, request, forceProxy: forceProxy, audioUrl: _currentTrack?.audioUrl),
      markTrackFailed: (track) {
        _failedTrackUrls.add(track.url);
        _mutateState(() => _m3u8Tracks = PlayerTrackQualityEnricher.pruneFailedTrack(_m3u8Tracks, track));
      },
      tryFailoverToBackup: _tryFailoverToBackup,
      trySelfHealLazy: _trySelfHealWithFreshLazyUrl,
      trySniffAndReopen: (url, headers) async {
        _currentHeaders = headers;
        _currentTrack = M3u8Track(label: _currentTrack?.label ?? '嗅探直链', url: url, bandwidth: 0, isDefault: true, headers: headers);
        _m3u8Tracks = [_currentTrack!];
        return _configureAndOpenMedia(url, headers, resumePos, request);
      },
    );
    if (!recovered && _isCurrentEpisode(request)) {
      if (PlayerRecoveryCoordinator.shouldSuppressErrorForActivePlayback(
        errorText: errText,
        hasRenderedFirstFrame: _hasRenderedFirstFrame,
        isPlaying: _isPlaying || _player.state.playing,
        isBuffering: _isBuffering && _player.state.buffering,
        duration: _duration,
        lastPositionAdvanceAt: _lastPositionAdvanceAt,
        isLiveStream: _isEffectiveLivePlayback,
        videoWidth: _player.state.width,
        videoHeight: _player.state.height,
      )) {
        return;
      }
      if (await _tryTogetherRuleLocatorFallback(errText)) return;
      _mutateState(() {
        _isBuffering = false;
        _isInitialized = true;
        _hasRenderedFirstFrame = true;
        _playbackError = _formatPlaybackError(errText, _resolvedPlayUrl);
      });
      _syncAutoPipPolicy();
    }
  }
}
