# Tasks: Fix Flutter Client DPoP and Cloud WebDAV Sync

- [x] 1.1 新增 `lib/core/auth/device_proof_signer.dart` 实现 ECDSA P-256 密钥持久化、SPKI Base64 公钥导出及 DPoP DER 签名
- [x] 1.2 更新 `lib/core/auth/cloud_auth_service.dart` 使用真实 ECDSA 公钥并在 WebDAV 同步请求中注入 DPoP 请求头与状态记录
- [x] 1.3 更新 `lib/core/sync/sync_manager.dart` 复用 `CloudAuthService` 签名请求通道
- [x] 1.4 修复 `lib/main.dart` 初始化顺序：先 `CloudAuthService.init()` 再 `SyncManager.init()`
- [x] 1.5 更新 `cloud_auth_subpage.dart` 与 `webdav_subpage.dart` 展示同步状态并提供「从云端同步配置」按钮
- [x] 1.6 编写 `test/features/device_proof_signer_test.dart` 并运行相关单元测试与 Android Release APK 编译验证
