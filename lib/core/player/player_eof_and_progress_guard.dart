/// 流媒体早产 EOF 拦截与多轮自愈进度锚点守护（纯逻辑模块，便于单测）
class PlayerEofAndProgressGuard {
  static const int maxEarlyEofRetries = 3;
  static const Duration shortDurationResumeGracePeriod = Duration(seconds: 8);

  int earlyEofRetryCount = 0;
  Duration lastValidPosition = Duration.zero;
  Duration? _lastEofJumpTarget;
  bool _manualSeekProgressResetAllowed = false;
  int _backwardJumpStreak = 0;

  void resetForNewEpisode() {
    earlyEofRetryCount = 0;
    lastValidPosition = Duration.zero;
    _lastEofJumpTarget = null;
    _manualSeekProgressResetAllowed = false;
    _backwardJumpStreak = 0;
  }

  void resetRetryCountOnly() {
    earlyEofRetryCount = 0;
    _lastEofJumpTarget = null;
  }

  /// 仅在非恢复瞬态、且非向零归位抖动时推进有效播放进度锚点
  void recordPosition(
    Duration pos, {
    required bool isRecovering,
    required bool isResolving,
    required bool isResumePending,
  }) {
    if (isRecovering || isResolving || isResumePending) return;
    if (pos <= const Duration(seconds: 1) &&
        lastValidPosition > const Duration(seconds: 3)) {
      return;
    }
    if (lastValidPosition > const Duration(seconds: 10) &&
        pos < const Duration(seconds: 5)) {
      return;
    }
    if (pos > lastValidPosition) {
      lastValidPosition = pos;
    }
    final jumpTarget = _lastEofJumpTarget;
    if (jumpTarget != null && (pos - jumpTarget).inSeconds >= 8) {
      resetRetryCountOnly();
    }
  }

  void recordManualSeek(Duration target) {
    lastValidPosition = target;
    _manualSeekProgressResetAllowed = true;
    _backwardJumpStreak = 0;
  }

  /// 全段单调防回跳守卫：非用户手动拖进度条时，拦截广告断层/PTS 复位造成的任意大跨度回跳（含 ≥ 5s 回跳）；
  /// 若底层连续上报 5 次稳定低位坐标则放行以防死锁。
  bool shouldIgnoreTransientBackwardPosition(
    Duration pos, {
    required bool isUserSeeking,
  }) {
    if (isUserSeeking || _manualSeekProgressResetAllowed) {
      _backwardJumpStreak = 0;
      return false;
    }
    if (lastValidPosition <= const Duration(seconds: 10) ||
        pos >= lastValidPosition - const Duration(seconds: 5)) {
      _backwardJumpStreak = 0;
      return false;
    }
    _backwardJumpStreak++;
    if (_backwardJumpStreak <= 4) {
      return true;
    }
    _backwardJumpStreak = 0;
    return false;
  }

  bool consumeManualSeekProgressResetPermission() {
    final allowed = _manualSeekProgressResetAllowed;
    _manualSeekProgressResetAllowed = false;
    return allowed;
  }

  /// 未经用户显式后退 seek 时，禁止广告断层上报的低位坐标覆写更高历史断点
  bool shouldBlockBackwardHistoryOverwrite(Duration currentPosition) {
    if (_manualSeekProgressResetAllowed) return false;
    return lastValidPosition > const Duration(seconds: 10) &&
        currentPosition < lastValidPosition - const Duration(seconds: 5);
  }

  /// 计算自愈重载时应保留的最佳恢复进度点
  Duration? effectiveResumePosition({
    required Duration currentPosition,
    required Duration? pendingResumePosition,
  }) {
    final candidates = <Duration>[
      if (currentPosition > const Duration(seconds: 3)) currentPosition,
      if (lastValidPosition > const Duration(seconds: 3)) lastValidPosition,
      if (pendingResumePosition != null &&
          pendingResumePosition > const Duration(seconds: 3))
        pendingResumePosition,
    ];
    if (candidates.isEmpty) return null;
    final effective = candidates.reduce((a, b) => a > b ? a : b);
    if (effective > lastValidPosition) lastValidPosition = effective;
    return effective;
  }

  static bool canSeekToResumeTarget(
          {required Duration target, required Duration duration}) =>
      duration > target;

  static bool shouldGiveUpShortDurationResume({required Duration elapsed}) =>
      elapsed >= shortDurationResumeGracePeriod;

  /// 判断当前 completed 是否过早触发（直播流或起播不足 3 秒或远未到结尾时禁止直接自动切集）
  static bool isTooEarlyToAutoNext({
    required Duration position,
    required Duration duration,
    bool isLiveStream = false,
  }) {
    if (isLiveStream) return true;
    if (position.inSeconds < 3) return true;
    if (duration.inSeconds > 10 &&
        position.inSeconds < duration.inSeconds - 8) {
      return true;
    }
    return false;
  }

  /// 判断当前 completed 是否为流媒体中插广告或切片断层引发的早产 EOF
  static bool shouldInterceptPrematureEof({
    required bool isStream,
    required Duration position,
    required Duration duration,
    bool isLiveStream = false,
    Duration lastValidPosition = Duration.zero,
  }) {
    if (isLiveStream || !isStream) return false;
    if (duration <= Duration.zero) {
      return position < const Duration(seconds: 3) ||
          lastValidPosition > const Duration(seconds: 5);
    }
    if (duration.inSeconds <= 30) {
      return position.inSeconds < 1 ||
          (lastValidPosition > const Duration(seconds: 35) &&
              position < const Duration(seconds: 25));
    }
    if (position.inSeconds < 1) return true;
    return position.inSeconds < duration.inSeconds - 15;
  }

  /// 计算穿透断层的安全跳跃目标位置（递增步长跳过中插坏块）
  Duration? nextJumpTargetOnPrematureEof({
    required Duration position,
    required Duration duration,
  }) {
    if (earlyEofRetryCount >= maxEarlyEofRetries) return null;
    earlyEofRetryCount++;
    final step = 5 * earlyEofRetryCount;
    var targetSec = position.inSeconds < 25
        ? (position.inSeconds + step < 25 ? 25 : position.inSeconds + step)
        : position.inSeconds + step;
    if (duration.inSeconds > 30 && targetSec >= duration.inSeconds - 10) {
      targetSec = position.inSeconds > 1 ? position.inSeconds : 1;
    }
    final target = Duration(seconds: targetSec);
    _lastEofJumpTarget = target;
    return target;
  }
}
