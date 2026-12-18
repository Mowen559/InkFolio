import 'dart:async';
import 'package:flutter/services.dart';

import 'pip_restore_guard.dart';
import 'player_eof_and_progress_guard.dart';

/// 播放器切源/切线前驱守卫与锁屏按键策略纯逻辑助手（便于多切片复用与单元测试）
class PlayerLockAndSwitchHelper {
  const PlayerLockAndSwitchHelper._();

  /// 统一执行切换剧集或手动切换备用线路前的前驱状态隔离：
  /// 1. 递增切换代次使旧异步解析失效；
  /// 2. 解除后台恢复守卫抑制，防止旧流/切线过程中回跳断点；
  /// 3. 清理/重置异常重试计数，并在同集切线场景返回应当继承的安全断点进度。
  static Duration? prepareSourceSwitch({
    required bool isNewEpisode,
    required Duration currentPosition,
    required Duration? pendingResumePosition,
    required PipRestoreGuard pipRestoreGuard,
    required PlayerEofAndProgressGuard progressGuard,
    Completer<void>? qualityPrepareRequest,
  }) {
    if (qualityPrepareRequest != null && !qualityPrepareRequest.isCompleted) {
      qualityPrepareRequest.complete();
    }
    pipRestoreGuard.disarm(clearSuppression: true);
    if (isNewEpisode) {
      progressGuard.resetForNewEpisode();
      return null;
    }
    final inherited = progressGuard.effectiveResumePosition(
          currentPosition: currentPosition,
          pendingResumePosition: pendingResumePosition,
        ) ??
        currentPosition;
    progressGuard.resetRetryCountOnly();
    return inherited > Duration.zero ? inherited : null;
  }

  /// 锁屏模式下是否应拦截当前根键盘/遥控器按键事件
  ///
  /// 仅当锁屏且非桌面退出摸鱼小窗动作时拦截，避免方向键、媒体键、切集、全屏或返回误操作破坏锁定状态。
  static bool shouldBlockKeyWhenLocked({
    required bool isLocked,
    required LogicalKeyboardKey key,
    bool isSlackerMiniActive = false,
    bool isBackKey = false,
  }) {
    if (!isLocked) return false;
    if (isSlackerMiniActive && isBackKey) return false;
    return true;
  }
}
