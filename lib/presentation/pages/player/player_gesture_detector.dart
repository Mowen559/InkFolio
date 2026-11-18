import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';

/// 播放器多功能触控与手势感知容器 (PlayerGestureDetector)
///
/// 专职负责（深度对齐海阔视界原生 GestureVideoPlayer 规范）：
/// 1. 单击切换控制条唤出与隐藏；
/// 2. 鼠标悬停 (Hover) 防抖唤醒控制条，排查触控误触；
/// 3. 左半屏垂直拖拽无级调节背光/屏幕亮度；
/// 4. 右半屏垂直拖拽无级调节系统/媒体音量；
/// 5. 水平拖拽智能加速度快进/快退预览与跳转；
/// 6. 三区双击交互：左侧快退 10 秒、右侧快进 10 秒、中间播放暂停；
/// 7. 长按 2.0x 倍速疾速巡航，松手自愈恢复原本倍速。
class PlayerGestureDetector extends StatefulWidget {
  final Widget child;
  final bool isLocked;
  final double screenWidth;
  final double screenHeight;
  final Duration position;
  final Duration duration;
  final double currentBrightness;
  final double currentVolume;
  final double currentPlaybackRate;
  final VoidCallback onTap;
  final VoidCallback onHoverWake;
  final ValueChanged<double> onBrightnessChanged;
  final ValueChanged<double> onVolumeChanged;
  final ValueChanged<Duration> onSeekTargetChanged;
  final ValueChanged<Duration> onSeekCommitted;
  final VoidCallback onSeekBackward10s;
  final VoidCallback onSeekForward10s;
  final VoidCallback onTogglePlayPause;
  final ValueChanged<bool> onLongPressFastForward;

  const PlayerGestureDetector({
    super.key,
    required this.child,
    required this.isLocked,
    required this.screenWidth,
    required this.screenHeight,
    required this.position,
    required this.duration,
    required this.currentBrightness,
    required this.currentVolume,
    required this.currentPlaybackRate,
    required this.onTap,
    required this.onHoverWake,
    required this.onBrightnessChanged,
    required this.onVolumeChanged,
    required this.onSeekTargetChanged,
    required this.onSeekCommitted,
    required this.onSeekBackward10s,
    required this.onSeekForward10s,
    required this.onTogglePlayPause,
    required this.onLongPressFastForward,
  });

  @override
  State<PlayerGestureDetector> createState() => _PlayerGestureDetectorState();
}

class _PlayerGestureDetectorState extends State<PlayerGestureDetector> {
  double _dragStartY = 0.0;
  double _dragStartX = 0.0;
  String _dragMode = 'none'; // 'none' | 'left' | 'right' | 'horizontal'
  double _verticalAccumulatedDelta = 0.0;
  double _horizontalAccumulatedDelta = 0.0;
  bool _isRealDragging = false;
  TapDownDetails? _doubleTapDetails;
  late Duration _seekTarget;
  bool _isLongPressing = false;

  void _handleVerticalDragStart(DragStartDetails details) {
    if (widget.isLocked) return;
    _dragStartY = details.localPosition.dy;
    _verticalAccumulatedDelta = 0.0;
    _isRealDragging = false;
    if (details.localPosition.dx < widget.screenWidth / 2) {
      _dragMode = 'left';
    } else {
      _dragMode = 'right';
    }
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    if (widget.isLocked || _dragMode == 'none') return;
    _verticalAccumulatedDelta += (details.primaryDelta ?? 0.0).abs();
    if (_verticalAccumulatedDelta < 12.0) return;
    _isRealDragging = true;
    final deltaY = _dragStartY - details.localPosition.dy;
    final ratio = deltaY / (widget.screenHeight * 0.75);

    if (_dragMode == 'left') {
      final newBrightness = (widget.currentBrightness + ratio).clamp(0.01, 1.0);
      widget.onBrightnessChanged(newBrightness);
    } else if (_dragMode == 'right') {
      final newVol = (widget.currentVolume + ratio * 100.0).clamp(0.0, 100.0);
      widget.onVolumeChanged(newVol);
    }
    _dragStartY = details.localPosition.dy;
  }

  void _handleHorizontalDragStart(DragStartDetails details) {
    if (widget.isLocked) return;
    _dragMode = 'horizontal';
    _dragStartX = details.localPosition.dx;
    _horizontalAccumulatedDelta = 0.0;
    _isRealDragging = false;
    _seekTarget = widget.position;
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    if (widget.isLocked || _dragMode != 'horizontal') return;
    _horizontalAccumulatedDelta += (details.primaryDelta ?? 0.0).abs();
    if (_horizontalAccumulatedDelta < 12.0) return;
    _isRealDragging = true;
    final deltaX = details.localPosition.dx - _dragStartX;
    final progressFactor = (deltaX.abs() > widget.screenWidth * 0.3) ? 180 : 90;
    final secondsDelta = (deltaX / widget.screenWidth * progressFactor).toInt();
    final target = widget.position + Duration(seconds: secondsDelta);
    _seekTarget = target < Duration.zero ? Duration.zero : (target > widget.duration ? widget.duration : target);
    widget.onSeekTargetChanged(_seekTarget);
  }

  void _handleDragEnd(DragEndDetails details) {
    if (_isRealDragging) {
      if (_dragMode == 'horizontal' && !widget.isLocked) {
        widget.onSeekCommitted(_seekTarget);
      }
    }
    _dragMode = 'none';
    _isRealDragging = false;
    _verticalAccumulatedDelta = 0.0;
    _horizontalAccumulatedDelta = 0.0;
  }

  void _handleDoubleTap() {
    if (widget.isLocked) return;
    final w = widget.screenWidth;
    final dx = _doubleTapDetails?.localPosition.dx ?? (w * 0.5);
    final leftBound = w * 0.28;
    final rightBound = w * 0.72;

    if (dx < leftBound) {
      widget.onSeekBackward10s();
    } else if (dx > rightBound) {
      widget.onSeekForward10s();
    } else {
      widget.onTogglePlayPause();
    }
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    if (widget.isLocked) return;
    _isLongPressing = true;
    widget.onLongPressFastForward(true);
  }

  void _handleLongPressEnd(LongPressEndDetails details) {
    if (_isLongPressing) {
      _isLongPressing = false;
      widget.onLongPressFastForward(false);
    }
  }

  void _handleLongPressCancel() {
    if (_isLongPressing) {
      _isLongPressing = false;
      widget.onLongPressFastForward(false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onHover: (event) {
        if (event.kind != PointerDeviceKind.mouse) return;
        if (widget.isLocked) return;
        widget.onHoverWake();
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        key: const ValueKey('hiker-video-surface'),
        onTap: widget.onTap,
        onDoubleTapDown: (d) => _doubleTapDetails = d,
        onDoubleTap: _handleDoubleTap,
        onLongPressStart: _handleLongPressStart,
        onLongPressEnd: _handleLongPressEnd,
        onLongPressCancel: _handleLongPressCancel,
        onVerticalDragStart: _handleVerticalDragStart,
        onVerticalDragUpdate: _handleVerticalDragUpdate,
        onVerticalDragEnd: _handleDragEnd,
        onHorizontalDragStart: _handleHorizontalDragStart,
        onHorizontalDragUpdate: _handleHorizontalDragUpdate,
        onHorizontalDragEnd: _handleDragEnd,
        child: widget.child,
      ),
    );
  }
}
