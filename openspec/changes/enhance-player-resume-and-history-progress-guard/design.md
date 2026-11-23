# Design: 播放器历史回溯与断点就绪防冲刷加固

## 1. 架构原则

遵循《架构遵循铁律》：
- **脱机自治原则与单一事实源**：本地历史数据库与内存播放状态机共同守卫断点完整性，禁止非幂等覆写。
- **双端对齐原则**：Flutter 移动/桌面端与 Electron 端（`resume-progress-guard.ts`）严格对齐落后断点拦截（`shouldBlockHistoryReport` + `curTime < target - 5`）。
- **极简与高内聚**：无多余侵入，在关键门禁处执行短路防御。

## 2. 核心架构设计

### 2.1 播放器状态机防冲刷门禁加固 (`PlayerPage`)
1. **落后断点拦截门禁**：
   在 `_recordHistoryQuietly()` 与 `dispose()` 内部增加强判定：
   ```dart
   final target = _pendingResumePosition;
   if (target != null && target.inSeconds > 3 && _position.inSeconds < target.inSeconds - 5) {
     return; // 严禁覆写历史进度
   }
   ```
2. **就绪检测与超时自愈优化**：
   `_resumePendingStartedAt` 超时 6 秒后，仅停止重复发出主动 seek 指令（`_isSeekingResume = false`），但不清除 `_pendingResumePosition` 的防冲刷保护，直到播放器真正步入目标断点或用户产生手动拖拽交互（`_isUserSeeking = true`）。
3. **UI 进度条防 0 秒闪烁**：
   在 `pos.inSeconds < targetSec - 3` 时，仅触发就绪检测，不执行 `setState(() => _position = pos)` 冲刷 UI，保持占位进度。

### 2.2 数据库持久化层防冲刷守卫 (`AppDatabase.recordHistory`)
在同集更新场景下：
- 若 `oldProgress > 15` 秒且新上报的 `progress < oldProgress - 15` 秒，且 `!allowResetProgress`：
  保留 `effectiveProgress = oldProgress`，杜绝因临时起播伪帧或未看完整即退出造成的长进度丢失。

### 2.3 变体查询防跨集污染 (`AppDatabase.getPlaybackProgress`)
- 在变体查询中，若 `hasEp == true`（指定了特定集数），在 `variants` 列表中按清洗标题逐行匹配；若全列表未匹配成功，直接返回 `null`，严禁回退执行 `variants.first['progress']`。

### 2.4 详情页选集点击断点闭环 (`DetailPage`)
- 在选集列表渲染中，若该集与从历史记录带来的 `widget.autoPlayEpisodeTitle` 经清洗后匹配，或者 `index == _openingEpisodeIndex`，将 `widget.initialProgress` 转换为 `Duration` 透传给 `_navigateToMedia`。
