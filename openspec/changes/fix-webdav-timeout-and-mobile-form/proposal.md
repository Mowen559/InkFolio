# Proposal: Fix WebDAV Upload Send Timeout and Mobile Configuration Layout

## Why
1. **WebDAV 推送在坚果云等限速网盘上频繁报 `DioException [send timeout]`**：当前 `WebDavSyncService._createDio` 将 `sendTimeout` / `receiveTimeout` 统一写死为 `15s`，当本地规则与历史快照达到数 MB 时，在移动网络或坚果云限速通道下 15 秒无法完成发送即被中止；同时 `pushDelta` 完成后又并发触发 `pushBackup` + 时间戳归档，且 `WebDavSubpage` 在每次输入按键触发 `SyncManager.saveWebDavConfig` 时（已登录态下）自动发起 `pushToWebDav`，极易导致并发拥堵和服务端限流超时。
2. **手机端 WebDAV 配置页过于紧凑且缺少显式保存反馈**：账号与密码并排挤在同一行导致标签被截断（`密码/应用...`），用户修改后点击「测试连接」并未持久化保存配置，容易丢配置。

## What Changes
- **修复 WebDAV 上传超时与并发拥堵**：
  - 将 `WebDavSyncService` 读写超时与连接超时解耦：探测连接保持 `15s`，上传/拉取快照与增量使用 `connectTimeout: 20s`、`sendTimeout: 120s`、`receiveTimeout: 120s`，并采用分块 `Stream` + `Content-Length` 上传避免大包阻塞。
  - `SyncManager.saveWebDavConfig` 默认仅持久化配置（不再因编辑输入框触发全量/增量推送），消除编辑时并发请求风暴；`pushDelta` 刷新基底 `latest.json` 改为延迟顺序执行且不阻塞主结果。
- **手机端单列舒展布局与「保存并测试」**：
  - 重构 `WebDavSubpage`：服务器地址、用户名/账号、密码/应用密码（带显隐切换）、远端存储目录全部独立成行，彻底消除手机端横向挤压与文字截断。
  - 将「测试连接」按钮替换为「保存配置」（点击时**先落盘保存配置，再自动校验连通性与目录权限**，确保即便测试失败配置也已被安全记录）。
- **兼容过渡调试签名开关**：
  - `android/app/build.gradle` 支持仅在非 `REQUIRE_RELEASE_SIGNING` 场景下通过 `USE_DEBUG_SIGNING=true` 临时使用本地 debug 签名，方便用户在备份完成前无损覆盖安装到旧 debug 签名手机端。

## Impact
- 影响文件：`webdav_sync_service.dart`、`sync_manager.dart`、`webdav_subpage.dart`、`android/app/build.gradle`。
- 兼容既有 WebDAV 备份格式与多端合流协议。
