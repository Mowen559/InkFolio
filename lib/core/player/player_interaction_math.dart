/// 播放器进度条点击/悬停换算、边缘防误触与手势快进纯数学工具
class PlayerInteractionMath {
  PlayerInteractionMath._();

  static const double defaultVerticalEdgeInset = 36.0;

  /// 根据进度条水平偏移与轨道宽度，计算对应的目标播放时间戳
  static Duration durationFromProgressOffset({
    required double dx,
    required double trackWidth,
    required Duration totalDuration,
  }) {
    if (trackWidth <= 0 || totalDuration <= Duration.zero) {
      return Duration.zero;
    }
    final ratio = (dx / trackWidth).clamp(0.0, 1.0);
    return Duration(milliseconds: (totalDuration.inMilliseconds * ratio).round());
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
