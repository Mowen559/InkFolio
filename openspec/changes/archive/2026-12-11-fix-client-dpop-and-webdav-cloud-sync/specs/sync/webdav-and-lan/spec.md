## ADDED Requirements

### Requirement: 移动端 ECDSA P-256 设备持有证明 (DPoP) 签名
移动端在向云端 `iam-service` 登录时 MUST 上报持久化的标准 X.509 SPKI Base64 编码 ECDSA P-256 公钥；在调用任何受网关 JWT 保护的云端接口（包括 `GET/POST /api/v1/media/sync/webdav`）时 MUST 附带 `X-Device-Public-Key`、`X-Device-Timestamp`、`X-Device-Nonce` 与 `X-Device-Proof` 四个签名请求头，以确保通过网关 `DeviceProofVerifier` 校验。

#### Scenario: 移动端登录并自动拉取云端托管的 WebDAV 配置
- **WHEN** 用户在移动端输入账号密码并成功登录云端通行证
- **THEN** 移动端上报真实 ECDSA P-256 SPKI 公钥并携带完整 DPoP 请求头调用 `GET /api/v1/media/sync/webdav`，成功拉取云端加密托管的 WebDAV 配置并自动保存到本地及回填至 WebDAV 设置页。

### Requirement: 启动初始化顺序保障与同步状态可观测
客户端冷启动时 MUST 先完成 `CloudAuthService.init()` 恢复登录态，再执行 `SyncManager.init()` 触发已登录态下的云端 WebDAV 自动拉取；WebDAV 设置页在已登录状态下 MUST 提供「从云端同步配置」手动触发入口并反馈同步结果（成功/云端暂无/错误原因）。

#### Scenario: 已登录用户冷启动应用自动恢复云端 WebDAV
- **WHEN** 已登录用户重新启动客户端应用
- **THEN** `CloudAuthService.init()` 先将 `isLoggedIn` 置为 `true`，随后 `SyncManager.init()` 自动携带 DPoP 请求头拉取云端 WebDAV 配置并更新本地状态。
