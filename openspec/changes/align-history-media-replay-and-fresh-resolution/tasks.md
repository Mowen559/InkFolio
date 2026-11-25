# Tasks: Align History Media Replay Routing and Anti-Expiration Fresh Resolution

## 1. OpenSpec 规范校验
- [x] 1.1 创建 `align-history-media-replay-and-fresh-resolution` 提案与规格文档
- [x] 1.2 运行 `openspec validate align-history-media-replay-and-fresh-resolution` 与 `openspec validate --specs`

## 2. 数据库与历史写入上下文补全
- [x] 2.1 在 `database_schema_migrator.dart` 为 `hk_history` 新增 `media_type`、`source_url`、`extra_json` 列与无损迁移
- [x] 2.2 在 `favorite_history_dao.dart` 与 `app_database.dart` 支持新字段读写与单曲音频合理去重
- [x] 2.3 在 `music_track.dart`、`hiker_media_router.dart`、`action_media_nav_executor.dart`、`action_navigation_handler.dart`、`detail_playback_router.dart`、`player_page.dart`、`player_playback_part.dart`、`audio_service.dart`、`main.dart` 透传并落盘 `mediaType`、`sourceUrl` 与 `extraJson`

## 3. 统一历史回溯调度器与入口接入
- [x] 3.1 新建 `lib/core/history/history_replay_service.dart` 实现媒体类型判定、防失效回溯规划与统一执行器
- [x] 3.2 在 `favorites_history_page.dart` 与 `agent_action_handlers.dart` 接入 `HistoryReplayService` 并按媒体类型区分图标与操作文案

## 4. 测试、校验与真机安装
- [x] 4.1 新建 `test/features/history_replay_service_test.dart` 覆盖音乐不分流到视频、旧历史兼容、动态 `source_url` 重求值、影视 `detail_url` 防过期回溯与本地文件直连等核心场景
- [x] 4.2 运行 `node scripts/check-file-size.js`、`openspec validate`、`flutter analyze` 与 `flutter test`
- [x] 4.3 编译 `arm64-v8a` Release APK 并安装至手机 `35384df3`
