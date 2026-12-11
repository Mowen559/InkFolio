# Tasks: 播放器历史回溯与断点就绪防冲刷加固

## 1. 数据库层断点防覆写与防跨集污染
- [x] 1.1 在 `AppDatabase.recordHistory` 中，升级同集防冲刷逻辑，当 `oldProgress > 15` 且 `progress < oldProgress - 15` 时自动保留原高进度
- [x] 1.2 在 `AppDatabase.getPlaybackProgress` 中，修复变体查询：当 `hasEp == true` 且未在 variants 中匹配到指定集数时直接返回 null，杜绝跨集污染

## 2. 播放器状态机防冲刷门禁加固
- [x] 2.1 在 `PlayerPage._recordHistoryQuietly()` 与 `dispose()` 中，增加对落后于 `_pendingResumePosition` 5 秒以上的硬性阻断
- [x] 2.2 修复 `PlayerPage._checkAndApplyResumeIfReady()`，超时时不盲目解除 `_pendingResumePosition` 的防冲刷保护，避免慢网起播前几秒覆写高进度
- [x] 2.3 修复 `PlayerPage` position 监听，在未完成对齐阶段过滤 0 秒伪帧，防止冲刷 UI 进度条

## 3. 详情页选集点击历史断点闭环
- [x] 3.1 在 `DetailPage` 选集列表手动点击处，若点击的集数与从历史携带的 `widget.autoPlayEpisodeTitle` 匹配，完整传递 `initialPosition`

## 4. 验证与回归测试
- [x] 4.1 编写/更新针对上述场景的单元测试（落后断点拦截、数据库多级防冲刷、跨集变体隔离）
- [x] 4.2 运行 OpenSpec 契约校验确保 100% 通过
