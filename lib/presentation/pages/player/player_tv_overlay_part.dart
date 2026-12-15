part of '../player_page.dart';

extension _PlayerTvOverlayPart on _PlayerPageState {
  void _showTvQualityPicker() {
    final episodeIndex = _currentEpIndex;
    unawaited(_withPlayerOverlay(() => showTvChoices<M3u8Track?>(context,
        equals: PlayerTrackQualityEnricher.isSameTrackUrl,
        title: '清晰度',
        current: () => _currentTrack,
        options: [for (final track in _m3u8Tracks) (track.label, track)],
        canApply: () => mounted && _currentEpIndex == episodeIndex && !_handedOffToPip,
        onSelect: (track) async {
          if (track == null) return;
          await _switchTrack(track);
          if (_failedTrackUrls.contains(track.url)) throw StateError('track failed');
        })));
  }

  void _showDanmakuSettingsSheet() {
    final settingsEpisodeIndex = _currentEpIndex;
    unawaited(_withPlayerOverlay(() => PlayerSettingsSheets.showDanmakuSettings(
          canApply: () => mounted && _currentEpIndex == settingsEpisodeIndex && !_handedOffToPip,
          context: context,
          danmakuEnabled: _danmakuEnabled,
          fontSize: _danmakuFontSize,
          opacity: _danmakuOpacity,
          displayArea: _danmakuArea,
          danmakuSourceLabel: _danmakuSourceLabel,
          danmakuCount: _danmakuList.length,
          onEnabledChanged: _setDanmakuEnabled,
          onFontSizeChanged: (val) => _mutateState(() => _danmakuFontSize = val),
          onOpacityChanged: (val) => _mutateState(() => _danmakuOpacity = val),
          onDisplayAreaChanged: _setDanmakuArea,
          onOpenDanmakuMatcher: () {
            final (effectiveSeries, effectiveEp) = _extractEffectiveSeriesAndEpisode();
            DanmakuMatchSheet.show(
              context: context,
              seriesTitle: effectiveSeries,
              episodeTitle: effectiveEp,
              videoUrl: _resolvedPlayUrl ?? _currentTrack?.url ?? widget.videoUrl,
              currentSourceLabel: _danmakuSourceLabel,
              currentCount: _danmakuList.length,
              onDanmakuLoaded: (res) {
                if (!mounted || _currentEpIndex != settingsEpisodeIndex) return;
                _danmakuCoordinator.markManualLoaded(_currentDanmakuEpisodeKey());
                _mutateState(() {
                  _danmakuList = res.items;
                  _danmakuSourceLabel = res.sourceLabel;
                });
                _setDanmakuEnabled(true);
                _showOsd(text: '${res.sourceLabel}已装载 ${res.items.length} 条弹幕', icon: Icons.comment);
              },
            );
          },
        )));
  }

  void _showAvTracksSheet(BuildContext context) {
    final settingsEpisodeIndex = _currentEpIndex;
    unawaited(_withPlayerOverlay(() => PlayerAvTracksSheet.show(
          canApply: () => mounted && _currentEpIndex == settingsEpisodeIndex && !_handedOffToPip,
          context: context,
          controller: _avTrackController,
          onShowOsd: (msg, icon) => _showOsd(text: msg, icon: icon),
        )));
  }

  void _showSleepTimerSheet(BuildContext context) {
    unawaited(_withPlayerOverlay(() => SleepTimerDialog.showUniversal(
          context,
          isVideo: true,
          onStatusToast: (msg) => _showOsd(text: msg, icon: Icons.bedtime_rounded),
        )));
  }

  void _showPictureEqSheet(BuildContext context) {
    final settingsEpisodeIndex = _currentEpIndex;
    unawaited(_withPlayerOverlay(() => PlayerPictureSheet.show(
          context,
          canApply: () => mounted && _currentEpIndex == settingsEpisodeIndex && !_handedOffToPip,
          player: _player,
          onStatusToast: (msg) => _showOsd(text: msg, icon: Icons.tune_rounded),
        )));
  }

  void _showPlayerMoreSettingsSheet(BuildContext context) {
    final settingsEpisodeIndex = _currentEpIndex;
    final sleep = SleepTimerService.instance;
    final sleepLabel =
        sleep.stopAfterCurrent ? '播完本集后暂停' : (sleep.remainingSeconds > 0 ? '剩余 ${sleep.formattedRemaining}' : null);
    unawaited(_withPlayerOverlay(() => PlayerSettingsSheets.showPlayerMoreSettings(
          canApply: () => mounted && _currentEpIndex == settingsEpisodeIndex && !_handedOffToPip,
          context: context,
          m3u8Tracks: _m3u8Tracks,
          currentTrack: _currentTrack,
          playbackRate: _playbackRate,
          tvMemory: _tvSettingsMemory,
          onSelectTrackAsync: (track) async {
            await _switchTrack(track);
            if (_failedTrackUrls.contains(track.url)) throw StateError('track failed');
          },
          fitMode: _fitMode,
          systemPipSupported: _systemPipSupported,
          danmakuEnabled: _danmakuEnabled,
          audioTrackCount: _avTrackController.selectableAudioCount,
          subtitleTrackCount: _avTrackController.selectableSubtitleCount,
          sleepTimerStatusLabel: sleepLabel,
          onOpenAvTracks: () => _showAvTracksSheet(context),
          onOpenPictureEq: () => _showPictureEqSheet(context),
          onOpenSleepTimer: () => _showSleepTimerSheet(context),
          onToggleDanmaku: () {
            _setDanmakuEnabled(!_danmakuEnabled);
            _showOsd(
              text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭',
              icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled,
            );
          },
          onOpenDownload: () => _handleDownloadAction(context),
          onSelectTrack: _switchTrack,
          onSelectPlaybackRate: (rate) {
            _mutateState(() => _playbackRate = rate);
            unawaited(_applyPlaybackRate(rate));
            _showOsd(text: '${rate}x 倍速', icon: Icons.speed);
          },
          onSelectFitMode: (fit) => _mutateState(() => _fitMode = fit),
          onOpenDanmakuSettings: _showDanmakuSettingsSheet,
          onEnterInAppPip: _enterInAppMiniWindow,
          onEnterSystemPip: _tryEnterSystemPipSafely,
          seriesName: _displaySeriesTitle,
          skipRule: _skipController.rule,
          currentPosition: _position,
          totalDuration: _duration,
          onSkipRuleChanged: (nextRule) {
            if (nextRule?.hasIntro == true) _skipController.markIntroHandledThisEpisode();
            unawaited(_updateSeriesSkipRule(nextRule));
          },
          player: _player,
          onSyncHint: (msg) => _showOsd(text: msg, icon: Icons.surround_sound_rounded),
          onHwdecChanged: _reloadForDecodeModeSwitch,
        )));
  }

  bool _maybeRecoverAudioWithoutVideo(Completer<void> req) {
    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);
    final isSeeking = _isUserSeeking || _isScrubbingSlider || _isResumePending;
    final noFrameElapsed = _recoveryTracker.recordNoVideoFrameSample(
      isEligible: !_resolvingSource &&
          !_recoveringPlayback &&
          _playbackError == null &&
          !_recoveryTracker.hasTriedSwDecode &&
          !_hasRenderedFirstFrame &&
          _isPlaying &&
          !_isBuffering &&
          !isSeeking &&
          _duration > Duration.zero,
      position: _position,
    );
    if (!PlayerVideoHealthHelper.shouldTriggerAudioOnlyVideoRecovery(
      isResolving: _resolvingSource,
      isRecovering: _recoveringPlayback,
      hasPlaybackError: _playbackError != null,
      hasTriedSwDecode: _recoveryTracker.hasTriedSwDecode,
      hasRenderedFirstFrame: _hasRenderedFirstFrame,
      isSeeking: isSeeking,
      noVideoPlaybackElapsed: noFrameElapsed,
      minNoDimensionThreshold: isDesktop ? const Duration(seconds: 4) : const Duration(seconds: 2),
      isPlaying: _isPlaying,
      isBuffering: _isBuffering,
      duration: _duration,
      position: _position,
      width: _player.state.width,
      height: _player.state.height,
      isDesktopNativeTexture: isDesktop,
      controllerRect: _controller.rect.value,
    )) {
      return false;
    }
    _recoveringPlayback = true;
    final resumePos = _progressGuard.effectiveResumePosition(
      currentPosition: _position,
      pendingResumePosition: _pendingResumePosition,
    ) ?? _position;
    final activeUrl = _currentTrack?.url ?? _resolvedPlayUrl ?? _effectiveVideoUrl;
    unawaited(PlayerVideoHealthHelper.tryRecoverSilentAudioOnlyVideo(
      player: _player,
      markSwAttempted: () {
        if (_recoveryTracker.hasTriedSwDecode) return false;
        _recoveryTracker.markSwDecodeStarted();
        return true;
      },
      triedTrackIds: _triedVideoTrackIds,
      reopenMedia: () {
        _stallWatchdog.resetForNewEpisode();
        _mutateState(() => _isBuffering = true);
        return _configureAndOpenMedia(
          activeUrl,
          _currentHeaders,
          resumePos > Duration.zero ? resumePos : null,
          req,
          audioUrl: _currentTrack?.audioUrl,
        );
      },
      showOsd: (msg) => _showOsd(text: msg, icon: Icons.video_settings_rounded),
    ).catchError((_) => false).whenComplete(() {
      if (_isCurrentEpisode(req)) _recoveringPlayback = false;
    }));
    return true;
  }

  Future<void> _reloadForDecodeModeSwitch(String mode) async {
    final req = _episodeRequest;
    final activeUrl = _currentTrack?.url ?? _resolvedPlayUrl;
    if (!mounted || req == null || req.isCompleted || activeUrl == null || activeUrl.isEmpty || _resolvingSource) {
      return;
    }
    if (mode == 'no') {
      _recoveryTracker.markSwDecodeStarted();
      await PlayerVideoHealthHelper.applyHighCompatSoftwareDecode(_player);
    } else {
      _recoveryTracker.hasTriedSwDecode = false;
      _recoveryTracker.resetAudioOnlyHealth();
    }
    _stallWatchdog.resetForNewEpisode();
    final resumePos = _position > Duration.zero ? _position : _pendingResumePosition;
    await _configureAndOpenMedia(
      activeUrl,
      _currentHeaders,
      resumePos,
      req,
      audioUrl: _currentTrack?.audioUrl,
    );
  }

  Future<void> _withPlayerOverlay(Future<void> Function() open) async {
    if (!mounted) return;
    final opener = FocusManager.instance.primaryFocus;
    _hideControlsTimer?.cancel();
    _mutateState(() {
      _settingsOverlayDepth++;
      _showControls = true;
    });
    try {
      await open();
    } finally {
      if (mounted) {
        _mutateState(() => _settingsOverlayDepth--);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _settingsOverlayDepth != 0 || ModalRoute.of(context)?.isCurrent == false) return;
          if (opener != null && opener.canRequestFocus && opener.context != null) {
            TvFocusReveal.request(opener, intent: TvFocusIntent.restore);
          }
          _startHideTimer(const Duration(seconds: 8));
        });
      }
    }
  }
}
