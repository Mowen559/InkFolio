import 'dart:async';
import 'package:flutter/foundation.dart';

/// 全端音视频通用「睡眠定时关闭（Sleep Timer）」中枢服务
///
/// 统一协调音频/听书 (`AudioService`) 与视频大舞台 (`PlayerPage`) 的睡眠定时关闭、
/// 实时倒计时顺延 (`+10 分钟`) 与「播完当前集 / 当前章节后自动停止」一次性消费逻辑。
class SleepTimerService extends ChangeNotifier {
  static final SleepTimerService instance = SleepTimerService._();
  SleepTimerService._();

  Timer? _countdownTimer;
  int _remainingSeconds = 0;
  int _stopAfterChapters = 0;
  VoidCallback? _videoPauseHandler;
  VoidCallback? _audioPauseHandler;
  VoidCallback? _onExpiredExtra;

  int get remainingSeconds => _remainingSeconds;
  int get remainingMinutes => (_remainingSeconds + 59) ~/ 60;
  int get stopAfterChapters => _stopAfterChapters;
  bool get stopAfterCurrent => _stopAfterChapters > 0;
  bool get isActive => _remainingSeconds > 0 || _stopAfterChapters > 0;

  /// 格式化剩余倒计时 (`MM:SS` 或 `HH:MM:SS`)
  String get formattedRemaining => formatDurationSeconds(_remainingSeconds);

  static String formatDurationSeconds(int totalSeconds) {
    final safe = totalSeconds < 0 ? 0 : totalSeconds;
    final hours = safe ~/ 3600;
    final mins = (safe % 3600) ~/ 60;
    final secs = safe % 60;
    final mm = mins.toString().padLeft(2, '0');
    final ss = secs.toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$mm:$ss' : '$mm:$ss';
  }

  /// 注册视频播放器暂停回调（`PlayerPage` 挂载时注册，销毁时传 `null` 解绑）
  void registerVideoPauseHandler(VoidCallback? handler) {
    _videoPauseHandler = handler;
  }

  /// 注册音频服务暂停回调
  void registerAudioPauseHandler(VoidCallback? handler) {
    _audioPauseHandler = handler;
  }

  /// 启动或重置分钟级倒计时 (`minutes <= 0` 等价于取消)
  void startTimer(int minutes, {VoidCallback? onExpiredExtra}) {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (minutes <= 0) {
      _remainingSeconds = 0;
      _onExpiredExtra = null;
      notifyListeners();
      return;
    }
    _stopAfterChapters = 0;
    _remainingSeconds = minutes * 60;
    _onExpiredExtra = onExpiredExtra;
    _startPeriodicTick();
    notifyListeners();
  }

  /// 测试专用：按秒数直接启动倒计时
  @visibleForTesting
  void startTimerSecondsForTest(int seconds, {VoidCallback? onExpiredExtra}) {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    if (seconds <= 0) {
      _remainingSeconds = 0;
      _onExpiredExtra = null;
      notifyListeners();
      return;
    }
    _stopAfterChapters = 0;
    _remainingSeconds = seconds;
    _onExpiredExtra = onExpiredExtra;
    _startPeriodicTick();
    notifyListeners();
  }

  /// 在当前倒计时基础上顺延指定分钟数（未开启倒计时则直接按该分钟数启动）
  void addMinutes(int deltaMinutes) {
    if (deltaMinutes <= 0) return;
    if (_remainingSeconds <= 0) {
      startTimer(deltaMinutes, onExpiredExtra: _onExpiredExtra);
      return;
    }
    _stopAfterChapters = 0;
    _remainingSeconds = (_remainingSeconds + deltaMinutes * 60).clamp(1, 240 * 60);
    if (_countdownTimer == null) {
      _startPeriodicTick();
    }
    notifyListeners();
  }

  /// 设置「播完接下来 N 集 / 章节后自动停止」（`chapters <= 0` 等价关闭）
  void setStopAfterChapters(int chapters) {
    final safe = chapters.clamp(0, 20);
    if (safe > 0) {
      _countdownTimer?.cancel();
      _countdownTimer = null;
      _remainingSeconds = 0;
    }
    _stopAfterChapters = safe;
    notifyListeners();
  }

  /// 开启或关闭「播完当前集 / 当前章节后自动停止」
  void setStopAfterCurrent(bool enabled) => setStopAfterChapters(enabled ? 1 : 0);

  /// 消费一集定时计数：递减至 0 时返回 `true` 指示立刻暂停，未归零返回 `false`
  bool consumeStopAfterCurrent() {
    if (_stopAfterChapters <= 0) return false;
    _stopAfterChapters--;
    notifyListeners();
    return _stopAfterChapters == 0;
  }

  /// 彻底取消所有睡眠定时与按集停止开关
  void cancel() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _remainingSeconds = 0;
    _stopAfterChapters = 0;
    _onExpiredExtra = null;
    notifyListeners();
  }

  void _startPeriodicTick() {
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (_remainingSeconds <= 1) {
        _handleExpired();
      } else {
        _remainingSeconds--;
        notifyListeners();
      }
    });
  }

  void _handleExpired() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _remainingSeconds = 0;
    final extra = _onExpiredExtra;
    _onExpiredExtra = null;
    try {
      _audioPauseHandler?.call();
    } catch (_) {}
    try {
      _videoPauseHandler?.call();
    } catch (_) {}
    try {
      extra?.call();
    } catch (_) {}
    notifyListeners();
  }

  @override
  void dispose() {
    _countdownTimer?.cancel();
    _countdownTimer = null;
    super.dispose();
  }
}
