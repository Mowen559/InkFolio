import 'dart:ui' show Size;

/// 播放器进度条点击/悬停换算、边缘防误触、缩略图框缩放与手势快进纯数学工具
class PlayerInteractionMath {
  PlayerInteractionMath._();

  static const double defaultVerticalEdgeInset = 36.0;
  static const double defaultSliderInset = 12.0;
  static const double expandedSliderInset = 16.0;

  /// 根据当前滑块是否处于聚焦/拖动状态，返回 Material Slider 轨道的有效水平内缩边距
  static double effectiveSliderInset({required bool expanded}) =>
      expanded ? expandedSliderInset : defaultSliderInset;

  /// 根据指针水平偏移与轨道宽度，计算扣除滑块内缩后的归一化比例 [0.0, 1.0]
  static double normalizedSliderFraction({
    required double dx,
    required double trackWidth,
    double horizontalInset = defaultSliderInset,
  }) {
    if (trackWidth <= 0) return 0.0;
    final effectiveWidth = trackWidth - horizontalInset * 2;
    if (effectiveWidth <= 0) {
      return (dx / trackWidth).clamp(0.0, 1.0);
    }
    return ((dx - horizontalInset) / effectiveWidth).clamp(0.0, 1.0);
  }

  /// 根据进度条水平偏移与轨道宽度，计算对应的目标播放时间戳
  static Duration durationFromProgressOffset({
    required double dx,
    required double trackWidth,
    required Duration totalDuration,
    double horizontalInset = 0.0,
  }) {
    if (trackWidth <= 0 || totalDuration <= Duration.zero) {
      return Duration.zero;
    }
    final ratio = horizontalInset > 0
        ? normalizedSliderFraction(
            dx: dx,
            trackWidth: trackWidth,
            horizontalInset: horizontalInset,
          )
        : (dx / trackWidth).clamp(0.0, 1.0);
    return Duration(milliseconds: (totalDuration.inMilliseconds * ratio).round());
  }

  /// 计算缩略图预览框在进度条容器内的水平左偏移（以有效轨道位置为中心并防左右溢出）
  static double sliderPreviewLeft({
    required double fraction,
    required double trackWidth,
    required double previewWidth,
    double horizontalInset = defaultSliderInset,
  }) {
    final safeFraction = fraction.clamp(0.0, 1.0);
    final effectiveWidth = (trackWidth - horizontalInset * 2).clamp(0.0, double.infinity);
    final centerX = horizontalInset + safeFraction * effectiveWidth;
    final maxLeft = (trackWidth - previewWidth).clamp(0.0, double.infinity);
    return (centerX - previewWidth / 2).clamp(0.0, maxLeft).toDouble();
  }

  /// 在限定最大宽高内按视频/切片真实宽高比计算预览框尺寸（未知比例回退 16:9）
  static Size computePreviewBoxSize({
    required double maxWidth,
    required double maxHeight,
    double? aspectRatio,
  }) {
    final raw = (aspectRatio != null && aspectRatio.isFinite && aspectRatio > 0)
        ? aspectRatio
        : (16.0 / 9.0);
    final ratio = raw.clamp(0.35, 3.0);
    if (maxWidth / maxHeight > ratio) {
      final h = maxHeight;
      return Size((h * ratio).clamp(1.0, maxWidth), h);
    }
    final w = maxWidth;
    return Size(w, (w / ratio).clamp(1.0, maxHeight));
  }

  /// 校验纵向亮度/音量滑动起点是否避开顶部状态栏与底部系统手势区
  static bool isSafeVerticalGestureZone({
    required double localY,
    required double screenHeight,
    double edgeInset = defaultVerticalEdgeInset,
  }) {
    if (screenHeight <= edgeInset * 2) return true;
    return localY >= edgeInset && localY <= (screenHeight - edgeInset);
  }

  /// 计算横向滑动手势对应的目标进度位置
  static Duration computeSwipeSeekTarget({
    required Duration basePosition,
    required double deltaX,
    required double screenWidth,
    required Duration totalDuration,
  }) {
    if (screenWidth <= 0 || totalDuration <= Duration.zero) {
      return Duration.zero;
    }
    final progressFactor = (deltaX.abs() > screenWidth * 0.3) ? 180 : 90;
    final secondsDelta = (deltaX / screenWidth * progressFactor).toInt();
    final raw = basePosition + Duration(seconds: secondsDelta);
    if (raw < Duration.zero) return Duration.zero;
    if (raw > totalDuration) return totalDuration;
    return raw;
  }

  /// 计算桌面鼠标滚轮步进后的新音量 (0~100)
  static double adjustVolumeByWheel({
    required double currentVolume,
    required double scrollDeltaY,
    double step = 5.0,
  }) {
    if (scrollDeltaY == 0) return currentVolume.clamp(0.0, 100.0);
    final delta = scrollDeltaY < 0 ? step : -step;
    return (currentVolume + delta).clamp(0.0, 100.0);
  }
}
