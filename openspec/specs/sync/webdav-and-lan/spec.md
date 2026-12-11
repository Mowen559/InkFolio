# WebDAV and LAN Sync Capability

## Purpose
This capability specifies bidirectional cross-device data backup, WebDAV remote snapshot synchronization, and local area network (LAN) P2P pairing and asset transfer.

## Requirements

### Requirement: WebDAV Snapshot Versioning
The synchronization manager MUST produce versioned, compressed snapshots containing rule configurations, history records, and user preferences for WebDAV storage.

#### Scenario: Remote Backup Push
- **WHEN** user initiates a cloud backup action
- **THEN** the client packages SQLite entity state into an encrypted JSON bundle and uploads it to the configured WebDAV endpoint with ISO 8601 timestamps.

### Requirement: Zero-Config LAN P2P Handoff
The client SHALL discover and connect to peer devices on the same local subnet using mDNS and WebSocket channels without requiring manual IP address input.

#### Scenario: Peer Discovery and Rule Transmission
- **WHEN** two SeaCloud/DeepCloud clients are open on the same local Wi-Fi network
- **THEN** devices automatically advertise their presence and permit one-click rule list transmission.

### Requirement: Canonical Tombstone Entity Identification and Non-Duplicating Replay
`SyncTombstoneHelper.applyDeletes` and `applySnapshotTombstones` MUST extract `entity_id` before falling back to `id`, MUST NOT recursively wrap `hk_rules_<entityId>_<timestamp>` keys into new tombstones, and `SyncManager.pullFromWebDav` MUST notify the rule list listeners when pulled data updates rules.

#### Scenario: Snapshot Tombstones Containing Both Row Primary Key and Entity ID Do Not Nest
- **WHEN** `applySnapshotTombstones` processes rows exported by `exportAllTombstones` that contain both `id` (`hk_rules_<entityId>_<ts>`) and `entity_id` (`<entityId>`)
- **THEN** `applyDeletes` MUST resolve `<entityId>` as the target entity identifier and MUST NOT create nested `hk_rules_hk_rules_...` tombstones.

#### Scenario: Startup or Manual WebDAV Pull Notifies Rule UI After Merging Changes
- **WHEN** `SyncManager.pullFromWebDav` completes successfully and merges rule or snapshot changes
- **THEN** `RuleImportService.changeNotifier.notifyRuleChanged()` is triggered so the Home page, Sidebar, and Rules Manager stay synchronized with the database.

### Requirement: WebDAV 大包上传超时容错与单列保存即测试表单
WebDAV 备份推送与拉取 MUST 为数据传输配置不低于 120 秒的发送与接收超时并采用分块流式上传（显式携带 `Content-Length`），禁止在编辑配置表单时触发并发备份上传。WebDAV 移动端配置界面 MUST 采用地址、账号、密码、目录各自独占一行的单列布局，并提供「保存配置」动作在落盘持久化后立即自动校验连接有效性，确保配置不会因测试或页面退出而丢失。

#### Scenario: 手机端配置坚果云并推送大体积快照
- **WHEN** 用户在手机端依次填写独立成行的 WebDAV 地址、账号、应用密码与目录并点击「保存配置」，随后点击「推送快照」
- **THEN** 系统先将配置落盘持久化再自动验证连接有效性并反馈结果；推送备份时使用 120 秒发送/接收超时与分块流式上传，不再因 15 秒发送超时而中断。

### Requirement: 云端登录自动回填与注销彻底清除本机 WebDAV 凭据
当云端账号登录并拉取到云端托管的 WebDAV 凭据时，`WebDavSubpage` MUST 监听 `SyncManager` 变更并实时自动回填服务器地址、账号、密码与目录字段。当用户主动注销（`CloudAuthService.logout`）时，客户端 MUST 同时清除内存及本地数据库中的云端登录会话（`cloud_token`/`cloud_refresh_token`/`cloud_user_info`）与本机 WebDAV 凭据（`sys_webdav_config`/`sys_last_sync_timestamp`）并取消待执行的防抖推送，同时保留本地脱机规则、收藏与历史足迹。

#### Scenario: 退出登录后清除设备登录态与 WebDAV 凭据
- **WHEN** 已登录用户点击「退出登录」执行 `CloudAuthService.logout()`
- **THEN** 本机云端 token 与 WebDAV 凭据（地址、账号、应用密码）全部清空且不再残留于数据库或页面输入框中，但本地规则库与历史足迹不受影响。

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
