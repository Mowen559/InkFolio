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
  Object? _activePlayer;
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
    Object? player,
    bool isHandoff = false,
    bool pauseAudio = true,
  }) {
    final previousPause = _activeVideoPauseHandler;
    final sharesPlayer = isHandoff && identical(_activePlayer, player);
    final token = ++_nextToken;
    _activeVideoToken = token;
    _activePlayer = player;
    _activeVideoPauseHandler = onPause;
    if (!sharesPlayer && previousPause != null) _pause(previousPause);
    if (pauseAudio) pauseActiveAudio();
    return token;
  }

  /// 仅接受持有者的播放事件。过期页面只能暂停自己独占的解码器。
  bool notifyVideoResumed(int? token,
      {Object? player, FutureOr<void> Function()? pauseStale}) {
    if (!isSlotActive(token)) {
      // A transferred page and PiP can still reference the same decoder.
      if (pauseStale != null && !identical(player, _activePlayer)) {
        _pause(pauseStale);
      }
      return false;
    }
    pauseActiveAudio();
    return true;
  }

  void _pause(FutureOr<void> Function() pause) {
    unawaited(Future<void>.sync(pause).catchError((Object error) {
      debugPrint('[ActiveMediaCoordinator] 暂停媒体失败: $error');
    }));
  }

  /// 声明激活音频/音乐/听书槽位：自动暂停活跃视频与画中画（保留小窗会话供用户稍后恢复）
  void claimAudioSlot() {
    pauseActiveVideo(closePip: false);
  }

  void pauseActiveAudio() {
    final handler = _audioPauseHandler;
    if (handler != null) _pause(handler);
  }

  void pauseActiveVideo({bool closePip = false}) {
    final handler = _activeVideoPauseHandler;
    releaseVideoSlot(_activeVideoToken);
    if (handler != null) _pause(handler);
    if (closePip) {
      try {
        _pipCloseHandler?.call();
      } catch (_) {}
    }
  }

  void releaseVideoSlot(int? token) {
    if (token == null || _activeVideoToken != token) return;
    _activeVideoToken = null;
    _activePlayer = null;
    _activeVideoPauseHandler = null;
  }

  @visibleForTesting
  void resetForTest() {
    _nextToken = 0;
    _activeVideoToken = null;
    _activePlayer = null;
    _activeVideoPauseHandler = null;
    _audioPauseHandler = null;
    _pipCloseHandler = null;
  }
}
