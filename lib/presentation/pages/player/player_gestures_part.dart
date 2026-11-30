part of '../player_page.dart';

/// 播放器触控手势（亮度/音量滑动、横向快进、双区快进/播停、长按 2X 倍速）与桌面滚轮调音量切片
extension _PlayerGesturesPart on _PlayerPageState {
  void _handlePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent || _isLocked || _showEpisodeDrawer) return;
    final newVol = PlayerInteractionMath.adjustVolumeByWheel(
      currentVolume: _volume,
      scrollDeltaY: event.scrollDelta.dy,
    );
    _mutateState(() {
      _volume = newVol;
      _isMuted = newVol <= 0;
    });
    _player.setVolume(newVol);
    _showOsd(text: '音量 ${newVol.toInt()}%', icon: newVol <= 0 ? Icons.volume_off : Icons.volume_up);
  }

  void _handleVerticalDragStart(DragStartDetails details, double screenWidth) {
    if (_isLocked) return;
    final screenHeight = mounted ? MediaQuery.of(context).size.height : 1080.0;
    if (!PlayerInteractionMath.isSafeVerticalGestureZone(
      localY: details.localPosition.dy,
      screenHeight: screenHeight,
    )) {
      _dragMode = 'none';
      return;
    }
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

  void _handleHorizontalDragStart(DragStartDetails details, double screenWidth) {
    if (_isLocked || !_isInitialized || !_hasRenderedFirstFrame || _resolvingSource || _duration <= Duration.zero) {
      _dragMode = 'none';
      return;
    }
    final dx = details.localPosition.dx;
    if (dx < 24.0 || dx > screenWidth - 24.0) {
      _dragMode = 'none';
      return;
    }
    _dragMode = 'horizontal';
    _dragStartX = dx;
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
    _seekTarget = PlayerInteractionMath.computeSwipeSeekTarget(
      basePosition: _position,
      deltaX: deltaX,
      screenWidth: screenWidth,
      totalDuration: _duration,
    );
    final secondsDelta = _seekTarget.inSeconds - _position.inSeconds;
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
    if (_isLocked || !_isInitialized || !_hasRenderedFirstFrame || _resolvingSource) return;
    final w = screenWidth ?? (mounted ? MediaQuery.of(context).size.width : 1080.0);
    final dx = _doubleTapDetails?.localPosition.dx ?? (w * 0.5);
    if (dx < w * 0.28) {
      _seekRelative(-10, osdText: '快退 10 秒', icon: Icons.replay_10);
      _startHideTimer();
    } else if (dx > w * 0.72) {
      _seekRelative(10, osdText: '快进 10 秒', icon: Icons.forward_10);
      _startHideTimer();
    } else {
      _togglePlayPauseWithOsd();
    }
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    if (_isLocked || !_isInitialized || !_hasRenderedFirstFrame || _resolvingSource) return;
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
