import 'dart:async';
import 'package:flutter/foundation.dart';

/// 全局唯一发声媒体协调器 (ActiveMediaCoordinator)
///
/// 强制约束：
/// 1. 同一时刻全应用仅允许一个活跃发声的视频或音频实例；
/// 2. 切换或开启视频时自动暂停后台音乐/听书与先前的非交接视频舞台；
/// 3. 开启音乐/听书时自动暂停活跃内嵌/全屏视频与画中画，杜绝双音频源重叠。
class ActiveMediaCoordinator {
  ActiveMediaCoordinator._();
  static final ActiveMediaCoordinator instance = ActiveMediaCoordinator._();

  int _nextToken = 0;
  int? _activeVideoToken;
  FutureOr<void> Function()? _activeVideoPauseHandler;
  FutureOr<void> Function()? _audioPauseHandler;
  VoidCallback? _pipCloseHandler;

  @visibleForTesting
  int? get activeVideoToken => _activeVideoToken;

  bool isSlotActive(int? token) => token != null && token == _activeVideoToken;

  void registerAudioPauseHandler(FutureOr<void> Function()? handler) {
    _audioPauseHandler = handler;
  }

  void registerPipCloseHandler(VoidCallback? handler) {
    _pipCloseHandler = handler;
  }

  /// 声明激活视频播放槽位；非 PIP 交接场景下自动暂停音频与其他活跃视频实例
  int claimVideoSlot({
    required FutureOr<void> Function() onPause,
    bool isHandoff = false,
    bool pauseAudio = true,
  }) {
    if (pauseAudio) {
      pauseActiveAudio();
    }
    if (!isHandoff && _activeVideoPauseHandler != null) {
      try {
        final res = _activeVideoPauseHandler!.call();
        if (res is Future) unawaited(res);
      } catch (e) {
        debugPrint('[ActiveMediaCoordinator] 暂停前序视频实例异常: $e');
      }
    }
    final token = ++_nextToken;
    _activeVideoToken = token;
    _activeVideoPauseHandler = onPause;
    return token;
  }

  /// 刷新当前视频继续播放时的互斥占用（暂停正在播放的背景音乐）
  void notifyVideoResumed(int? token) {
    if (token != null) {
      _activeVideoToken = token;
    }
    pauseActiveAudio();
  }

  /// 声明激活音频/音乐/听书槽位：自动暂停活跃视频与画中画（保留小窗会话供用户稍后恢复）
  void claimAudioSlot() {
    pauseActiveVideo(closePip: false);
  }

  void pauseActiveAudio() {
    final handler = _audioPauseHandler;
    if (handler == null) return;
    try {
      final res = handler();
      if (res is Future) unawaited(res);
    } catch (e) {
      debugPrint('[ActiveMediaCoordinator] 暂停音频服务异常: $e');
    }
  }

  void pauseActiveVideo({bool closePip = false}) {
    final handler = _activeVideoPauseHandler;
    if (handler != null) {
      try {
        final res = handler();
        if (res is Future) unawaited(res);
      } catch (e) {
        debugPrint('[ActiveMediaCoordinator] 暂停视频服务异常: $e');
      }
    }
    if (closePip) {
      try {
        _pipCloseHandler?.call();
      } catch (_) {}
    }
  }

  void releaseVideoSlot(int? token) {
    if (token == null || _activeVideoToken != token) return;
    _activeVideoToken = null;
    _activeVideoPauseHandler = null;
  }

  @visibleForTesting
  void resetForTest() {
    _nextToken = 0;
    _activeVideoToken = null;
    _activeVideoPauseHandler = null;
    _audioPauseHandler = null;
    _pipCloseHandler = null;
  }
}
