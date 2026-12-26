part of '../player_page.dart';

/// 播放器触控手势（双指自由缩放/平移、亮度/音量滑动、横向快进、双区快进/播停、长按 2X 倍速）与桌面滚轮调音量切片
extension _PlayerGesturesPart on _PlayerPageState {
  void _handlePointerDown(PointerDownEvent event) {
    _pinchZoom.activePointers.add(event.pointer);
  }

  void _handlePointerUp(PointerUpEvent event) {
    _pinchZoom.activePointers.remove(event.pointer);
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    _pinchZoom.activePointers.remove(event.pointer);
  }

  void _applyFitMode(BoxFit next) {
    _mutateState(() {
      _fitMode = next;
      _pinchZoom.reset();
    });
    _showOsd(text: PlayerVideoFitHelper.osdLabelOf(next), icon: Icons.aspect_ratio);
  }

  void _resetPinchZoom() {
    if (!_pinchZoom.reset()) return;
    _mutateState(() {});
    _showOsd(text: PlayerVideoFitHelper.formatZoomOsd(1.0), icon: Icons.aspect_ratio);
    _startHideTimer();
  }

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

  void _handleScaleStart(ScaleStartDetails details, double viewWidth, double viewHeight) {
    if (_isLocked) {
      _dragMode = 'none';
      return;
    }
    _dragStartX = details.localFocalPoint.dx;
    _dragStartY = details.localFocalPoint.dy;
    _verticalAccumulatedDelta = 0.0;
    _horizontalAccumulatedDelta = 0.0;
    _isRealDragging = false;
    _seekTarget = _position;
    if (_pinchZoom.hasMultiTouch || details.pointerCount >= 2) {
      _dragMode = 'pinch';
      _pinchZoom.beginPinch(details.localFocalPoint, 1.0);
      _hideControlsTimer?.cancel();
      return;
    }
    _dragMode = _pinchZoom.isZoomed ? 'pan' : 'none';
  }

  void _handleScaleUpdate(ScaleUpdateDetails details, double viewWidth, double viewHeight) {
    if (_isLocked) return;
    final viewport = Size(viewWidth, viewHeight);
    if (_pinchZoom.hasMultiTouch || details.pointerCount >= 2) {
      if (_dragMode != 'pinch') {
        _dragMode = 'pinch';
        _isRealDragging = false;
        _pinchZoom.beginPinch(details.localFocalPoint, details.scale);
      }
      _pinchZoom.updatePinch(
        currentFocal: details.localFocalPoint,
        rawScale: details.scale,
        viewport: viewport,
      );
      _hideControlsTimer?.cancel();
      _mutateState(() {});
      _showOsd(
        text: PlayerVideoFitHelper.formatZoomOsd(_pinchZoom.scale),
        icon: _pinchZoom.isZoomed ? Icons.zoom_in_rounded : Icons.aspect_ratio,
      );
      return;
    }
    if (_dragMode == 'pinch') return;
    if (_dragMode == 'pan' || _pinchZoom.isZoomed) {
      _dragMode = 'pan';
      _isRealDragging = true;
      _pinchZoom.panBy(details.focalPointDelta, viewport);
      _hideControlsTimer?.cancel();
      _mutateState(() {});
      return;
    }
    _handleSingleFingerDrag(details, viewWidth, viewHeight);
  }

  void _handleSingleFingerDrag(ScaleUpdateDetails details, double viewWidth, double viewHeight) {
    final delta = details.focalPointDelta;
    if (_dragMode == 'none') {
      _horizontalAccumulatedDelta += delta.dx.abs();
      _verticalAccumulatedDelta += delta.dy.abs();
      if (_horizontalAccumulatedDelta < 12.0 && _verticalAccumulatedDelta < 12.0) return;
      if (_horizontalAccumulatedDelta > _verticalAccumulatedDelta) {
        final canSeek = _isInitialized && _hasRenderedFirstFrame && !_resolvingSource && _duration > Duration.zero;
        final safeEdge = _dragStartX >= 24.0 && _dragStartX <= viewWidth - 24.0;
        _dragMode = (canSeek && safeEdge) ? 'horizontal' : 'blocked';
        _seekTarget = _position;
      } else {
        final safeVertical = PlayerInteractionMath.isSafeVerticalGestureZone(
          localY: _dragStartY,
          screenHeight: viewHeight,
        );
        _dragMode = safeVertical ? (_dragStartX < viewWidth / 2 ? 'left' : 'right') : 'blocked';
      }
    }
    if (_dragMode == 'blocked' || _dragMode == 'none') return;
    _isRealDragging = true;
    if (_dragMode == 'horizontal') {
      final deltaX = details.localFocalPoint.dx - _dragStartX;
      _seekTarget = PlayerInteractionMath.computeSwipeSeekTarget(
        basePosition: _position,
        deltaX: deltaX,
        screenWidth: viewWidth,
        totalDuration: _duration,
      );
      final secondsDelta = _seekTarget.inSeconds - _position.inSeconds;
      final sign = secondsDelta >= 0 ? '+' : '';
      _showOsd(
        text: '[$sign$secondsDelta秒] ${_formatDuration(_seekTarget)} / ${_formatDuration(_duration)}',
        icon: secondsDelta >= 0 ? Icons.fast_forward : Icons.fast_rewind,
      );
      return;
    }
    final ratio = (-delta.dy) / (viewHeight * 0.75);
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
  }

  void _handleScaleEnd(ScaleEndDetails details, double viewWidth, double viewHeight) {
    final viewport = Size(viewWidth, viewHeight);
    if (_dragMode == 'pinch') {
      final settled = _pinchZoom.endPinch(viewport);
      _mutateState(() {});
      _showOsd(
        text: PlayerVideoFitHelper.formatZoomOsd(settled),
        icon: settled <= PlayerVideoFitHelper.minScale ? Icons.aspect_ratio : Icons.zoom_in_rounded,
      );
      _startHideTimer();
    } else if (_dragMode == 'pan') {
      _pinchZoom.clampPan(viewport);
      _startHideTimer();
    } else if (_isRealDragging) {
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
