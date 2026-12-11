# Proposal: Fix Flutter Client DPoP Device Proof and Post-Login Cloud WebDAV Sync

## Why
1. **Flutter 移动端登录后无法自动拉取/推送云端 WebDAV 配置**：实测云端网关（`gateway`）日志确认，移动端调用 `GET /api/v1/media/sync/webdav` 时被 `JwtAuthGlobalFilter` -> `DeviceProofVerifier` 拦截并抛出 `X-Device-Public-Key is required`（HTTP 401）。
   - 根因在于 `CloudAuthService._resolveDeviceContext()` 登录时将普通设备 ID 字符串当作 `device.publicKey` 上报，后端签发的 JWT 因此绑定了非 `legacy-unbound` 的设备公钥哈希（`dkh`）；但后续调用 `/api/v1/media/sync/webdav` 时既没有真正的 ECDSA P-256 密钥对，也没有携带 `X-Device-Public-Key`、`X-Device-Timestamp`、`X-Device-Nonce`、`X-Device-Proof` 四个设备证明头。
2. **冷启动初始化顺序颠倒**：`lib/main.dart` 先执行 `SyncManager.instance.init()` 再执行 `CloudAuthService.instance.init()`，导致 `SyncManager.init()` 判断 `CloudAuthService.instance.isLoggedIn` 永远为 `false`，冷启动永不自动补拉云端 WebDAV 配置。
3. **静默吞错导致排查黑盒**：`pullWebDavConfigFromCloud()` 遇错直接 `catch` 并返回 `false`，登录页与 WebDAV 页面均无状态提示，也没有手动刷新云端配置入口。

## What Changes
- 新增 `lib/core/auth/device_proof_signer.dart`：基于 `pointycastle` 实现持久化 ECDSA P-256 (`secp256r1`) 密钥对生成、标准 X.509 SPKI Base64 公钥导出及 `SHA256withECDSA` DER 签名（完全对齐后端 `DeviceProofVerifier` 与桌面端 `device-identity.ts`）。
- 升级 `lib/core/auth/cloud_auth_service.dart`：
  - 登录时上报真实 ECDSA SPKI Base64 公钥；
  - 所有需 JWT 鉴权的云端请求统一注入 4 个 DPoP 设备证明头；
  - 记录并暴露 `lastWebDavSyncStatus` 便于 UI 展示实际同步结果。
- 升级 `lib/core/sync/sync_manager.dart`：统一复用 `CloudAuthService` 的签名请求头方法，避免绕过 DPoP 校验。
- 修复 `lib/main.dart`：调整为先初始化 `CloudAuthService`，再初始化 `SyncManager`。
- 升级 `cloud_auth_subpage.dart` 与 `webdav_subpage.dart`：展示云端 WebDAV 拉取状态并在 WebDAV 页提供「从云端同步配置」按钮。

## Impact
- 影响文件：`device_proof_signer.dart`（新增）、`cloud_auth_service.dart`、`sync_manager.dart`、`main.dart`、`cloud_auth_subpage.dart`、`webdav_subpage.dart` 及新增单测 `device_proof_signer_test.dart`。
- 不改动后端鉴权安全级别，完全遵守网关 DPoP 安全契约。
