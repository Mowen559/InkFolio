# Tasks: 修复小窗返回与历史回溯进度重置，升级全局悬浮音频胶囊与后台恢复韧性

## 1. 历史回溯与详情页传参全链路闭环
- [x] 1.1 在 `FavoritesHistoryPage` 中，修改跳转 `/detail` 路由参数，将 `item['progress']` 作为 `initialProgress` 传入
- [x] 1.2 在 `DetailPage` 中，接收 `initialProgress` 参数，并在 `_navigateToMedia` 唤起 `/player` 时将其转换为 `initialPosition: Duration(seconds: initialProgress)` 传递
- [x] 1.3 在 `AppDatabase.getPlaybackProgress` 中，增加 `detail_url` 剥离 `@rule=` 后的容错匹配与前缀匹配支持

## 2. 悬浮小窗持久化与详情页无损还原
- [x] 2.1 在 `GlobalVideoPipOverlay` 中增加 5 秒节流定时持久化，定期将当前进度写入本地历史数据库
- [x] 2.2 在 `VideoPipManager.closePip()` 中增加退出前足迹安全落库机制
- [x] 2.3 在 `DetailPage._navigateToMedia` 中增加对 `VideoPipManager.instance.hasActivePip` 的感知；若目标剧集与当前小窗一致，直接取出 `session` 还原全屏，避免调用 `closePip()` 强杀

## 3. 播放器内部断点守护锁与防冲刷死锁修复
- [x] 3.1 修复 `player_page.dart` 中 `_attachPlayerListeners` 的 `position` 监听，确保底层起播帧不阻断 `_position` 状态更新
- [x] 3.2 优化 `_checkAndApplyResumeIfReady`，解决 HLS 早产时长阻断主动 Seek 补偿的死锁缺陷

## 4. 全局常驻悬浮音频胶囊与前后台生命周期恢复
- [x] 4.1 在 `presentation/components/global_audio_bar.dart` 中增加全局浮动悬浮能力或生命周期监听，支持全页面浮动
- [x] 4.2 在 `main.dart` 顶层 `builder` 的 `Stack` 中挂载全局悬浮音频组件，与 `GlobalVideoPipOverlay` 分层排布
- [x] 4.3 增加 `AppLifecycleState.resumed` 恢复监听，解决切桌面回退时悬浮条状态脱节或丢失的问题

## 5. 验证与回归测试
- [x] 5.1 运行 OpenSpec 契约校验确保 100% 通过
- [x] 5.2 运行 Flutter 单元测试与代码格式检查确保无破坏性回归
