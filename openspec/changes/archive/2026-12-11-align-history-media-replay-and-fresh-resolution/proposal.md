# Proposal: Align History Media Replay Routing and Anti-Expiration Fresh Resolution

## Why
1. **历史回溯将音乐误送视频播放器**：当前 `hk_history` 表未区分媒体类型（`video` / `audio` / `audiobook`），音频播放同样写入 `video_url`；`FavoritesHistoryPage._openHistoryItem` 只要发现 `video_url` 非空便无条件跳转 `/player` 视频播放器，导致音乐/听书历史回溯时被视频播放器打开。
2. **仅存临时直链导致历史回溯必然失效**：规则解析出的 CDN 音视频直链通常带有短时效防盗链签名，单纯回放旧 `video_url` 很快 403/404 失效；同时单曲型音乐规则在 `detail_url` 为空或 `hiker://empty` 时存在覆盖或重复记账问题。

## What Changes
- **历史表结构无损升级（`hk_history`）**：
  - 在 `DatabaseSchemaMigrator` 中新增 `media_type`、`source_url`、`extra_json` 三列并自动兼容存量库 `ALTER TABLE` 补齐。
  - 在 `FavoriteHistoryDao` 中针对单曲音频（无独立详情页）按 `(rule_title, series_title, episode_title)` 去重，避免不同歌曲互相覆盖；有独立详情页的影视/有声书维持 `(rule_title, detail_url)` 合并。
- **全链路透传媒体类型与可重算原始源地址（`sourceUrl`）**：
  - `AudioTrack` 新增 `sourceUrl` 字段；`HikerMediaRouter` / `ActionMediaNavExecutor` / `ActionNavigationHandler` / `DetailPlaybackRouter` 在触发音视频播放时将原始未求值动作地址（如含 `@lazyRule=` / `js:` / `x5Rule://` 的 `item.url`）透传至 `AudioTrack.sourceUrl` 与 `PlayerPage.sourceUrl`。
  - `AudioService` 与 `PlayerPage` 写足迹时同步落盘 `media_type`、`source_url` 与 `extra_json`（含 `isAudiobook`、`artist`、`coverUrl`、`pageParams` 等）。
- **统一历史回溯调度器（`HistoryReplayService`）**：
  - 参考原版海阔视界（重进二级详情页定位 `lastClick`）与 Electron 端（按 `mediaType` 分流 + 保留 `source_url` 实时重求值）融合设计：
    1. 严格区分音频（`audio` / `audiobook`）与视频（`video`），兼容旧数据启发式兜底，杜绝音乐误入视频播放器；
    2. 本地物理文件直接起播；
    3. 动态音乐/音频优先用 `source_url` 经 `AudioService` 实时重跑 `@lazyRule=` 拿到新鲜直链与歌词并恢复断点；
    4. 具备有效 `detail_url` 与本地规则的影视/有声书优先回溯 `/detail`（传入 `autoPlayEpisodeTitle` + `initialProgress`）实时拉取新鲜选集与直链；无详情页但有可重算 `source_url` 的视频将 `source_url` 交给 `/player` 重新解析；仅在全部上下文缺失时退化尝试旧 `video_url`。
  - `FavoritesHistoryPage` 与 `AgentActionHandlers` 统一接入 `HistoryReplayService`，并在足迹列表按媒体类型展示对应图标与动作文案（`继续听歌` / `继续听书` / `继续观看`）。

## Impact
- 影响模块：`deepcloud-client` 数据库迁移器与历史 DAO、音频/视频播放与动作路由、足迹管理页与 Agent 续播入口。
- 严格兼容既有历史记录与云端同步字段，零规则硬编码。
