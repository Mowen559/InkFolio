part of '../player_page.dart';

/// 播放器触控手势、TV 遥控器空间寻焦导航、键盘快捷键与 OSD 提示切片
extension _PlayerControlsPart on _PlayerPageState {
  bool get _isFocusOnTopBar =>
      _topBackFocusNode.hasFocus || _qualityFocusNode.hasFocus || _topPipFocusNode.hasFocus ||
      _topCastFocusNode.hasFocus || _danmakuFocusNode.hasFocus || _fitFocusNode.hasFocus ||
      _moreSettingsFocusNode.hasFocus;

  Duration? _clampSeekTarget(Duration target) {
    if (_duration <= Duration.zero) return null;
    return target < Duration.zero ? Duration.zero : (target > _duration ? _duration : target);
  }

  void _seekRelative(int seconds, {String? osdText, required IconData icon}) {
    final clamped = _clampSeekTarget(_position + Duration(seconds: seconds));
    if (clamped == null) return;
    _userSeek(clamped);
    _showOsd(text: osdText ?? '${_formatDuration(clamped)} / ${_formatDuration(_duration)}', icon: icon);
  }

  void _togglePlayPauseWithOsd({bool keepControlsAwake = false}) =>
      _togglePlayPauseGuarded(keepControlsAwake: keepControlsAwake);

  void _startHideTimer([Duration duration = const Duration(seconds: 5)]) {
    _hideControlsTimer?.cancel();
    if (!_isPlaying || _showEpisodeDrawer || _settingsOverlayDepth > 0) return;
    _hideControlsTimer = Timer(duration, () {
      if (mounted &&
          _isPlaying &&
          !_showEpisodeDrawer &&
          _settingsOverlayDepth == 0 &&
          ModalRoute.of(context)?.isCurrent != false) {
        _mutateState(() {
          _showControls = false;
          _focusOnControls = false;
        });
        if (!widget.embeddedMode && _keyboardFocusNode.canRequestFocus) _keyboardFocusNode.requestFocus();
      }
    });
  }

  void _focusControls({FocusNode? defaultNode}) {
    if (!_showControls) {
      _clock.syncVisibleControls(
          currentPosition: _position, currentDuration: _duration, currentBuffer: _bufferPosition);
      _mutateState(() => _showControls = true);
    }
    _mutateState(() => _focusOnControls = true);
    _startHideTimer(const Duration(seconds: 8));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = defaultNode ?? _playPauseFocusNode;
      if (target.canRequestFocus) target.requestFocus();
    });
  }

  void _unfocusControls() {
    _mutateState(() => _focusOnControls = false);
    if (!widget.embeddedMode && _keyboardFocusNode.canRequestFocus) _keyboardFocusNode.requestFocus();
    _startHideTimer();
  }

  void _focusTopBarRightOrFallback({bool fallbackToBack = false}) {
    for (final node in [_qualityFocusNode, _topPipFocusNode, _topCastFocusNode, _danmakuFocusNode]) {
      if (node.canRequestFocus) {
        node.requestFocus();
        return;
      }
    }
    (fallbackToBack ? _topBackFocusNode : _moreSettingsFocusNode).requestFocus();
  }

  KeyEventResult _handleTopBarKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.arrowDown) {
      _progressBarFocusNode.requestFocus();
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.arrowLeft) {
      final nodes = <FocusNode>[
        _topBackFocusNode,
        if (_qualityFocusNode.canRequestFocus) _qualityFocusNode,
        if (_topPipFocusNode.canRequestFocus) _topPipFocusNode,
        if (_topCastFocusNode.canRequestFocus) _topCastFocusNode,
        _danmakuFocusNode,
        _fitFocusNode,
        _moreSettingsFocusNode,
      ].where((n) => n.context != null && n.canRequestFocus && !n.skipTraversal).toList();
      final idx = nodes.indexOf(node);
      if (idx != -1) {
        final step = key == LogicalKeyboardKey.arrowRight ? 1 : -1;
        final next = idx + step;
        if (next >= 0 && next < nodes.length && nodes[next].context != null) nodes[next].requestFocus();
      }
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }

    _startHideTimer(const Duration(seconds: 8));
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleControlBarKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _progressBarFocusNode.requestFocus();
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    _startHideTimer(const Duration(seconds: 8));
    return TvDirectionalTraversalPolicy.move(node, event);
  }

  KeyEventResult _handleProgressBarKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.arrowUp) {
      final percent = _duration.inMilliseconds > 0 ? (_position.inMilliseconds / _duration.inMilliseconds) : 0.0;
      if (percent < 0.5) {
        _topBackFocusNode.requestFocus();
      } else {
        _focusTopBarRightOrFallback(fallbackToBack: true);
      }
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _playPauseFocusNode.requestFocus();
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.mediaRewind) {
      _seekRelative(-10, icon: Icons.fast_rewind);
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.mediaFastForward) {
      _seekRelative(10, icon: Icons.fast_forward);
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (TvRemoteKeyMapper.isSelectKey(key)) {
      if (event is KeyDownEvent) _togglePlayPauseWithOsd(keepControlsAwake: true);
      return KeyEventResult.handled;
    }

    _startHideTimer(const Duration(seconds: 8));
    return KeyEventResult.ignored;
  }

  void _handleRootKeyEvent(KeyEvent event) {
    if (_settingsOverlayDepth > 0 || ModalRoute.of(context)?.isCurrent == false) return;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return;
    final key = event.logicalKey;
    final isRepeat = event is KeyRepeatEvent;
    final isRepeatableKey = key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.mediaRewind ||
        key == LogicalKeyboardKey.mediaFastForward;
    if (isRepeat && !isRepeatableKey) return;
    final isSlacker = !widget.embeddedMode && WindowService.isWindows && CompactWindowController.instance.isSlackerMini;
    if (PlayerLockAndSwitchHelper.shouldBlockKeyWhenLocked(
      isLocked: _isLocked,
      key: key,
      isSlackerMiniActive: isSlacker,
      isBackKey: TvRemoteKeyMapper.isBackKey(key),
    )) {
      _showOsd(text: '屏幕已锁定，请先解锁', icon: Icons.lock_outline_rounded);
      return;
    }

    if (_showEpisodeDrawer) {
      if (TvRemoteKeyMapper.isBackKey(key)) {
        _closeEpisodeDrawerAndRestoreFocus();
      }
      return;
    }

    if (TvRemoteKeyMapper.isPlayPauseTrigger(key)) {
      if (!_showControls) {
        _focusControls(defaultNode: _playPauseFocusNode);
      } else if (!_focusOnControls) {
        _togglePlayPauseWithOsd();
      }
    } else if (key == LogicalKeyboardKey.mediaPlay) {
      if (_blockIfTogetherMemberLocked()) return;
      _claimVideoForUserPlayback();
      _player.play();
      TogetherPlaybackCoordinator.instance
          .onHostLocalVideoEvent(action: 'PLAY', positionMs: _position.inMilliseconds, playing: true);
      _showOsd(text: '播放', icon: Icons.play_arrow);
      _startHideTimer();
    } else if (key == LogicalKeyboardKey.mediaPause) {
      if (_blockIfTogetherMemberLocked()) return;
      _player.pause();
      TogetherPlaybackCoordinator.instance
          .onHostLocalVideoEvent(action: 'PAUSE', positionMs: _position.inMilliseconds, playing: false);
      _showOsd(text: '暂停', icon: Icons.pause);
      _hideControlsTimer?.cancel();
    } else if (TvRemoteKeyMapper.isMenuKey(key)) {
      if (_episodes != null && _episodes!.isNotEmpty) _openEpisodeDrawer();
    } else if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.mediaRewind) {
      if (_showControls && _focusOnControls) return;
      _seekRelative(-10, osdText: '快退 10 秒', icon: Icons.fast_rewind);
      _startHideTimer();
    } else if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.mediaFastForward) {
      if (_showControls && _focusOnControls) return;
      _seekRelative(10, osdText: '快进 10 秒', icon: Icons.fast_forward);
      _startHideTimer();
    } else if (TvRemoteKeyMapper.isPreviousEpisodeKey(key)) {
      final index = widget.detailExtra?['__isLiveChannelQueue'] == true
          ? PlayerLiveChannelQueueHelper.adjacentIndex(_episodes, _currentEpIndex, -1)
          : (_currentEpIndex > 0 ? _currentEpIndex - 1 : -1);
      if (index >= 0) {
        _switchEpisode(index);
      }
    } else if (TvRemoteKeyMapper.isNextEpisodeKey(key)) {
      final index = widget.detailExtra?['__isLiveChannelQueue'] == true
          ? PlayerLiveChannelQueueHelper.adjacentIndex(_episodes, _currentEpIndex, 1)
          : (_episodes != null && _currentEpIndex + 1 < _episodes!.length ? _currentEpIndex + 1 : -1);
      if (index >= 0) {
        _switchEpisode(index);
      }
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _handleRootArrowUp();
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _handleRootArrowDown();
    } else if (key == LogicalKeyboardKey.keyM) {
      _toggleMute();
    } else if (key == LogicalKeyboardKey.keyD) {
      _setDanmakuEnabled(!_danmakuEnabled);
      _showOsd(
          text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭', icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled);
    } else if (key == LogicalKeyboardKey.keyF || key == LogicalKeyboardKey.f11) {
      _setFullscreen(!_isFullscreen);
    } else if (TvRemoteKeyMapper.isBackKey(key)) {
      if (!widget.embeddedMode && WindowService.isWindows && CompactWindowController.instance.isSlackerMini) {
        unawaited(CompactWindowController.instance.exitSlackerMini());
        return;
      }
      if (widget.embeddedMode) {
        if (_showEpisodeDrawer) {
          _closeEpisodeDrawerAndRestoreFocus();
        } else {
          widget.onEmbeddedBack?.call();
        }
      } else if (_handleBackAction() && mounted) {
        if (widget.returnSessionOnPop) { unawaited(_popReturningFullscreenSession()); } else { Navigator.of(context).pop(); }
      }
    }
  }

  void _handleRootArrowUp() {
    if (_showControls) {
      if (_isFocusOnTopBar) {
        _startHideTimer(const Duration(seconds: 8));
      } else if (_progressBarFocusNode.hasFocus) {
        final percent = _duration.inMilliseconds > 0 ? (_position.inMilliseconds / _duration.inMilliseconds) : 0.0;
        if (percent < 0.5) {
          _topBackFocusNode.requestFocus();
        } else {
          _focusTopBarRightOrFallback(fallbackToBack: true);
        }
        _startHideTimer(const Duration(seconds: 8));
      } else {
        _progressBarFocusNode.requestFocus();
        _startHideTimer(const Duration(seconds: 8));
      }
      return;
    }
    final newVol = (_volume + 10.0).clamp(0.0, 100.0);
    _mutateState(() => _volume = newVol);
    _player.setVolume(newVol);
    _showOsd(text: '音量 ${newVol.toInt()}%', icon: Icons.volume_up);
    _startHideTimer();
  }

  void _handleRootArrowDown() {
    if (!_showControls) {
      if (!DeviceProfile.isTv(context)) {
        final newVol = (_volume - 10.0).clamp(0.0, 100.0);
        _mutateState(() {
          _volume = newVol;
          _isMuted = newVol <= 0;
        });
        _player.setVolume(newVol);
        _showOsd(text: '音量 ${newVol.toInt()}%', icon: newVol <= 0 ? Icons.volume_off : Icons.volume_down);
        return;
      }
      _focusControls(defaultNode: _playPauseFocusNode);
      return;
    }
    (_isFocusOnTopBar ? _progressBarFocusNode : _playPauseFocusNode).requestFocus();
    _startHideTimer(const Duration(seconds: 8));
  }

  void _cyclePlaybackRate() {
    const rates = [0.75, 1.0, 1.25, 1.5, 2.0, 3.0];
    final idx = rates.indexOf(_playbackRate);
    final nextRate = (idx == -1 || idx >= rates.length - 1) ? rates.first : rates[idx + 1];
    _mutateState(() => _playbackRate = nextRate);
    unawaited(_applyPlaybackRate(nextRate));
    _showOsd(text: '${nextRate}x 倍速', icon: Icons.speed);
  }

  void _cycleQualityTrack() {
    if (_m3u8Tracks.isEmpty) return;
    final curIdx = _m3u8Tracks.indexWhere((t) => t.url == _currentTrack?.url);
    final nextIdx = (curIdx == -1 || curIdx >= _m3u8Tracks.length - 1) ? 0 : curIdx + 1;
    _switchTrack(_m3u8Tracks[nextIdx]);
  }

  void _cycleFitMode() => _applyFitMode(PlayerVideoFitHelper.nextMode(_fitMode));

  void _toggleControls() {
    final now = DateTime.now();
    if (now.difference(_lastToggleTime).inMilliseconds < 250) return;
    _lastToggleTime = now;

    if (_showEpisodeDrawer) {
      _mutateState(() => _showEpisodeDrawer = false);
      _startHideTimer();
      return;
    }
    if (!_showControls) {
      _clock.syncVisibleControls(
          currentPosition: _position, currentDuration: _duration, currentBuffer: _bufferPosition);
    }
    _mutateState(() => _showControls = !_showControls);
    if (_showControls) {
      _startHideTimer(_isLocked ? const Duration(seconds: 3) : const Duration(seconds: 5));
    } else {
      _hideControlsTimer?.cancel();
    }
  }

  void _showOsd({required String text, IconData? icon}) {
    _mutateState(() {
      _osdPrompt = text;
      _osdIcon = icon;
    });
    _osdTimer?.cancel();
    _osdTimer = Timer(const Duration(milliseconds: 1400), () {
      if (mounted) {
        _mutateState(() {
          _osdPrompt = null;
          _osdIcon = null;
        });
      }
    });
  }

  void _toggleMute() {
    if (_isMuted || _volume <= 0) {
      final restored = _volumeBeforeMute > 0 ? _volumeBeforeMute : 80.0;
      _mutateState(() {
        _isMuted = false;
        _volume = restored;
      });
      _player.setVolume(restored);
      _showOsd(text: '取消静音 (${restored.toInt()}%)', icon: Icons.volume_up);
    } else {
      _volumeBeforeMute = _volume;
      _mutateState(() {
        _isMuted = true;
        _volume = 0.0;
      });
      _player.setVolume(0.0);
      _showOsd(text: '已静音', icon: Icons.volume_off);
    }
    _startHideTimer();
  }

  void _closeEpisodeDrawerAndRestoreFocus() {
    if (!_showEpisodeDrawer) return;
    _mutateState(() {
      _showEpisodeDrawer = false;
      _isBatchDownloadMode = false;
    });
    _startHideTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_showControls && _episodesFocusNode.canRequestFocus) {
        _episodesFocusNode.requestFocus();
      } else if (_keyboardFocusNode.canRequestFocus) {
        _keyboardFocusNode.requestFocus();
      }
    });
  }

  bool _handleBackAction() {
    if (!widget.embeddedMode && WindowService.isWindows && CompactWindowController.instance.isSlackerMini) {
      unawaited(CompactWindowController.instance.exitSlackerMini());
      return false;
    }
    if (_showEpisodeDrawer) {
      _closeEpisodeDrawerAndRestoreFocus();
      return false;
    }
    if (widget.embeddedMode || !_hasRenderedFirstFrame || _playbackError != null) {
      return true;
    }
    if (_showControls) {
      if (_focusOnControls) {
        _unfocusControls();
        return false;
      }
      _mutateState(() {
        _showControls = false;
        _focusOnControls = false;
      });
      _hideControlsTimer?.cancel();
      if (_keyboardFocusNode.canRequestFocus) _keyboardFocusNode.requestFocus();
      return false;
    }
    if (_isFullscreen) {
      _setFullscreen(false);
      return false;
    }
    return true;
  }

  void _switchEpisode(int index, {Duration? initialPosition}) {
    _prepareSourceSwitch(isNewEpisode: true);
    _currentBackupIndex = 0;
    _resetEpisodeRecoveryState();
    _manualQualityLocked = false;
    _stallDowngradedThisEpisode = false;
    final eps = _episodes;
    if (eps == null || index < 0 || index >= eps.length) return;
    _claimVideoForUserPlayback();
    final ep = eps[index];
    final newUrl = ep['url'] ?? '';
    if (newUrl.isEmpty) return;

    final nextKey = _danmakuEpisodeKeyFor(index);
    final isNewEpisode = index != _currentEpIndex || !_danmakuCoordinator.isSameEpisodeKey(nextKey);
    if (isNewEpisode) _danmakuCoordinator.resetForNewEpisode(nextKey);

    _mutateState(() {
      _currentEpIndex = index;
      _videoUrlOverride = newUrl;
      if (_effectiveSourceUrl == null ||
          !_effectiveSourceUrl!.trimLeft().startsWith('{') ||
          !_effectiveSourceUrl!.contains('deep-dsl-v1')) _sourceUrlOverride = newUrl;
      if (widget.detailExtra?['__isLiveChannelQueue'] != true) _showEpisodeDrawer = false;
      _dismissAutoNext = false;
      _playbackError = null;
      _position = Duration.zero;
      _duration = Duration.zero;
      _bufferPosition = Duration.zero;
      if (isNewEpisode) {
        _danmakuList = [];
        _danmakuSourceLabel = null;
      }
      _pendingResumePosition = null;
      _initialResumeTarget = null;
      _isResumePending = false;
      _hasAppliedResume = false;
      _firstShortDurationAt = null;
      _hasRenderedFirstFrame = false;
    });
    _syncAutoPipPolicy();
    _clock.reset();
    _skipController.resetForNewEpisode(); _extMediaController.resetForNewEpisode(); unawaited(_prepareExternalMedia());
    _avTrackController.resetForNewEpisode();
    _pendingRuleSubtitles = const [];
    _showOsd(text: '正在切换: ${ep['title'] ?? '第${index + 1}集'}');
    widget.onEpisodeChanged?.call(index);
    AgentContextRegistry.instance.updateMetadata('player_active', episodeIndex: index);
    NativeAgentBridge.instance.updateMediaSession(
      title: _displayFullTitle,
      subtitle: widget.ruleTitle ?? '',
      isPlaying: true,
      positionMs: 0,
      durationMs: 0,
    );
    _initPlayer(newUrl, inheritPosition: initialPosition);
  }
}
