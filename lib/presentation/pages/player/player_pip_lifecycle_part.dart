part of '../player_page.dart';

/// 系统画中画 (PiP) 准入同步、前后台生命周期恢复与小窗关闭联动切片
extension _PlayerPipLifecyclePart on _PlayerPageState {
  void _attachNonEmbeddedObserversAndMini() {
    if (widget.embeddedMode) return;
    WidgetsBinding.instance.addObserver(this);
    if (TvEditionProfile.enableFloatingPip) {
      VideoPipManager.instance.isInSystemPip.addListener(_onSystemPipChanged);
      VideoPipManager.instance.systemPipDismissedTick.addListener(_onSystemPipDismissed);
      VideoPipManager.instance.isSystemPipSupported().then((supported) {
        _mutateState(() => _systemPipSupported = supported);
      });
    }
    if (!kIsWeb && Platform.isAndroid) {
      _PlayerPageState._windowChannel.invokeMethod<double>('getBrightness').then((val) {
        if (val != null && val >= 0.01) _mutateState(() => _brightness = val.clamp(0.01, 1.0));
      }).catchError((_) {});
    } else if (WindowService.isWindows) {
      _attachSlackerMini();
    }
  }

  void _syncAutoPipPolicy() {
    if (widget.embeddedMode || kIsWeb || !Platform.isAndroid || !TvEditionProfile.enableFloatingPip) return;
    unawaited(
      VideoPipManager.instance.syncAutoPipPolicy(
        embeddedMode: widget.embeddedMode,
        handedOffToPip: _handedOffToPip,
        isInitialized: _isInitialized,
        hasRenderedFirstFrame: _hasRenderedFirstFrame,
        resolvingSource: _resolvingSource,
        hasPlaybackError: _playbackError != null,
        isPlaying: _isPlaying,
        title: _displayFullTitle,
        canPrev: _currentEpIndex > 0,
        canNext: _episodes != null && _currentEpIndex + 1 < _episodes!.length,
      ),
    );
  }

  void _tryEnterSystemPipSafely() {
    if (!SystemPipReadiness.canEnterManualPip(
      isInitialized: _isInitialized,
      hasRenderedFirstFrame: _hasRenderedFirstFrame,
      resolvingSource: _resolvingSource,
      hasPlaybackError: _playbackError != null,
    )) {
      _showOsd(text: '视频起播后再使用系统画中画', icon: Icons.picture_in_picture_rounded);
      return;
    }
    unawaited(VideoPipManager.instance.enterSystemPip());
  }

  void _onSystemPipChanged() {
    if (!mounted) return;
    final wasInPip = _inSystemPip;
    final nowInPip = VideoPipManager.instance.isInSystemPip.value;
    if (!wasInPip && nowInPip) {
      _desiredPlayingBeforeBackground = _isPlaying || !_hasRenderedFirstFrame;
      _stallWatchdog.notifySurfaceRebind();
    } else if (wasInPip && !nowInPip) {
      _stallWatchdog.notifySurfaceRebind();
      if (_position.inSeconds >= 3) {
        _pipRestoreGuard.arm(_position, wasPlaying: _isPlaying);
        _schedulePipContinuityCheck(wasPlaying: _isPlaying);
      } else {
        _resumePlaybackIfIntendedAfterReturn();
      }
    }
    _mutateState(() => _inSystemPip = nowInPip);
    _syncAutoPipPolicy();
  }

  void _onSystemPipDismissed() {
    if (!mounted) return;
    _desiredPlayingBeforeBackground = false;
    _pipRestoreGuard.disarm();
    _pipRestoreVerifyTimer?.cancel();
    if (_player.state.playing || _isPlaying) {
      unawaited(_player.pause());
    }
    _mutateState(() {
      _isPlaying = false;
      _inSystemPip = false;
    });
    _syncAutoPipPolicy();
  }

  void _handlePlayerMemoryPressure() {
    PlaybackMemoryPressureGuard.trimAllPlaybackCaches(
      clearWarmPlayer: true,
      clearPreloader: true,
      clearImageCache: true,
    );
  }

  void _handleAppLifecycleStateChanged(AppLifecycleState state) {
    if (!mounted || widget.embeddedMode || _handedOffToPip) return;
    if (state == AppLifecycleState.paused || state == AppLifecycleState.hidden) {
      _desiredPlayingBeforeBackground = _isPlaying || !_hasRenderedFirstFrame;
      if (!_hasRenderedFirstFrame || _resolvingSource) {
        _wasBackgroundedBeforeFirstFrame = true;
      }
      _syncAutoPipPolicy();
      return;
    }
    if (state == AppLifecycleState.resumed) {
      unawaited(_recoverStateOnAppResumed());
    }
  }

  Future<void> _recoverStateOnAppResumed() async {
    final realPip = await VideoPipManager.instance.syncSystemPipState();
    if (!mounted || !_ownsVideo || _handedOffToPip) return;
    if (_inSystemPip != realPip) {
      _mutateState(() => _inSystemPip = realPip);
    }
    if (realPip) return;
    _stallWatchdog.notifySurfaceRebind();

    if (_wasBackgroundedBeforeFirstFrame &&
        !_hasRenderedFirstFrame &&
        !_resolvingSource &&
        _playbackError != null &&
        !_retriedAfterBackgroundStall) {
      _retriedAfterBackgroundStall = true;
      _wasBackgroundedBeforeFirstFrame = false;
      _retryCurrentEpisode();
      return;
    }
    _wasBackgroundedBeforeFirstFrame = false;
    _resumePlaybackIfIntendedAfterReturn();
    _syncAutoPipPolicy();
  }

  void _resumePlaybackIfIntendedAfterReturn() {
    if (!mounted || _handedOffToPip || _resolvingSource || _playbackError != null) return;
    if (_isInitialized && _desiredPlayingBeforeBackground && !_player.state.playing) {
      unawaited(_player.play());
      _mutateState(() => _isPlaying = true);
    }
    _desiredPlayingBeforeBackground = false;
    _checkFirstFrameRendered();
  }

  void _schedulePipContinuityCheck({required bool wasPlaying}) {
    _pipRestoreVerifyTimer?.cancel();
    var attempts = 0;
    _pipRestoreVerifyTimer = Timer.periodic(const Duration(milliseconds: 350), (timer) {
      attempts++;
      if (!mounted || !_ownsVideo || !_pipRestoreGuard.isArmed || attempts > 8) {
        timer.cancel();
        return;
      }
      final driftTarget = _pipRestoreGuard.checkPostRestoreDrift(_player.state.position, duration: _duration);
      if (driftTarget != null) unawaited(_player.seek(driftTarget));
      if (wasPlaying && !_player.state.playing) unawaited(_player.play());
    });
  }
}
