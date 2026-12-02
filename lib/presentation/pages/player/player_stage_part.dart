part of '../player_page.dart';

/// 播放器视频渲染舞台、内嵌控制桥接与全屏双向无损会话交接切片
extension _PlayerStagePart on _PlayerPageState {
  void _setDanmakuEnabled(bool enabled) {
    _mutateState(() => _danmakuEnabled = enabled);
    unawaited(AppSettings.instance.setDanmakuEnabled(enabled));
    _syncClockForDanmaku();
  }

  void _attachInlineBridge() {
    widget.inlineBridge?.attach(
      onSwitchEpisode: _handleExternalSwitchEpisode,
      onHandleBack: () => !_handleBackAction(),
      onPause: () {
        if (mounted && _isPlaying) unawaited(_player.pause());
      },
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
    _fitMode = restored.fitMode;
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
        resolvedPlayUrl: _resolvedPlayUrl,
        fallbackPosition: _position,
        bufferPosition: _bufferPosition,
        isPlaying: _isPlaying,
        fitMode: _fitMode,
        volume: _volume,
        isMediaOpened: _isInitialized && !_resolvingSource && (_resolvedPlayUrl?.isNotEmpty == true || _player.state.playlist.medias.isNotEmpty),
      );

  Future<void> _expandEmbeddedToFullscreen() async {
    if (!mounted) return;
    _hideControlsTimer?.cancel();
    _pipRestoreVerifyTimer?.cancel();
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
    _listenersAttached = false;
    _handedOffToPip = true;

    final session = _capturePipSession();
    final returned = await PlayerSessionHandoff.pushFullscreenPlayer(context, session);
    if (!mounted) return;

    if (returned == null) {
      widget.onEmbeddedClose?.call();
      return;
    }

    _handedOffToPip = false;
    _mutateState(() {
      _applyRestoredSession(returned);
      _isFullscreen = false;
    });
    _avTrackController.attach(_player, () => _mutateState(() {}));
    if (returned.isMediaOpened) {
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
      try {
        if (mounted) SystemUiStyleHelper.restoreFromContext(context);
        if (mounted) await DeviceProfile.restoreDefaultOrientations(context).timeout(const Duration(milliseconds: 250));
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
            onVerticalDragStart: (d) => _handleVerticalDragStart(d, viewWidth),
            onVerticalDragUpdate: (d) => _handleVerticalDragUpdate(d, viewHeight),
            onVerticalDragEnd: _handleDragEnd,
            onHorizontalDragStart: (d) => _handleHorizontalDragStart(d, viewWidth),
            onHorizontalDragUpdate: (d) => _handleHorizontalDragUpdate(d, viewWidth),
            onHorizontalDragEnd: _handleDragEnd,
            child: Stack(
              fit: StackFit.expand,
              children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: Video(
                      controller: _controller,
                      width: viewWidth,
                      height: viewHeight,
                      fit: _fitMode,
                      alignment: Alignment.center,
                      fill: Colors.black,
                      controls: NoVideoControls,
                      pauseUponEnteringBackgroundMode: false,
                      subtitleViewConfiguration: _avTrackController.buildSubtitleViewConfig(),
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
                ),
                IgnorePointer(
                  child: Container(
                    color: (!kIsWeb && Platform.isAndroid)
                        ? Colors.transparent
                        : Colors.black.withOpacity((1.0 - _brightness) * 0.75),
                  ),
                ),
                ..._buildPlayerOverlayWidgets(viewWidth, viewHeight, isSmallScreen, isTv),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _runStreamErrorRecovery(String errText, Completer<void> request) async {
    final resumePos = _progressGuard.effectiveResumePosition(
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
          _configureAndOpenMedia(url, _currentHeaders, resumePos, request, forceProxy: forceProxy),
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
        isPlaying: _isPlaying,
        isBuffering: _isBuffering,
        duration: _duration,
        lastPositionAdvanceAt: _lastPositionAdvanceAt,
      )) {
        return;
      }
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
