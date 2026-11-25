part of '../player_page.dart';

/// 播放器断点恢复守卫、流事件监听、连播切集与历史足迹切片
extension _PlayerPlaybackPart on _PlayerPageState {
  /// 校验流媒体是否已完整加载出画就绪，并在解码管线稳态后显式执行精准跳转
  void _checkAndApplyResumeIfReady([Duration? currentEnginePos]) {
    if (!_isResumePending || _hasAppliedResume) return;
    final target = _pendingResumePosition;
    if (target == null || target.inSeconds <= 3) {
      _clearResumeGuard();
      return;
    }

    if (!_hasRenderedFirstFrame || _duration <= Duration.zero || _isBuffering) {
      return;
    }

    if (_duration.inSeconds <= target.inSeconds) {
      _firstShortDurationAt ??= DateTime.now();
      final elapsed = DateTime.now().difference(_firstShortDurationAt!);
      if (elapsed >= const Duration(seconds: 4) && !_isSeekingResume) {
        _isSeekingResume = true;
        _player.seek(target).catchError((_) {});
        Future.delayed(const Duration(milliseconds: 1500), () {
          if (mounted && _isResumePending) _isSeekingResume = false;
        });
      }
      if (elapsed >= const Duration(seconds: 8)) {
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
    _isSeekingResume = true;
    _resumeSeekSentAt = DateTime.now();
    Future.delayed(const Duration(milliseconds: 400), () {
      if (!mounted || !_isResumePending || _hasAppliedResume) return;
      _player.seek(target).then((_) {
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
        if (!mounted) return;
        _checkFirstFrameRendered(pos);

        if (_isResumePending && _pendingResumePosition != null) {
          final target = _pendingResumePosition!;
          if (_resumeSeekSentAt != null && pos.inSeconds >= target.inSeconds - 3) {
            _initialResumeTarget = null;
            _clearResumeGuard();
            _mutateState(() => _position = pos);
            _showOsd(
              text: '已自动恢复到上次播放位置 ${_formatDuration(target)}',
              icon: Icons.history_rounded,
            );
            return;
          }

          if (_resumeSeekSentAt != null &&
              DateTime.now().difference(_resumeSeekSentAt!) >= const Duration(milliseconds: 1200) &&
              !_isSeekingResume &&
              _resumeRetryCount < 3) {
            _resumeRetryCount++;
            _checkAndApplyResumeIfReady(pos);
          }
          return;
        } else if (_initialResumeTarget != null && pos.inSeconds >= _initialResumeTarget!.inSeconds - 3) {
          _initialResumeTarget = null;
        }

        if (!_isUserSeeking && _position.inSeconds > 5 && pos.inSeconds < (_position.inSeconds - 5)) {
          return;
        }

        _mutateState(() => _position = pos);
        _checkAndApplyResumeIfReady(pos);
        if (!_isResumePending && (pos.inSeconds - lastSavedSec).abs() >= 5 && _duration.inSeconds > 0) {
          lastSavedSec = pos.inSeconds;
          _recordHistoryQuietly();
        }
      }),
    );

    _subscriptions.add(
      _player.stream.duration.listen((dur) {
        if (!mounted) return;
        _mutateState(() => _duration = dur);
        _checkFirstFrameRendered();
        _checkAndApplyResumeIfReady();
      }),
    );

    _subscriptions.add(
      _player.stream.buffer.listen((buf) {
        if (mounted) _mutateState(() => _bufferPosition = buf);
      }),
    );

    _subscriptions.add(
      _player.stream.buffering.listen((buffering) {
        if (!mounted) return;
        _mutateState(() => _isBuffering = buffering);
        _checkFirstFrameRendered();
        if (!buffering) _checkAndApplyResumeIfReady();
      }),
    );

    _subscriptions.add(
      _player.stream.width.listen((width) {
        if (mounted && width != null && width > 0) {
          _checkFirstFrameRendered();
          _checkAndApplyResumeIfReady();
        }
      }),
    );

    _subscriptions.add(
      _player.stream.completed.listen((completed) {
        if (completed && mounted && !_resolvingSource && !_dismissAutoNext) {
          _handleAutoPlayNext();
        }
      }),
    );

    _subscriptions.add(
      _player.stream.error.listen((err) async {
        final request = _episodeRequest;
        if (_resolvingSource || _recoveringPlayback || request == null) return;
        if (_isPlaying && _duration > Duration.zero && _position.inSeconds > 0) {
          return;
        }
        _recoveringPlayback = true;
        try {
          await Future.delayed(const Duration(milliseconds: 300));
          if (!_isCurrentEpisode(request)) return;

          if (!_hasRetriedLazyResolve) {
            final healed = await _trySelfHealWithFreshLazyUrl();
            if (healed) return;
          }

          final failed = !(await _tryFailoverToBackup());
          if (failed && _isCurrentEpisode(request)) {
            _mutateState(() {
              _isBuffering = false;
              _isInitialized = true;
              _hasRenderedFirstFrame = true;
              _playbackError = _formatPlaybackError(err.toString(), _resolvedPlayUrl);
            });
          }
        } finally {
          if (_isCurrentEpisode(request)) _recoveringPlayback = false;
        }
      }),
    );

    _subscriptions.add(
      _player.stream.playing.listen((playing) {
        if (!mounted) return;
        _mutateState(() {
          _isPlaying = playing;
          if (playing) _playbackError = null;
        });
        NativeAgentBridge.instance.updateMediaSession(
          title: widget.title,
          subtitle: widget.ruleTitle ?? '',
          isPlaying: playing,
          positionMs: _position.inMilliseconds,
          durationMs: _duration.inMilliseconds,
        );
        _checkFirstFrameRendered();
        if (!playing) {
          _hideControlsTimer?.cancel();
        } else if (_showControls) {
          _startHideTimer();
        }
      }),
    );
  }

  bool _isCurrentEpisode(Completer<void> request) =>
      mounted && identical(_episodeRequest, request) && !request.isCompleted;

  void _switchEpisode(int index) {
    _currentBackupIndex = 0;
    _hasRetriedLazyResolve = false;
    if (widget.episodes == null || index < 0 || index >= widget.episodes!.length) return;
    final ep = widget.episodes![index];
    final newUrl = ep['url'] ?? '';
    if (newUrl.isEmpty) return;

    _mutateState(() {
      _currentEpIndex = index;
      _showEpisodeDrawer = false;
      _dismissAutoNext = false;
      _playbackError = null;
      _position = Duration.zero;
      _duration = Duration.zero;
      _bufferPosition = Duration.zero;
      _danmakuList = [];
      _pendingResumePosition = null;
      _initialResumeTarget = null;
      _isResumePending = false;
      _hasAppliedResume = false;
      _firstShortDurationAt = null;
      _hasRenderedFirstFrame = false;
    });

    _showOsd(text: '正在切换: ${ep['title'] ?? '第${index + 1}集'}');
    _initPlayer(newUrl);
    _loadDanmaku();
  }

  void _handleAutoPlayNext() {
    if (widget.episodes != null && _currentEpIndex + 1 < widget.episodes!.length) {
      final nextIdx = _currentEpIndex + 1;
      final nextEp = widget.episodes![nextIdx];
      _showOsd(text: '即将自动连播: ${nextEp['title'] ?? '第${nextIdx + 1}集'}', icon: Icons.skip_next_rounded);
      _switchEpisode(nextIdx);
    } else {
      _showOsd(text: '已播放完毕全部剧集', icon: Icons.done_all_rounded);
    }
  }

  (String, String) _extractEffectiveSeriesAndEpisode() {
    final eps = widget.episodes;
    final curEpTitle = (eps != null && _currentEpIndex >= 0 && _currentEpIndex < eps.length)
        ? eps[_currentEpIndex]['title']
        : null;
    final initEpTitle = (eps != null &&
            widget.initialEpisodeIndex >= 0 &&
            widget.initialEpisodeIndex < eps.length)
        ? eps[widget.initialEpisodeIndex]['title']
        : null;
    final parsed = HistoryDisplayFormatter.extractSeriesAndEpisode(
      rawTitle: widget.title,
      explicitSeriesTitle: widget.seriesTitle,
      episodeTitle: curEpTitle,
      initialEpisodeTitle: initEpTitle,
      ruleTitle: widget.ruleTitle,
      episodeIndex: _currentEpIndex,
      episodeCount: eps?.length ?? 0,
    );
    return (parsed.seriesTitle, parsed.episodeTitle);
  }

  String _resolveHistorySourceUrl() {
    if (widget.episodes != null && _currentEpIndex >= 0 && _currentEpIndex < widget.episodes!.length) {
      final epUrl = widget.episodes![_currentEpIndex]['url']?.trim() ?? '';
      if (epUrl.isNotEmpty) return epUrl;
    }
    final explicit = widget.sourceUrl?.trim() ?? '';
    if (explicit.isNotEmpty) return explicit;
    return needsHikerVideoResolution(widget.videoUrl) ? widget.videoUrl : '';
  }

  void _recordHistoryQuietly() {
    if (_isResumePending) return;
    final target = _pendingResumePosition ?? _initialResumeTarget;
    if (target != null && target.inSeconds > 3 && _position.inSeconds < (target.inSeconds - 5)) {
      return;
    }
    final hasIdentity = (widget.detailUrl != null && widget.detailUrl!.isNotEmpty) ||
        _resolveHistorySourceUrl().isNotEmpty ||
        widget.videoUrl.isNotEmpty;
    if (_position.inSeconds > 3 && hasIdentity) {
      final (seriesTitle, epTitle) = _extractEffectiveSeriesAndEpisode();
      AppDatabase.instance.recordHistory(
        ruleTitle: widget.ruleTitle ?? '未知规则',
        seriesTitle: seriesTitle,
        episodeTitle: epTitle,
        detailUrl: widget.detailUrl ?? '',
        videoUrl: _currentTrack?.url ?? widget.videoUrl,
        mediaType: 'video',
        sourceUrl: _resolveHistorySourceUrl(),
        progress: _position.inSeconds,
        duration: _duration.inSeconds,
      );
    }
  }

  void _saveDisposeProgressAndHandoff() {
    final resumeTarget = _pendingResumePosition ?? _initialResumeTarget;
    final hasIdentity = (widget.detailUrl != null && widget.detailUrl!.isNotEmpty) ||
        _resolveHistorySourceUrl().isNotEmpty ||
        widget.videoUrl.isNotEmpty;
    final canSave = !_isResumePending &&
        _position.inSeconds > 5 &&
        (resumeTarget == null || _position.inSeconds >= (resumeTarget.inSeconds - 5)) &&
        hasIdentity;
    if (!canSave) return;
    final (effectiveSeries, epTitle) = _extractEffectiveSeriesAndEpisode();
    AppDatabase.instance.recordHistory(
      ruleTitle: widget.ruleTitle ?? '未知规则',
      seriesTitle: effectiveSeries,
      episodeTitle: epTitle,
      detailUrl: widget.detailUrl ?? '',
      videoUrl: _currentTrack?.url ?? widget.videoUrl,
      mediaType: 'video',
      sourceUrl: _resolveHistorySourceUrl(),
      progress: _position.inSeconds,
      duration: _duration.inSeconds,
    );
    CloudHandoffService.instance.reportPlaybackPointer(
      seriesTitle: effectiveSeries,
      episodeTitle: epTitle,
      ruleTitle: widget.ruleTitle ?? '未知规则',
      positionSeconds: _position.inSeconds,
      durationSeconds: _duration.inSeconds,
      videoUrl: _currentTrack?.url ?? widget.videoUrl,
      detailUrl: widget.detailUrl,
    );
  }

  void _registerPlayerAgentHandle() {
    AgentMediaBridge.activeVideoMediaHandler = _handleVideoMediaCommand;
    AgentContextRegistry.instance.register(AgentPageHandle(
      token: 'player_active',
      route: '/player',
      ruleTitle: widget.ruleTitle,
      seriesTitle: widget.title,
      detailUrl: widget.detailUrl,
      episodeIndex: _currentEpIndex,
      episodeCount: widget.episodes?.length,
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
    final eps = widget.episodes;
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
