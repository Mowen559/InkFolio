# Design: 系统画中画准入守卫、任务移除清理与回窗可播可退闭环

## 1. 状态机与准入守卫（`SystemPipReadiness`）

`PlayerPage` 是否允许在离开应用时自动进入 Android 系统画中画（`autoPipOnLeave`），由纯函数确定性判定：

```dart
shouldAllowAutoPip(
  embeddedMode: widget.embeddedMode,
  handedOffToPip: _handedOffToPip,
  isInitialized: _isInitialized,
  hasRenderedFirstFrame: _hasRenderedFirstFrame,
  resolvingSource: _resolvingSource,
  hasPlaybackError: _playbackError != null,
  isPlaying: _isPlaying,
)
```

只有全部条件满足（即视频已真正出首帧且正在流畅播放）时，才通过 `VideoPipManager.instance.syncAutoPipPolicy(...)` 下发 `true`；在初始化中、切集、换线、暂停、报错、退出交接或 `dispose` 时均实时同步为 `false`，并做差量防抖避免重复通道调用。

## 2. Android 原生侧闭环（`MainActivity.kt` + `PipTaskMonitorService.kt` + `AndroidManifest.xml`）

1. **`launchMode="singleTask"`**：避免系统 PiP 占居 Pinned Task 期间点击桌面图标或快捷入口创建第二个 `MainActivity` 实例导致双引擎/卡死。
2. **`PictureInPictureParams` 与状态同步**：
   - API 31+ 同步设置 `setAutoEnterEnabled(autoPipOnLeave)`；低版本由 `onUserLeaveHint` 判断 `autoPipOnLeave && !isFinishing && !isDestroyed && !isInPictureInPictureMode` 触发；
   - `onResume` 校验真实 `isInPictureInPictureMode`，若曾上报为 `true` 但已退出 PiP 则补发 `onSystemPipChanged(false)`，根除 `_inSystemPip` 卡死隐藏控制栏的问题；
   - 退出 PiP 后通过短延迟检查 `isActivityStarted / isActivityResumed`：若活动停留在后台（用户点击 PiP 关闭按钮或拖至关闭区），向 Dart 派发 `onSystemPipDismissed`，由 `PlayerPage` 立即暂停播放并关闭自动 PiP。
3. **划掉最近任务立即销毁 PiP 小窗**：
   - 当启用自动 PiP 或进入 PiP 时启动轻量非前台 `PipTaskMonitorService`；退出 PiP 且未开启自动 PiP 或在 `MainActivity.onDestroy` 时停止该服务；
   - 当用户在手机最近任务界面划掉墨海进程卡片时，系统回调 `PipTaskMonitorService.onTaskRemoved`，服务立即通知 `MainActivity.forceClosePipOnTaskRemoved()` 释放 `AgentBridge`/`MediaSession` 并调用 `finishAndRemoveTask()`，彻底销毁残留小窗。

## 3. Flutter 播放器回窗恢复与兜底退出

1. **回窗恢复**：
   - `_PlayerPageState` 接入 `WidgetsBindingObserver`，在 `AppLifecycleState.resumed` 时调用 `VideoPipManager.instance.syncSystemPipState()`；
   - 退出系统 PiP（不再受 `_position.inSeconds >= 3` 限制）或从后台恢复至前台时：若用户期望播放（`_desiredPlayingOnBackground` 为真且无错误），但底层 `_player.state.playing` 因系统生命周期停顿变成 `false` 且不在解析中，则主动补发 `_player.play()`；若后台期间解析超时导致 `_playbackError != null` 且尚未出首帧，则在恢复前台时自动触发一次 `_retryCurrentEpisode()`（限单次防循环）。
2. **兜底退出**：
   - 在 `!_hasRenderedFirstFrame || _playbackError != null` 阶段，非内嵌且非系统 PiP 模式下始终渲染左上角返回按钮（即使控制栏隐藏或锁屏）；
   - `_handleBackAction`、`PopScope.canPop` 与 `_handleTopBackAction` 在未出首帧或播放失败时直接放行退出 `PlayerPage`（仅当打开了选集抽屉时优先收起抽屉），不强迫先隐藏控制栏或先退全屏。
