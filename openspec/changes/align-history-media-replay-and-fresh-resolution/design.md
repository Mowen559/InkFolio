# Design: History Media Replay Routing and Anti-Expiration Fresh Resolution

## 1. 数据模型与无损迁移
- `hk_history` 新增三列（`DatabaseSchemaMigrator.createDB` 与 `ensureTableColumns` 同步自愈）：
  - `media_type TEXT DEFAULT ''`：取值 `video` | `audio` | `audiobook` | `novel` | `comic`。
  - `source_url TEXT DEFAULT ''`：未求值的原始规则动作/条目地址（如 `https://...@lazyRule=.js:...`、`hiker://empty@lazyRule=...`、`x5Rule://...`），用于历史回溯时实时重算新鲜直链。
  - `extra_json TEXT DEFAULT ''`：紧凑 JSON 快照（`isAudio`、`isAudiobook`、`artist`、`coverUrl`、`lyricSource`、`pageParams`、`episodeIndex` 等）。
- 去重键策略（`FavoriteHistoryDao.recordHistory`）：
  - 若 `detailUrl` 有效（非空且非 `hiker://empty`）且非纯单曲音频复用同页入口，保持 `(rule_title, detail_url)` 合并以维持剧集/有声书单卡续播；
  - 若为 `audio` 且 `detailUrl` 为空或 `hiker://empty`（例如搜索/首页直出音乐列表），按 `(rule_title, series_title, episode_title)` 去重，既保留多首听歌记录又不产生重复行。

## 2. 原始源地址（`sourceUrl`）采集链路
- `AudioTrack` 新增可选 `sourceUrl` 字段。
- `HikerMediaRouter.open(...)` 新增可选 `sourceUrl`、`rule`、`pageParams` 参数：
  - `ActionMediaNavExecutor` 与 `ActionNavigationHandler` 调用 `HikerMediaRouter.open` 时，将 `item.url`（原始未求值动作地址）作为 `sourceUrl`、`rule` 作为规则对象透传。
  - `DetailPlaybackRouter._audioTrack` 已持有未求值分集 `url`，同步作为 `sourceUrl` 保留。
- `PlayerPage` 新增可选 `sourceUrl` 参数（`main.dart` `/player` 路由透传），落盘历史时按 `widget.sourceUrl ?? 当前分集未求值 url ?? (需解析则 widget.videoUrl)` 写入 `source_url`。
- `AudioService` 落盘历史时委托 `HistoryReplayService.buildAudioHistoryPayload(...)` 写入 `mediaType`、`sourceUrl`、`picUrl`、`progress`、`duration`、`extraJson`，保持 `audio_service.dart` 体积低于基线。

## 3. 统一回溯决策（`lib/core/history/history_replay_service.dart`）
1. **媒体类型判定 `resolveMediaType(row, matchedRule)`**：
   - 显式优先：`row['media_type']` 或 `extra_json['mediaType']` / `isAudiobook` / `isAudio`。
   - 存量旧记录兜底：依次检测 `video_url` / `source_url` 音频特征（`#isMusic#`、常见音频扩展名）与 `HikerMediaRouter.prefersAudio(matchedRule)` / `rule_title` 关键词，确保旧历史中的音乐/听书同样正确分流。
2. **回溯防失效决策 `planReplay(row, matchedRule, localFileExists)`**：
   - **本地文件存在**（`file://` 或绝对物理路径）：直接按类型走本地播放（音频进 `AudioService`，视频进 `/player`）。
   - **音频（`audio` / `audiobook`）**：
     - 若 `source_url` 可动态求值（`@lazyRule=` / `js:` / `.js:` / `x5Rule://`）：构建 `AudioTrack(url: source_url, sourceUrl: source_url, rule: matchedRule, detailUrl: detailUrl, pageParams: ...)` 交给 `HikerMediaRouter.openAudio`，由 `AudioService` 实时在 Isolate 中求值出新鲜音频直链与歌词；
     - 否则若 `isAudiobook` 且存在有效 `detail_url` 与 `matchedRule`：进入 `/detail`（`autoPlayEpisodeTitle` + `initialProgress`）重新拉取章节并自动续听；
     - 否则退化以 `video_url` 打开音频播放器（绝不进入视频播放器）。
   - **视频（`video`）**：
     - 若存在有效非直链 `detail_url`（非空且非 `hiker://empty`）与 `matchedRule`：优先走原版海阔方式进入 `/detail`（携带 `autoPlayEpisodeTitle` + `initialProgress`），实时刷新选集与直链并自动续播；
     - 否则若 `source_url` 可动态解析（`needsHikerVideoResolution(source_url)`）：将 `source_url` 交给 `/player` 实时重求值；
     - 否则退化以 `video_url` 打开 `/player` 并携带断点进度。
