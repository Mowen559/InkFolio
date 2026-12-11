# Change: 修复小窗返回与历史回溯进度重置，升级全局悬浮音频胶囊与后台恢复韧性

## 1. 背景与问题描述

在当前移动端/桌面端 Flutter 客户端（`deepcloud-client`）中，用户在观看视频和收听音频时遇到了多处严重破坏播放连续性的核心体验缺陷：

1. **小窗回去导致播放进度被重置**：
   - 用户将视频播放器缩小为应用内悬浮小窗（`GlobalVideoPipOverlay`）后，在小窗播放期间无任何持久化数据库存储逻辑；
   - 用户在详情页习惯性点击当前播放剧集重新进入全屏时，详情页未识别活动会话，直接调用 `closePip()` 强杀正在播放的底层引擎，随后冷启动新播放器，小窗播放进度完全丢失；
   - `closePip()` 在销毁播放器实例前未对当前最新进度执行任何落库保护。

2. **历史足迹回溯导致播放进度被重置**：
   - 历史足迹页（`FavoritesHistoryPage`）中已记录了明确的播放秒数 `item['progress']`，但跳转至详情页（`DetailPage`）及随后进入播放器（`PlayerPage`）的传参链条中断，`initialPosition` 丢失；
   - 详情页对 `detailUrl` 截断了 `@rule=` 参数，导致播放器去 SQLite 查历史记录时因 URL 精确匹配不一致而命中 0 条记录；
   - 播放器断点守护锁（`_isResumePending`）在收到底层 0 秒起播伪帧时粗暴提前 `return`，锁死了 `_position = Duration.zero`，且遇 HLS 早产切片时长时阻断主动 seek 补偿，造成死锁卡在 00:00。

3. **收听音频切后台返回桌面再切回时丢失悬浮音乐条**：
   - `GlobalAudioBar` 并非真正的全局浮动悬浮组件，而是被硬编码嵌在 `HomePage` 的 `AdaptiveScaffold.bottomNavigationBar` 底部导航栏内部，其他页面（详情页、阅读页、规则页等）完全无法展示；
   - 手机返回桌面（切后台）再切回前台时，缺乏对前后台生命周期（`AppLifecycleState.resumed`）的主动感知与状态同步；若底层网络或播放状态产生波动，悬浮音乐条无法自愈，表现为悬浮条彻底丢失。

## 2. 解决方案与修改范围

1. **打通历史回溯与选集全链路断点传参**：
   - 在 `FavoritesHistoryPage` 中向 `/detail` 传递 `initialProgress`；
   - 在 `DetailPage` 中向 `/player` 完整传递 `initialPosition`；
   - 增强 `AppDatabase.getPlaybackProgress` 对带有 `@rule=` 或参数前后缀的 `detailUrl` 具备前缀匹配与清洗对齐兜底。

2. **小窗生命周期与无损还原闭环**：
   - `GlobalVideoPipOverlay` 增加 5 秒节流静默足迹持久化；
   - `VideoPipManager.closePip()` 退出时先将最后有效播放位置写入数据库；
   - `DetailPage` 增加对活动小窗的感知：若点击的正是当前小窗正在播放的剧集，直接无损还原，避免强杀重建。

3. **修复播放器内部断点守护锁死锁**：
   - 规范 `_player.stream.position` 监听，不阻塞真实位置赋值，确保超时判定与主动 seek 补偿畅通，杜绝 00:00 死锁。

4. **全局常驻浮动音频悬浮胶囊升级**：
   - 将 `GlobalAudioBar` 升级为真正的全局悬浮胶囊，挂载至 `main.dart` 顶层 `Stack`（与 `GlobalVideoPipOverlay` 智能避让与分层排版）；
   - 在 `AudioService` / `GlobalAudioBar` 增加 `WidgetsBindingObserver` 生命周期恢复监听，手机返回桌面再回来时自动校准与刷新悬浮条。
