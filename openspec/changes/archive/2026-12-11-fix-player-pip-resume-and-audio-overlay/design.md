# Design: 视频小窗无损还原、历史回溯断点闭环与全局浮动音频条

## 1. 架构设计与流程图

```
1. 历史足迹回溯链路:
FavoritesHistoryPage 
  --(initialProgress: progressSec)--> DetailPage 
  --(initialPosition: Duration(seconds: p))--> PlayerPage 
  --(直接注入 Media(start: ...), 无缝对齐)

2. 小窗与详情页协同链路:
全屏 PlayerPage 
  --[小窗]--> GlobalVideoPipOverlay (挂载 main.dart 顶层)
             |-- 每 5 秒静默持久化到 SQLite
             |-- closePip() 退出前持久化最后位置
DetailPage 点击剧集 
  --[识别到同一集正在小窗]--> 调用 takeSession() 无损拉回全屏，严禁 closePip 强杀

3. 全局音频条悬浮与生命周期韧性:
main.dart (顶层 Stack)
  |-- App Router (任意页面)
  |-- GlobalVideoPipOverlay (小窗视频)
  |-- GlobalAudioFloatingBar (真正的全局悬浮音频胶囊)
         |-- 监听 AudioService.instance
         |-- 监听 AppLifecycleState (后台回前台自动同步状态与重绘)
```

## 2. 关键设计细节

### 2.1 历史回溯与详情页传参闭环
- `FavoritesHistoryPage`：
  - 点击历史记录跳转 `/detail` 时，将 `progressSec` 放入 arguments 键名 `initialProgress`；
- `DetailPage`：
  - 在接收路由参数时保存 `initialProgress`；
  - 详情页匹配到目标剧集或通过 `_navigateToMedia` 唤起 `/player` 时，若该剧集对应历史目标集，传递 `initialPosition: Duration(seconds: initialProgress)`；
  - 播放器启动后第一优先消费 `widget.initialPosition`，彻底绕过异步网络与数据库时序竞争。

### 2.2 数据库 `detail_url` 容错匹配
- 在 `AppDatabase.getPlaybackProgress` 中：
  - 若精确匹配 `detail_url = ?` 未命中，自动尝试清洗 `@rule=` 后的纯净 URL，以及对带参数的 URL 做前缀模糊比对（`detail_url LIKE ?%`），确保不同页面传递的不同形态 URL 均能准确回溯同一剧集的历史断点。

### 2.3 小窗生命周期与防强杀
- `GlobalVideoPipOverlay`：
  - 维护内部 5 秒节流记录器，小窗播放期间每 5 秒静默写入 `AppDatabase.recordHistory`；
  - `VideoPipManager.closePip()` 在 dispose player 之前，若播放进度 > 3 秒，先调用 `AppDatabase.recordHistory` 保留火种。
- `DetailPage._navigateToMedia`：
  - 校验 `VideoPipManager.instance.hasActivePip`；
  - 若活动小窗的 `detailUrl` 与当前详情页一致，且 `currentEpIndex` 与即将跳转的集数一致：
    - 直接获取 `VideoPipManager.instance.takeSession()`；
    - 传递 `restoredSession` 压入 `/player`，实现 100% 零缓冲、零进度损失的全屏无损还原；
    - 仅当点击不同集数或不同影视时，才正常保存旧小窗并启动新会话。

### 2.4 播放器断点守护锁解除死锁
- 修复 `_attachPlayerListeners` 中的位置流：
  - 过滤早产伪帧只针对写入历史，不可阻止 `_position` 基础变量的更新；
  - 明确分离“当前实际播放位置”与“断点对齐状态机”，即使底层汇报 0 秒起播，主动 seek 补偿也能准确在 600ms 后发出并完成核验；
  - HLS 早产时长：当 `_duration <= target` 时，不再永久 return 挂死，而是提供阶梯式超时补偿，保障进度条与断点正常恢复。

### 2.5 全局常驻微型音频悬浮条重构
- 将 `GlobalAudioBar` 改造或包装为 `GlobalAudioFloatingOverlay`；
- 放置在 `main.dart` 顶层的 `MaterialApp.builder` 中，使手机在详情页、规则管理页、阅读器页、设置页等任何页面都能统一悬浮展示；
- 增加 `WidgetsBindingObserver`，当 `didChangeAppLifecycleState(AppLifecycleState.resumed)` 触发时（手机切桌面再回来）：
  - 重新检测 `AudioService.instance.currentTrack` 与播放状态，触发 `setState` 刷新 UI；
  - 若底层引擎被系统降级暂停，自动对齐真实状态，确保悬浮条与操作按钮 100% 保持可见。
