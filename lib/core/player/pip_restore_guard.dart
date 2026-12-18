/// 小窗还原与 Android Surface 重建场景下的播放进度连续性守护器
///
/// 根治 `media_kit_video` Android 端 `AndroidVideoController.widListener()` 在表面重绑时
/// 触发 `player.seek(Duration.zero)` 导致画面从头播放、进度条却停留在旧位置的脱节问题。
enum PipPositionAction {
  accept,
  ignoreTransient,
  recoverSeek,
}

class PipPositionDecision {
  final PipPositionAction action;
  final Duration? seekTarget;

  const PipPositionDecision.accept()
      : action = PipPositionAction.accept,
        seekTarget = null;

  const PipPositionDecision.ignoreTransient()
      : action = PipPositionAction.ignoreTransient,
        seekTarget = null;

  const PipPositionDecision.recoverSeek(Duration target)
      : action = PipPositionAction.recoverSeek,
        seekTarget = target;
}

class PipRestoreGuard {
  static const Duration _guardWindow = Duration(seconds: 6);
  static const Duration _seekCooldown = Duration(milliseconds: 550);
  static const int _maxCorrections = 4;

  Duration? _anchorPosition;
  bool _wasPlaying = true;
  DateTime? _armedAt;
  DateTime? _lastSeekAt;
  int _correctionCount = 0;
  bool _armedFromSteadyState = false;
  Duration? _suppressedSpotAnchor;
  DateTime? _suppressedSpotUntil;
  Duration? _lastSteadyTriggerAnchor;
  DateTime? _lastSteadyTriggerAt;

  bool get isArmed => _anchorPosition != null && _armedAt != null;
  Duration? get anchorPosition => _anchorPosition;
  bool get wasPlaying => _wasPlaying;

  /// 在从小窗还原到大屏或退出系统画中画时布防进度锚点
  void arm(Duration position, {bool wasPlaying = true, DateTime? now}) {
    if (position.inSeconds < 3) {
      disarm();
      return;
    }
    _anchorPosition = position;
    _wasPlaying = wasPlaying;
    _armedAt = now ?? DateTime.now();
    _lastSeekAt = null;
    _correctionCount = 0;
    _armedFromSteadyState = false;
    _suppressedSpotAnchor = null;
    _suppressedSpotUntil = null;
  }

  /// 解除守护（用户手动拖动进度、切集、播完或已稳定接续后调用）
  void disarm({bool clearSuppression = false}) {
    _anchorPosition = null;
    _armedAt = null;
    _lastSeekAt = null;
    _correctionCount = 0;
    _armedFromSteadyState = false;
    if (clearSuppression) {
      _suppressedSpotAnchor = null;
      _suppressedSpotUntil = null;
      _lastSteadyTriggerAnchor = null;
      _lastSteadyTriggerAt = null;
    }
  }

  /// 计算当前时刻应当所处的连续播放位置
  Duration? expectedTarget({DateTime? now, Duration duration = Duration.zero}) {
    final anchor = _anchorPosition;
    final armedAt = _armedAt;
    if (anchor == null || armedAt == null) return null;

    var target = anchor;
    if (_wasPlaying) {
      final elapsed = (now ?? DateTime.now()).difference(armedAt);
      if (elapsed > Duration.zero) {
        final bounded = elapsed > _guardWindow ? _guardWindow : elapsed;
        target = anchor + bounded;
      }
    }
    if (duration > const Duration(seconds: 4) && target >= duration - const Duration(seconds: 2)) {
      target = duration - const Duration(seconds: 2);
    }
    return target < Duration.zero ? Duration.zero : target;
  }

  /// 评估播放器引擎上报的新位置，识别异常回跳 00:00 并决策立即补救 seek
  PipPositionDecision evaluatePosition(
    Duration enginePos, {
    required Duration currentUiPos,
    Duration duration = Duration.zero,
    bool isUserSeeking = false,
    bool isResumePending = false,
    bool isResolvingSource = false,
    DateTime? now,
  }) {
    if (isUserSeeking) {
      _suppressedSpotAnchor = null;
      _suppressedSpotUntil = null;
      _lastSteadyTriggerAnchor = null;
      _lastSteadyTriggerAt = null;
      return const PipPositionDecision.accept();
    }
    if (isResumePending || isResolvingSource) {
      return const PipPositionDecision.accept();
    }

    final t = now ?? DateTime.now();

    if (isArmed) {
      final elapsed = t.difference(_armedAt!);
      if (elapsed > _guardWindow) {
        disarm();
        return const PipPositionDecision.accept();
      }

      final target = expectedTarget(now: t, duration: duration)!;
      if (enginePos.inSeconds >= target.inSeconds - 2) {
        disarm();
        return const PipPositionDecision.accept();
      }

      final maxCorr = _armedFromSteadyState ? 1 : _maxCorrections;
      if (enginePos.inSeconds < target.inSeconds - 3) {
        if (_correctionCount < maxCorr &&
            (_lastSeekAt == null || t.difference(_lastSeekAt!) >= _seekCooldown)) {
          _correctionCount++;
          _lastSeekAt = t;
          return PipPositionDecision.recoverSeek(target);
        }
        if (_armedFromSteadyState &&
            (_lastSeekAt == null || t.difference(_lastSeekAt!) >= _seekCooldown)) {
          _suppressedSpotAnchor = target;
          _suppressedSpotUntil = t.add(const Duration(seconds: 45));
          disarm();
          return const PipPositionDecision.accept();
        }
        return const PipPositionDecision.ignoreTransient();
      }
      return const PipPositionDecision.accept();
    }

    // 稳态兜底：播放中未触发用户拖动/切集，引擎却因 Android Surface 重建骤降至 0~3 秒；
    // 若同一位置附近重复骤降，则判定为中插广告/断层 PTS 归零并抑制回跳，防止 4.6 秒循环卡死
    if (currentUiPos.inSeconds > 5 && enginePos.inSeconds <= 3) {
      if (_suppressedSpotAnchor != null &&
          currentUiPos.inSeconds >= _suppressedSpotAnchor!.inSeconds + 20) {
        _suppressedSpotAnchor = null;
        _suppressedSpotUntil = null;
      }
      final inSuppressedSpot = _suppressedSpotAnchor != null &&
          _suppressedSpotUntil != null &&
          t.isBefore(_suppressedSpotUntil!) &&
          (currentUiPos - _suppressedSpotAnchor!).abs() <= const Duration(seconds: 15);
      if (inSuppressedSpot) {
        return const PipPositionDecision.accept();
      }
      final repeatedSameSpot = _lastSteadyTriggerAnchor != null &&
          _lastSteadyTriggerAt != null &&
          t.difference(_lastSteadyTriggerAt!) <= const Duration(seconds: 30) &&
          (currentUiPos - _lastSteadyTriggerAnchor!).abs() <= const Duration(seconds: 15);
      if (repeatedSameSpot) {
        _suppressedSpotAnchor = currentUiPos;
        _suppressedSpotUntil = t.add(const Duration(seconds: 45));
        return const PipPositionDecision.accept();
      }
      _lastSteadyTriggerAnchor = currentUiPos;
      _lastSteadyTriggerAt = t;
      arm(currentUiPos, wasPlaying: true, now: t);
      _armedFromSteadyState = true;
      _correctionCount = 1;
      _lastSeekAt = t;
      return PipPositionDecision.recoverSeek(currentUiPos);
    }

    return const PipPositionDecision.accept();
  }

  /// 挂载后主动巡检一次，若引擎位置已滑回起点则直接返回需纠偏的目标位置
  Duration? checkPostRestoreDrift(
    Duration enginePos, {
    Duration duration = Duration.zero,
    DateTime? now,
  }) {
    if (!isArmed) return null;
    final t = now ?? DateTime.now();
    if (t.difference(_armedAt!) > _guardWindow) {
      disarm();
      return null;
    }
    final target = expectedTarget(now: t, duration: duration)!;
    if (enginePos.inSeconds >= target.inSeconds - 2) {
      disarm();
      return null;
    }
    if (enginePos.inSeconds < target.inSeconds - 3 &&
        _correctionCount < _maxCorrections &&
        (_lastSeekAt == null || t.difference(_lastSeekAt!) >= _seekCooldown)) {
      _correctionCount++;
      _lastSeekAt = t;
      return target;
    }
    return null;
  }
}
