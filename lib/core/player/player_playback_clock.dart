import 'package:flutter/foundation.dart';

/// 播放器高频进度与缓冲时钟 (PlayerPlaybackClock)
///
/// 将 libmpv 每秒数十次的 position / buffer 流更新与整页 `setState` 解耦：
/// - 仅在进度条可见或弹幕活跃时按需推送局部通知；
/// - 隐藏控制栏且无活跃弹幕时零 UI 重建，大幅降低移动端发热与掉帧；
/// - 独立维护片尾自动连播倒计时秒数，避免整页监听时间流。
class PlayerPlaybackClock {
  final ValueNotifier<Duration> position = ValueNotifier<Duration>(Duration.zero);
  final ValueNotifier<Duration> duration = ValueNotifier<Duration>(Duration.zero);
  final ValueNotifier<Duration> buffer = ValueNotifier<Duration>(Duration.zero);
  final ValueNotifier<int> autoNextRemainingSeconds = ValueNotifier<int>(-1);

  static const int _danmakuMinIntervalMs = 50;

  DateTime _lastPositionNotifyAt = DateTime.fromMillisecondsSinceEpoch(0);
  int _lastNotifiedPosSecond = -1;
  int _lastNotifiedBufSecond = -1;

  /// 根据当前可见性与弹幕状态按需节流更新进度通知
  void updatePosition(
    Duration pos, {
    required Duration totalDuration,
    required bool danmakuActive,
    required bool controlsVisible,
    required bool canAutoNext,
    bool force = false,
    DateTime? now,
  }) {
    _updateAutoNextCountdown(pos, totalDuration, canAutoNext);

    final currentSec = pos.inSeconds;
    if (force) {
      _lastPositionNotifyAt = now ?? DateTime.now();
      _lastNotifiedPosSecond = currentSec;
      if (position.value != pos) position.value = pos;
      return;
    }

    if (danmakuActive) {
      final ts = now ?? DateTime.now();
      if (ts.difference(_lastPositionNotifyAt).inMilliseconds >= _danmakuMinIntervalMs) {
        _lastPositionNotifyAt = ts;
        _lastNotifiedPosSecond = currentSec;
        if (position.value != pos) position.value = pos;
      }
      return;
    }

    if (controlsVisible && currentSec != _lastNotifiedPosSecond) {
      _lastPositionNotifyAt = now ?? DateTime.now();
      _lastNotifiedPosSecond = currentSec;
      position.value = pos;
    }
  }

  /// 更新总时长（仅值变化时通知）
  void updateDuration(Duration dur) {
    if (duration.value != dur) {
      duration.value = dur;
    }
  }

  /// 按需更新缓冲进度（控制栏隐藏时静默跳过 UI 通知）
  void updateBuffer(
    Duration buf, {
    required bool controlsVisible,
    bool force = false,
  }) {
    final bufSec = buf.inSeconds;
    if (force || (controlsVisible && bufSec != _lastNotifiedBufSecond)) {
      _lastNotifiedBufSecond = bufSec;
      if (buffer.value != buf) buffer.value = buf;
    }
  }

  /// 控制栏显露或从画中画恢复时立即同步最新进度快照
  void syncVisibleControls({
    required Duration currentPosition,
    required Duration currentDuration,
    required Duration currentBuffer,
  }) {
    _lastPositionNotifyAt = DateTime.now();
    _lastNotifiedPosSecond = currentPosition.inSeconds;
    _lastNotifiedBufSecond = currentBuffer.inSeconds;
    if (duration.value != currentDuration) duration.value = currentDuration;
    if (position.value != currentPosition) position.value = currentPosition;
    if (buffer.value != currentBuffer) buffer.value = currentBuffer;
  }

  void _updateAutoNextCountdown(Duration pos, Duration totalDuration, bool canAutoNext) {
    int nextCountdown = -1;
    if (canAutoNext && totalDuration.inSeconds > 6) {
      final remMs = (totalDuration - pos).inMilliseconds;
      if (remMs > 0 && remMs <= 3000) {
        nextCountdown = (remMs / 1000).ceil();
      }
    }
    if (autoNextRemainingSeconds.value != nextCountdown) {
      autoNextRemainingSeconds.value = nextCountdown;
    }
  }

  void reset() {
    _lastPositionNotifyAt = DateTime.fromMillisecondsSinceEpoch(0);
    _lastNotifiedPosSecond = -1;
    _lastNotifiedBufSecond = -1;
    position.value = Duration.zero;
    duration.value = Duration.zero;
    buffer.value = Duration.zero;
    autoNextRemainingSeconds.value = -1;
  }

  void dispose() {
    position.dispose();
    duration.dispose();
    buffer.dispose();
    autoNextRemainingSeconds.dispose();
  }
}
