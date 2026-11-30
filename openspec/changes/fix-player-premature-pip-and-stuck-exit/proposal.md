# Proposal: 修复视频未起播时切回桌面误入系统画中画、回窗卡死无法播退及划掉进程后小窗残留

## Why
1. **未就绪误入系统画中画（PiP）**：`PlayerPage.initState` 与 `PlayerWindowController.initWindowPreferences` 在视频尚未解析完成、未出首帧、失败或暂停时就无条件调用 `setAutoPipOnLeave(true)`，导致用户切回手机桌面时 `MainActivity.onUserLeaveHint` 强制把未起播页面缩小为系统小窗。
2. **回窗后无法播放与无法退出**：
   - 进入/退出系统画中画或前后台切换后，若发生在首帧前（`_position < 3s`）或解析期间，`_onSystemPipChanged` 未做续播与自愈拉起；`MainActivity.onResume` 未同步校正系统真实 PiP 状态导致 `_inSystemPip` 可能滞留为 `true` 而隐藏顶栏返回按钮；
   - 视频未出首帧或播放失败时，`PopScope` 与 `_handleBackAction`/`_handleTopBackAction` 仍先拦截返回用于隐藏控制栏或退出全屏，甚至在锁屏/隐藏控制栏下缺少常驻返回入口，造成回窗后难以直接退出；
   - `AndroidManifest.xml` 中 `MainActivity` 使用 `singleTop` 且 `taskAffinity=""`，在 PiP 栈存在时从桌面重开应用可能无法稳定拉回既有 PiP 实例。
3. **划掉应用进程后小窗仍残留**：Android 进入 PiP 后活动位于 Pinned Task，缺少 `Service.onTaskRemoved` 清理钩子与 PiP 窗口关闭态检测，用户在最近任务划掉「墨海云笈」时系统小窗与活跃 `MediaSession` 仍可能残留在桌面。

## What Changes
1. **Android 原生画中画与任务清理加固**（`AndroidManifest.xml`、`MainActivity.kt`、`PipTaskMonitorService.kt`）：
   - 将 `MainActivity` 启动模式调整为 `singleTask`，确保重返桌面图标或通知拉起时直接复用并展开既有 PiP 实例；
   - 新增轻量本地 `PipTaskMonitorService`，在存在自动画中画布防或进入系统 PiP 期间挂载，并在 `onTaskRemoved` 触发时立即释放 `AgentBridge`/`MediaSession` 并调用 `finishAndRemoveTask()` 彻底销毁残留小窗；
   - 在 `MainActivity` 中同步 Android 12+ `setAutoEnterEnabled` 状态、在 `onResume` 校验并回纠 `isInPictureInPictureMode` 真实状态、在用户关闭 PiP 小窗（退出 PiP 且未恢复到前台）时发送 `onSystemPipDismissed` 通知 Dart 暂停播放。
2. **播放器自动画中画门禁、回窗自愈与兜底退出**（`video_pip_manager.dart`、`player_system_pip_coordinator.dart`、`player_page.dart`、`player_playback_part.dart`、`player_overlays_part.dart`、`player_controls_part.dart`、`player_source_heal_part.dart`、`player_stage_part.dart`、`player_window_controller.dart`）：
   - 抽出纯函数守卫 `SystemPipReadiness.shouldAllowAutoPip`：仅当非内嵌、未移交小窗、`isInitialized && hasRenderedFirstFrame && !resolvingSource && playbackError == null && isPlaying` 时才允许 `setAutoPipOnLeave(true)`；解析中、切换分集/线路、首帧前、暂停、报错或销毁时实时置为 `false`；
   - `PlayerPage` 接入 `WidgetsBindingObserver` 与 `VideoPipManager` 真实 PiP 状态同步/关闭事件：回到前台时同步校正 `_inSystemPip`、对中断的起播/解析状态自动恢复播放或重试；用户手动关闭系统 PiP 小窗时立即暂停播放器；
   - 在 `!_hasRenderedFirstFrame || _playbackError != null`（未出首帧或播放失败）阶段：非内嵌模式且非系统 PiP 下始终保留可点击左上角返回按钮，系统返回键/手势（`PopScope`/`_handleBackAction`）与顶栏返回按钮直接退出 `PlayerPage` 而不被隐藏控制栏或退出全屏拦截。
3. **回归测试**：新增 `test/core/system_pip_readiness_and_exit_test.dart`，覆盖自动画中画准入判定、未出首帧/失败状态直接退出行为、以及系统 PiP 同步与关闭回调。
