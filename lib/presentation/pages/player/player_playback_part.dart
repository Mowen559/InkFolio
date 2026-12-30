part of '../player_page.dart';

/// 播放器断点恢复守卫、流事件监听、连播切集与历史足迹切片
extension _PlayerPlaybackPart on _PlayerPageState {
  /// 校验流媒体是否已完整加载出画就绪，并在解码管线稳态后显式执行精准跳转
  void _checkAndApplyResumeIfReady([Duration? currentEnginePos]) {
    if (_isEffectiveLivePlayback) { _clearResumeGuard(); return; }
    if (!_isResumePending || _hasAppliedResume) return;
    final target = _pendingResumePosition;
    if (target == null || target.inSeconds <= 3) { _clearResumeGuard(); return; }
    if (!_hasRenderedFirstFrame || _duration <= Duration.zero || _isBuffering) return;

    if (!PlayerEofAndProgressGuard.canSeekToResumeTarget(target: target, duration: _duration)) {
      _firstShortDurationAt ??= DateTime.now();
      final elapsed = DateTime.now().difference(_firstShortDurationAt!);
      if (PlayerEofAndProgressGuard.shouldGiveUpShortDurationResume(elapsed: elapsed)) {
        _clearResumeGuard();
      }
      return;
    }
    _firstShortDurationAt = null;

    _resumePendingStartedAt ??= DateTime.now();
    if (DateTime.now().difference(_resumePendingStartedAt!) >= const Duration(seconds: 10)) {
      _clearResumeGuard();
      return;
    }

    if (_isSeekingResume) return;
    // 3A：跨源/换线总时长差 > 30s 时按进度百分比对齐并提示
    var effectiveTarget = target;
    final epTitle = (_episodes != null && _currentEpIndex < _episodes!.length) ? _episodes![_currentEpIndex]['title'] : null;
    final snap = HistoryResumeStorageHelper.peekLastResolvedSnapshot(detailUrl: widget.detailUrl, seriesTitle: _displaySeriesTitle, episodeTitle: epTitle);
    if (snap != null && snap.duration > 60 && _duration.inSeconds > 60) {
      final aligned = CanonicalMediaIdentity.alignCrossSourceResumeSeconds(savedProgress: target.inSeconds, savedDuration: snap.duration, currentDuration: _duration.inSeconds);
      if (aligned.alignedByRatio) {
        effectiveTarget = Duration(seconds: aligned.targetSeconds);
        _pendingResumePosition = effectiveTarget;
        _showOsd(text: '当前源时长与上次略有差异，已按进度对齐 ${_formatDuration(effectiveTarget)}', icon: Icons.history_rounded);
      }
    }
    _isSeekingResume = true;
    _resumeSeekSentAt = DateTime.now();
    Future.delayed(const Duration(milliseconds: 100), () {
      if (!mounted || !_isResumePending || _hasAppliedResume) return;
      _player.seek(effectiveTarget).then((_) {
        Future.delayed(const Duration(milliseconds: 1200), () {
          if (mounted && _isResumePending && !_hasAppliedResume) {
            _isSeekingResume = false;
          }
        });
      }).catchError((e) {
        debugPrint('[PlayerPage] 就绪态断点跳转异常: $e');
        if (mounted) _isSeekingResume = false;
      });
    });
  }

  void _attachPlayerListeners() {
    if (_listenersAttached) return;
    _listenersAttached = true;
    int lastSavedSec = 0;

    _subscriptions.add(
      _player.stream.position.listen((pos) {
        if (!mounted || _handedOffToPip || _resolvingSource) return;
        if (_recoveringPlayback && pos <= const Duration(seconds: 1) && _progressGuard.lastValidPosition > const Duration(seconds: 3)) {
          return;
        }
        _checkFirstFrameRendered(pos);

        if (_isResumePending && _pendingResumePosition != null) {
          final target = _pendingResumePosition!;
          if (pos.inSeconds >= target.inSeconds - 3) {
            _initialResumeTarget = null;
            _clearResumeGuard();
            _position = pos;
            _progressGuard.recordPosition(pos, isRecovering: _recoveringPlayback, isResolving: _resolvingSource, isResumePending: _isResumePending);
            if (pos.inSeconds > 1) _progressGuard.resetRetryCountOnly();
            _clock.updatePosition(
              pos,
              totalDuration: _duration,
              danmakuActive: _isDanmakuRenderReady,
              controlsVisible: _showControls,
              canAutoNext: false,
              force: true,
            );
            if (_resumeSeekSentAt != null) {
              _showOsd(text: '已自动恢复到上次播放位置 ${_formatDuration(target)}', icon: Icons.history_rounded);
            }
            return;
          }

          if (_resumeSeekSentAt != null && DateTime.now().difference(_resumeSeekSentAt!) >= const Duration(milliseconds: 1200) && !_isSeekingResume && _resumeRetryCount < 3) {
            _resumeRetryCount++;
            _checkAndApplyResumeIfReady(pos);
          }
          return;
        } else if (_initialResumeTarget != null && pos.inSeconds >= _initialResumeTarget!.inSeconds - 3) {
          _initialResumeTarget = null;
        }

        final decision = _pipRestoreGuard.evaluatePosition(
          pos,
          currentUiPos: _position,
          duration: _duration,
          isUserSeeking: _isUserSeeking,
          isResumePending: _isResumePending,
          isResolvingSource: _resolvingSource,
        );
        if (decision.action == PipPositionAction.recoverSeek && decision.seekTarget != null) {
          unawaited(_player.seek(decision.seekTarget!));
          return;
        }
        if (decision.action == PipPositionAction.ignoreTransient) {
          return;
        }

        if (_progressGuard.shouldIgnoreTransientBackwardPosition(pos, isUserSeeking: _isUserSeeking)) {
          // 拦截中插广告或 M3U8 切片断层造成的 PTS 归零或大跨度回跳（含 ≥ 5s），防止进度条乱跳与断点被污染
          return;
        }
        if (pos > _position && pos > Duration.zero) {
          _lastPositionAdvanceAt = DateTime.now();
          if (_playbackError != null && !_resolvingSource && !_isBuffering) _mutateState(() => _playbackError = null);
        }
        _position = pos;
        _progressGuard.recordPosition(pos, isRecovering: _recoveringPlayback, isResolving: _resolvingSource, isResumePending: _isResumePending);
        _clock.updatePosition(
          pos,
          totalDuration: _duration,
          danmakuActive: _isDanmakuRenderReady,
          controlsVisible: _showControls,
          canAutoNext: !_isEffectiveLivePlayback && _isInitialized && !_isLocked && !_dismissAutoNext && !SleepTimerService.instance.stopAfterCurrent && _episodes != null && _currentEpIndex < _episodes!.length - 1,
        );
        _checkAndApplyResumeIfReady(pos);
        if (!_isEffectiveLivePlayback) {
          _evaluateSkipIntroOutro(pos);
          VideoFastLoaderService.instance.prefetchUpcomingAdSeam(_resolvedPlayUrl ?? _currentTrack?.url ?? _effectiveVideoUrl, position: pos, headers: _currentHeaders);
          if (!_preloadedNextForCurrent && _hasRenderedFirstFrame && !_isBuffering && pos.inSeconds >= 1 && _duration.inSeconds > 6 && _episodes != null && _currentEpIndex + 1 < _episodes!.length) {
            _preloadedNextForCurrent = true;
            EpisodePreloaderService.instance.preloadEpisodeAt(episodes: _episodes, episodeIndex: _currentEpIndex + 1, ruleTitle: widget.ruleTitle, detailUrl: widget.detailUrl, pageParams: widget.detailExtra);
          }
          EpisodePreloaderService.instance.maybePreloadNextEpisode(
            episodes: _episodes,
            currentEpIndex: _currentEpIndex,
            position: pos,
            duration: _duration,
            ruleTitle: widget.ruleTitle,
            detailUrl: widget.detailUrl,
            pageParams: widget.detailExtra,
            rememberedOutroSeconds: _skipController.rule?.outroSeconds,
          );
        }
        if (!_isEffectiveLivePlayback && !_isResumePending && (pos.inSeconds - lastSavedSec).abs() >= 5 && _duration.inSeconds > 0) {
          lastSavedSec = pos.inSeconds;
          _recordHistoryQuietly();
        }
      }),
    );

    _subscriptions.add(
      _player.stream.duration.listen((dur) {
        if (!mounted || _handedOffToPip || _resolvingSource) return;
        final hadDuration = _duration > Duration.zero;
        _duration = dur;
        _clock.updateDuration(dur);
        if (hadDuration != (dur > Duration.zero)) _mutateState(() {});
        if (dur > Duration.zero) _publishActiveVideoToTogether();
        _checkFirstFrameRendered();
        _checkAndApplyResumeIfReady();
      }),
    );

    _subscriptions.add(
      _player.stream.buffer.listen((buf) {
        if (!mounted || _handedOffToPip) return;
        _bufferPosition = buf;
        _clock.updateBuffer(buf, controlsVisible: _showControls);
      }),
    );

    _subscriptions.add(
      _player.stream.buffering.listen((buffering) {
        if (!mounted || _handedOffToPip) return;
        _mutateState(() => _isBuffering = buffering);
        _checkFirstFrameRendered();
        if (!buffering) _checkAndApplyResumeIfReady();
        _evaluateStallWatchdog();
      }),
    );

    _subscriptions.addAll([
      _player.stream.width.listen((w) {
        if (mounted && !_handedOffToPip && w != null && w > 0) {
          _syncDecodedVideoDimensionsToTracks();
          _checkFirstFrameRendered();
          _checkAndApplyResumeIfReady();
        }
      }),
      _player.stream.height.listen((h) {
        if (mounted && !_handedOffToPip && h != null && h > 0) {
          _syncDecodedVideoDimensionsToTracks();
          _checkFirstFrameRendered();
        }
      }),
    ]);

    _subscriptions.add(_player.stream.completed.listen((completed) {
      if (!completed || !_ownsVideo || !mounted || _handedOffToPip || _resolvingSource || _dismissAutoNext) return;
      final activeUrl = _resolvedPlayUrl ?? _currentTrack?.url ?? _effectiveVideoUrl;
      if (PngHlsUnwrapper.isStreamProxyPlaylistUrl(activeUrl)) {
        PngHlsUnwrapper.logEvent(
          'player completed pos=${_position.inSeconds}s dur=${_duration.inSeconds}s live=$_isEffectiveLivePlayback url=$activeUrl',
        );
      }
      final isLive = _isEffectiveLivePlayback;
      if (isLive) {
        unawaited(_handleLiveStreamEof());
        return;
      }
      final isStream = activeUrl.startsWith('http://') || activeUrl.startsWith('https://');
      if (PlayerEofAndProgressGuard.shouldInterceptPrematureEof(isStream: isStream, position: _position, duration: _duration, isLiveStream: isLive, lastValidPosition: _progressGuard.lastValidPosition)) {
        final anchorPos = _position > _progressGuard.lastValidPosition ? _position : _progressGuard.lastValidPosition;
        final jumpTo = _duration > const Duration(seconds: 30) ? _progressGuard.nextJumpTargetOnPrematureEof(position: anchorPos, duration: _duration) : null;
        if (jumpTo != null) {
          debugPrint('[PlayerPage] 拦截到流媒体早产 EOF (${_position.inSeconds}s/${_duration.inSeconds}s)，尝试穿透至 ${jumpTo.inSeconds}s');
          final request = _episodeRequest;
          unawaited(_player.seek(jumpTo).then((_) async {
            if (request != null && _isCurrentEpisode(request)) await _player.play();
          }).catchError((_) {}));
        } else {
          _escalatePrematureEofToRecovery();
        }
        return;
      }
      if (PlayerEofAndProgressGuard.isTooEarlyToAutoNext(position: _position, duration: _duration, isLiveStream: isLive)) {
        debugPrint('[PlayerPage] 拦截过早自动切集 (${_position.inSeconds}s/${_duration.inSeconds}s)');
        return;
      }
      _pipRestoreGuard.disarm();
      _handleAutoPlayNext();
    }));

    _subscriptions.add(_player.stream.error.listen((err) {
      final request = _episodeRequest;
      final errText = err.toString();
      if (_resolvingSource || _recoveringPlayback || request == null || !_isCurrentEpisode(request)) return;
      final errProxyUrl = _resolvedPlayUrl ?? '';
      if (PngHlsUnwrapper.isStreamProxyPlaylistUrl(errProxyUrl)) {
        PngHlsUnwrapper.logEvent(
          'player error=$errText pos=${_position.inSeconds}s dur=${_duration.inSeconds}s playing=$_isPlaying',
        );
      }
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
      )) return;
      if (_isPlaying && (_duration > Duration.zero || _isEffectiveLivePlayback) && (_position.inSeconds > 0 || _hasRenderedFirstFrame) && !PlayerRecoveryCoordinator.shouldBypassMidPlaySwallow(errText)) return;
      _recoveringPlayback = true;
      debugPrint('[PlayerPage] 播放器错误: $errText | track=${_currentTrack?.label} | url=$_resolvedPlayUrl');
      unawaited(_runStreamErrorRecovery(errText, request).whenComplete(() {
        if (_isCurrentEpisode(request)) _recoveringPlayback = false;
      }));
    }));

    _subscriptions.add(_player.stream.playing.listen((playing) {
      if (!mounted || _handedOffToPip) return;
      if (playing && !ActiveMediaCoordinator.instance.notifyVideoResumed(
        _mediaSlotToken, player: _player, pauseStale: _player.pause,
      )) return;
      if (!_ownsVideo) {
        if (_isPlaying) _mutateState(() => _isPlaying = false);
        return;
      }
      _mutateState(() {
        _isPlaying = playing;
        if (playing) _playbackError = null;
      });
      NativeAgentBridge.instance.updateMediaSession(
        title: _displayFullTitle,
        subtitle: widget.ruleTitle ?? '',
        isPlaying: playing,
        positionMs: _position.inMilliseconds,
        durationMs: _duration.inMilliseconds,
      );
      _checkFirstFrameRendered();
      _syncAutoPipPolicy();
      if (!playing) {
        _hideControlsTimer?.cancel();
      } else if (_showControls) {
        _startHideTimer();
      }
    }));
  }

  bool _isCurrentEpisode(Completer<void> request) =>
      mounted &&
      !_handedOffToPip &&
      identical(_episodeRequest, request) &&
      !request.isCompleted &&
      ActiveMediaCoordinator.instance.isSlotActive(_mediaSlotToken);

  void _handleAutoPlayNext() {
    if (widget.detailExtra?['__isLiveChannelQueue'] == true) {
      return;
    }
    if (SleepTimerService.instance.consumeStopAfterCurrent()) {
      unawaited(_player.pause());
      _showOsd(text: '睡眠定时生效：播完本集已自动暂停', icon: Icons.bedtime_rounded);
      return;
    }
    final eps = _episodes;
    if (eps != null && _currentEpIndex + 1 < eps.length) {
      final nextIdx = _currentEpIndex + 1;
      final nextEp = eps[nextIdx];
      _showOsd(text: '即将自动连播: ${nextEp['title'] ?? '第${nextIdx + 1}集'}', icon: Icons.skip_next_rounded);
      _switchEpisode(nextIdx);
    } else {
      _showOsd(text: '已播放完毕全部剧集', icon: Icons.done_all_rounded);
    }
  }

  String get _displaySeriesTitle => _extractEffectiveSeriesAndEpisode().$1;

  String get _displayEpisodeSubtitle {
    final (series, ep) = _extractEffectiveSeriesAndEpisode();
    if (ep.isEmpty || ep == series) return '';
    return ep;
  }

  String get _displayFullTitle {
    final (series, ep) = _extractEffectiveSeriesAndEpisode();
    if (ep.isEmpty || ep == series) return series;
    return '$series - $ep';
  }

  (String, String) _extractEffectiveSeriesAndEpisode() => _extractSeriesAndEpisodeAt(_currentEpIndex);

  (String, String) _extractSeriesAndEpisodeAt(int epIndex) {
    final eps = _episodes;
    final curEpTitle = (eps != null && epIndex >= 0 && epIndex < eps.length) ? eps[epIndex]['title'] : null;
    final initEpTitle = (eps != null && widget.initialEpisodeIndex >= 0 && widget.initialEpisodeIndex < eps.length) ? eps[widget.initialEpisodeIndex]['title'] : null;
    final parsed = HistoryDisplayFormatter.extractSeriesAndEpisode(
      rawTitle: _effectiveTitle,
      explicitSeriesTitle: widget.seriesTitle,
      episodeTitle: curEpTitle,
      initialEpisodeTitle: initEpTitle,
      ruleTitle: widget.ruleTitle,
      episodeIndex: epIndex,
      episodeCount: eps?.length ?? 0,
    );
    return (parsed.seriesTitle, parsed.episodeTitle);
  }

  String _resolveHistorySourceUrl() {
    final eps = _episodes;
    if (eps != null && _currentEpIndex >= 0 && _currentEpIndex < eps.length) {
      final epUrl = eps[_currentEpIndex]['url']?.trim() ?? '';
      if (epUrl.isNotEmpty) return epUrl;
    }
    final explicit = _effectiveSourceUrl?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    return needsHikerVideoResolution(_effectiveVideoUrl) ? _effectiveVideoUrl : '';
  }

  String _buildHistoryExtraJson() => HistoryEpisodeSnapshot.encodeVideoExtra(
        episodes: _episodes,
        episodeIndex: _currentEpIndex,
        inlineRule: widget.detailInlineRule,
        detailExtra: widget.detailExtra,
      );

  void _persistVideoHistory(String seriesTitle, String epTitle) {
    AppDatabase.instance.recordHistory(
      ruleTitle: widget.ruleTitle ?? '未知规则',
      seriesTitle: seriesTitle,
      episodeTitle: epTitle,
      detailUrl: widget.detailUrl ?? '',
      videoUrl: _currentTrack?.url ?? _effectiveVideoUrl,
      picUrl: HistoryEpisodeSnapshot.extractPersistedCoverUrl(widget.detailExtra ?? const {}),
      mediaType: 'video',
      sourceUrl: _resolveHistorySourceUrl(),
      extraJson: _buildHistoryExtraJson(),
      progress: _position.inSeconds,
      duration: _duration.inSeconds,
      allowResetProgress: _progressGuard.consumeManualSeekProgressResetPermission(),
    );
  }

  void _recordHistoryQuietly() {
    if (_isEffectiveLivePlayback || _isResumePending) return;
    if (_progressGuard.shouldBlockBackwardHistoryOverwrite(_position)) return;
    final target = _pendingResumePosition ?? _initialResumeTarget;
    if (target != null && target.inSeconds > 3 && _position.inSeconds < (target.inSeconds - 5)) return;
    final hasIdentity = (widget.detailUrl != null && widget.detailUrl!.isNotEmpty) || _resolveHistorySourceUrl().isNotEmpty || _effectiveVideoUrl.isNotEmpty;
    if (_position.inSeconds > 3 && hasIdentity) {
      final (seriesTitle, epTitle) = _extractEffectiveSeriesAndEpisode();
      _persistVideoHistory(seriesTitle, epTitle);
    }
  }

  void _saveDisposeProgressAndHandoff() {
    final resumeTarget = _pendingResumePosition ?? _initialResumeTarget;
    final hasIdentity = (widget.detailUrl != null && widget.detailUrl!.isNotEmpty) || _resolveHistorySourceUrl().isNotEmpty || _effectiveVideoUrl.isNotEmpty;
    final canSave = !_isEffectiveLivePlayback && !_isResumePending && !_progressGuard.shouldBlockBackwardHistoryOverwrite(_position) && _position.inSeconds > 5 && (resumeTarget == null || _position.inSeconds >= (resumeTarget.inSeconds - 5)) && hasIdentity;
    if (!canSave) return;
    final (effectiveSeries, epTitle) = _extractEffectiveSeriesAndEpisode();
    _persistVideoHistory(effectiveSeries, epTitle);
    CloudHandoffService.instance.reportPlaybackPointer(
      seriesTitle: effectiveSeries,
      episodeTitle: epTitle,
      ruleTitle: widget.ruleTitle ?? '未知规则',
      positionSeconds: _position.inSeconds,
      durationSeconds: _duration.inSeconds,
      videoUrl: _currentTrack?.url ?? _effectiveVideoUrl,
      detailUrl: widget.detailUrl,
      force: true,
    );
  }

  void _registerPlayerAgentHandle() {
    AgentMediaBridge.activeVideoMediaHandler = _handleVideoMediaCommand;
    AgentContextRegistry.instance.register(AgentPageHandle(
      token: 'player_active',
      route: '/player',
      ruleTitle: widget.ruleTitle,
      seriesTitle: _displaySeriesTitle,
      detailUrl: widget.detailUrl,
      episodeIndex: _currentEpIndex,
      episodeCount: _episodes?.length,
      onBack: () async => !_handleBackAction(),
      onPlayEpisode: (ep) async => _handleAgentPlayEpisode(ep),
    ));
  }

  void _unregisterPlayerAgentHandle() {
    if (identical(AgentMediaBridge.activeVideoMediaHandler, _handleVideoMediaCommand)) {
      AgentMediaBridge.activeVideoMediaHandler = null;
    }
    AgentContextRegistry.instance.unregister('player_active');
  }

  bool _handleAgentPlayEpisode(String epQuery) {
    final eps = _episodes;
    if (eps == null || eps.isEmpty) return false;
    final norm = AgentFuzzyMatcher.normalizeEpisode(epQuery);
    int targetIdx = _currentEpIndex;
    if (norm.isLatestOrLast) {
      targetIdx = eps.length - 1;
    } else if (norm.oneBasedIndex != null) {
      targetIdx = norm.oneBasedIndex! - 1;
    } else if (norm.relativeOffset != 0) {
      targetIdx = _currentEpIndex + norm.relativeOffset;
    }
    if (targetIdx < 0 || targetIdx >= eps.length) return false;
    _switchEpisode(targetIdx);
    AgentContextRegistry.instance.updateMetadata('player_active', episodeIndex: targetIdx);
    return true;
  }

  Future<bool> _handleVideoMediaCommand(String cmd, Map<String, dynamic> args) async {
    if (!mounted) return false;
    switch (cmd) {
      case 'play':
        if (!_ownsVideo) return false;
        await _player.play();
        return true;
      case 'pause':
        await _player.pause();
        return true;
      case 'next':
        return _handleAgentPlayEpisode('next');
      case 'prev':
        return _handleAgentPlayEpisode('prev');
      case 'seekTo':
        final posMs = (args['positionMs'] as num?)?.toInt() ?? 0;
        _userSeek(Duration(milliseconds: posMs));
        return true;
      default:
        return false;
    }
  }
}
