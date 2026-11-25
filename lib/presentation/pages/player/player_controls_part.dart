part of '../player_page.dart';

/// 播放器触控手势、TV 遥控器空间寻焦导航、键盘快捷键与 OSD 提示切片
extension _PlayerControlsPart on _PlayerPageState {
  void _startHideTimer([Duration duration = const Duration(seconds: 5)]) {
    _hideControlsTimer?.cancel();
    if (!_isPlaying || _showEpisodeDrawer) return;
    _hideControlsTimer = Timer(duration, () {
      if (mounted && _isPlaying && !_showEpisodeDrawer) {
        _mutateState(() {
          _showControls = false;
          _focusOnControls = false;
        });
        if (_keyboardFocusNode.canRequestFocus) {
          _keyboardFocusNode.requestFocus();
        }
      }
    });
  }

  void _focusControls({FocusNode? defaultNode}) {
    if (!_showControls) _mutateState(() => _showControls = true);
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
    if (_keyboardFocusNode.canRequestFocus) _keyboardFocusNode.requestFocus();
    _startHideTimer();
  }

  void _focusTopBarRightOrFallback({bool fallbackToBack = false}) {
    if (_topPipFocusNode.canRequestFocus) {
      _topPipFocusNode.requestFocus();
    } else if (_topCastFocusNode.canRequestFocus) {
      _topCastFocusNode.requestFocus();
    } else if (_danmakuFocusNode.canRequestFocus) {
      _danmakuFocusNode.requestFocus();
    } else {
      (fallbackToBack ? _topBackFocusNode : _moreSettingsFocusNode).requestFocus();
    }
  }

  KeyEventResult _handleTopBarKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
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

    if (key == LogicalKeyboardKey.arrowRight) {
      if (node == _topBackFocusNode) {
        _focusTopBarRightOrFallback();
      } else if (node == _topPipFocusNode) {
        _topCastFocusNode.requestFocus();
      } else if (node == _topCastFocusNode) {
        _danmakuFocusNode.requestFocus();
      } else if (node == _danmakuFocusNode) {
        _fitFocusNode.requestFocus();
      } else if (node == _fitFocusNode) {
        _moreSettingsFocusNode.requestFocus();
      } else if (node == _moreSettingsFocusNode) {
        _topBackFocusNode.requestFocus();
      }
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }

    if (key == LogicalKeyboardKey.arrowLeft) {
      if (node == _moreSettingsFocusNode) {
        _fitFocusNode.requestFocus();
      } else if (node == _fitFocusNode) {
        _danmakuFocusNode.requestFocus();
      } else if (node == _danmakuFocusNode) {
        _topCastFocusNode.requestFocus();
      } else if (node == _topCastFocusNode) {
        (_topPipFocusNode.canRequestFocus ? _topPipFocusNode : _topBackFocusNode).requestFocus();
      } else if (node == _topPipFocusNode) {
        _topBackFocusNode.requestFocus();
      } else if (node == _topBackFocusNode) {
        _moreSettingsFocusNode.requestFocus();
      }
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }

    _startHideTimer(const Duration(seconds: 8));
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleControlBarKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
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
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleProgressBarKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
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
      final target = _position - const Duration(seconds: 10);
      final clamped = target < Duration.zero ? Duration.zero : target;
      _userSeek(clamped);
      _showOsd(text: '${_formatDuration(clamped)} / ${_formatDuration(_duration)}', icon: Icons.fast_rewind);
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.mediaFastForward) {
      final target = _position + const Duration(seconds: 10);
      final clamped = target > _duration ? _duration : target;
      _userSeek(clamped);
      _showOsd(text: '${_formatDuration(clamped)} / ${_formatDuration(_duration)}', icon: Icons.fast_forward);
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      _player.playOrPause();
      _showOsd(text: _isPlaying ? '暂停' : '播放', icon: _isPlaying ? Icons.pause : Icons.play_arrow);
      _startHideTimer(const Duration(seconds: 8));
      return KeyEventResult.handled;
    }

    _startHideTimer(const Duration(seconds: 8));
    return KeyEventResult.ignored;
  }

  void _handleRootKeyEvent(KeyEvent event) {
    if (event is! KeyDownEvent) return;
    final key = event.logicalKey;

    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.keyK ||
        key == LogicalKeyboardKey.mediaPlayPause) {
      if (!_showControls) {
        _focusControls(defaultNode: _playPauseFocusNode);
      } else if (!_focusOnControls) {
        _player.playOrPause();
        _showOsd(text: _isPlaying ? '暂停' : '播放', icon: _isPlaying ? Icons.pause : Icons.play_arrow);
        if (!_isPlaying) {
          _hideControlsTimer?.cancel();
        } else {
          _startHideTimer();
        }
      }
    } else if (key == LogicalKeyboardKey.mediaPlay) {
      _player.play();
      _showOsd(text: '播放', icon: Icons.play_arrow);
      _startHideTimer();
    } else if (key == LogicalKeyboardKey.mediaPause) {
      _player.pause();
      _showOsd(text: '暂停', icon: Icons.pause);
      _hideControlsTimer?.cancel();
    } else if (key == LogicalKeyboardKey.contextMenu) {
      if (widget.episodes != null && widget.episodes!.isNotEmpty) _openEpisodeDrawer();
    } else if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.mediaRewind) {
      if (_showControls) return;
      final target = _position - const Duration(seconds: 10);
      _userSeek(target < Duration.zero ? Duration.zero : target);
      _showOsd(text: '快退 10 秒', icon: Icons.fast_rewind);
      _startHideTimer();
    } else if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.mediaFastForward) {
      if (_showControls) return;
      final target = _position + const Duration(seconds: 10);
      _userSeek(target > _duration ? _duration : target);
      _showOsd(text: '快进 10 秒', icon: Icons.fast_forward);
      _startHideTimer();
    } else if ((key == LogicalKeyboardKey.bracketLeft || key == LogicalKeyboardKey.mediaTrackPrevious) &&
        _currentEpIndex > 0) {
      _switchEpisode(_currentEpIndex - 1);
    } else if ((key == LogicalKeyboardKey.bracketRight || key == LogicalKeyboardKey.mediaTrackNext) &&
        widget.episodes != null &&
        _currentEpIndex + 1 < widget.episodes!.length) {
      _switchEpisode(_currentEpIndex + 1);
    } else if (key == LogicalKeyboardKey.arrowUp) {
      _handleRootArrowUp();
    } else if (key == LogicalKeyboardKey.arrowDown) {
      _handleRootArrowDown();
    } else if (key == LogicalKeyboardKey.keyM) {
      _toggleMute();
    } else if (key == LogicalKeyboardKey.keyD) {
      _mutateState(() => _danmakuEnabled = !_danmakuEnabled);
      _showOsd(text: _danmakuEnabled ? '弹幕已开启' : '弹幕已关闭', icon: _danmakuEnabled ? Icons.comment : Icons.comments_disabled);
    } else if (key == LogicalKeyboardKey.keyF || key == LogicalKeyboardKey.f11) {
      _setFullscreen(!_isFullscreen);
    } else if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      if (_handleBackAction()) Navigator.maybePop(context);
    }
  }

  void _handleRootArrowUp() {
    if (_showControls) {
      final isAlreadyOnTopBar = _topBackFocusNode.hasFocus ||
          _topPipFocusNode.hasFocus ||
          _topCastFocusNode.hasFocus ||
          _danmakuFocusNode.hasFocus ||
          _fitFocusNode.hasFocus ||
          _moreSettingsFocusNode.hasFocus;
      if (isAlreadyOnTopBar) {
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
      _focusControls(defaultNode: _playPauseFocusNode);
      return;
    }
    final isOnTopBar = _topBackFocusNode.hasFocus ||
        _topPipFocusNode.hasFocus ||
        _topCastFocusNode.hasFocus ||
        _danmakuFocusNode.hasFocus ||
        _fitFocusNode.hasFocus ||
        _moreSettingsFocusNode.hasFocus;
    if (isOnTopBar) {
      _progressBarFocusNode.requestFocus();
    } else {
      _playPauseFocusNode.requestFocus();
    }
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

  void _cycleFitMode() {
    _mutateState(() {
      if (_fitMode == BoxFit.contain) {
        _fitMode = BoxFit.cover;
        _showOsd(text: '铺满裁剪消除黑边', icon: Icons.aspect_ratio);
      } else if (_fitMode == BoxFit.cover) {
        _fitMode = BoxFit.fill;
        _showOsd(text: '强制拉伸', icon: Icons.aspect_ratio);
      } else {
        _fitMode = BoxFit.contain;
        _showOsd(text: '默认比例保持黑边', icon: Icons.aspect_ratio);
      }
    });
  }

  void _toggleControls() {
    final now = DateTime.now();
    if (now.difference(_lastToggleTime).inMilliseconds < 250) return;
    _lastToggleTime = now;

    if (_showEpisodeDrawer) {
      _mutateState(() => _showEpisodeDrawer = false);
      _startHideTimer();
      return;
    }
    if (_isLocked) {
      _mutateState(() => _showControls = !_showControls);
      return;
    }
    _mutateState(() => _showControls = !_showControls);
    if (_showControls) {
      _startHideTimer();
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

  bool _handleBackAction() {
    if (_showEpisodeDrawer) {
      _mutateState(() {
        _showEpisodeDrawer = false;
        _isBatchDownloadMode = false;
      });
      _startHideTimer();
      return false;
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

  void _handleVerticalDragStart(DragStartDetails details, double screenWidth) {
    if (_isLocked) return;
    _dragStartY = details.localPosition.dy;
    _verticalAccumulatedDelta = 0.0;
    _isRealDragging = false;
    _dragMode = details.localPosition.dx < screenWidth / 2 ? 'left' : 'right';
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details, double screenHeight) {
    if (_isLocked || _dragMode == 'none') return;
    _verticalAccumulatedDelta += (details.primaryDelta ?? 0.0).abs();
    if (_verticalAccumulatedDelta < 12.0) return;
    _isRealDragging = true;
    final deltaY = _dragStartY - details.localPosition.dy;
    final ratio = deltaY / (screenHeight * 0.75);

    if (_dragMode == 'left') {
      final newBrightness = (_brightness + ratio).clamp(0.01, 1.0);
      _mutateState(() => _brightness = newBrightness);
      if (!kIsWeb && Platform.isAndroid) {
        _PlayerPageState._windowChannel.invokeMethod('setBrightness', {'brightness': newBrightness}).catchError((_) {});
      }
      _showOsd(text: '亮度 ${(newBrightness * 100).toInt()}%', icon: Icons.brightness_6);
    } else if (_dragMode == 'right') {
      final newVol = (_volume + ratio * 100.0).clamp(0.0, 100.0);
      _volume = newVol;
      _player.setVolume(newVol);
      _showOsd(text: '音量 ${newVol.toInt()}%', icon: newVol == 0 ? Icons.volume_off : Icons.volume_up);
    }
    _dragStartY = details.localPosition.dy;
  }

  void _handleHorizontalDragStart(DragStartDetails details) {
    if (_isLocked) return;
    _dragMode = 'horizontal';
    _dragStartX = details.localPosition.dx;
    _horizontalAccumulatedDelta = 0.0;
    _isRealDragging = false;
    _seekTarget = _position;
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details, double screenWidth) {
    if (_isLocked || _dragMode != 'horizontal') return;
    _horizontalAccumulatedDelta += (details.primaryDelta ?? 0.0).abs();
    if (_horizontalAccumulatedDelta < 12.0) return;
    _isRealDragging = true;
    final deltaX = details.localPosition.dx - _dragStartX;
    final progressFactor = (deltaX.abs() > screenWidth * 0.3) ? 180 : 90;
    final secondsDelta = (deltaX / screenWidth * progressFactor).toInt();
    final target = _position + Duration(seconds: secondsDelta);
    _seekTarget = target < Duration.zero ? Duration.zero : (target > _duration ? _duration : target);
    final sign = secondsDelta >= 0 ? '+' : '';
    _showOsd(
      text: '[$sign$secondsDelta秒] ${_formatDuration(_seekTarget)} / ${_formatDuration(_duration)}',
      icon: secondsDelta >= 0 ? Icons.fast_forward : Icons.fast_rewind,
    );
  }

  void _handleDragEnd(DragEndDetails details) {
    if (_isRealDragging) {
      if (_dragMode == 'horizontal' && !_isLocked) _userSeek(_seekTarget);
      _startHideTimer();
    }
    _dragMode = 'none';
    _isRealDragging = false;
    _verticalAccumulatedDelta = 0.0;
    _horizontalAccumulatedDelta = 0.0;
  }

  void _handleDoubleTap([double? screenWidth]) {
    if (_isLocked) return;
    final w = screenWidth ?? (mounted ? MediaQuery.of(context).size.width : 1080.0);
    final dx = _doubleTapDetails?.localPosition.dx ?? (w * 0.5);
    if (dx < w * 0.28) {
      final target = _position - const Duration(seconds: 10);
      _userSeek(target < Duration.zero ? Duration.zero : target);
      _showOsd(text: '快退 10 秒', icon: Icons.replay_10);
      _startHideTimer();
    } else if (dx > w * 0.72) {
      final target = _position + const Duration(seconds: 10);
      _userSeek(target > _duration ? _duration : target);
      _showOsd(text: '快进 10 秒', icon: Icons.forward_10);
      _startHideTimer();
    } else {
      _player.playOrPause();
      _showOsd(text: _isPlaying ? '暂停' : '播放', icon: _isPlaying ? Icons.pause : Icons.play_arrow);
      if (!_isPlaying) {
        _hideControlsTimer?.cancel();
      } else {
        _startHideTimer();
      }
    }
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    if (_isLocked) return;
    _isLongPressing2x = true;
    unawaited(_applyPlaybackRate(2.0));
    _showOsd(text: '2.0X 倍速播放中', icon: Icons.speed);
  }

  void _handleLongPressEnd(LongPressEndDetails details) {
    if (_isLongPressing2x) {
      _isLongPressing2x = false;
      unawaited(_applyPlaybackRate());
      _showOsd(text: '恢复播放 (${_playbackRate}X)', icon: Icons.play_arrow);
    }
  }

  void _handleLongPressCancel() {
    if (_isLongPressing2x) {
      _isLongPressing2x = false;
      unawaited(_applyPlaybackRate());
    }
  }
}
