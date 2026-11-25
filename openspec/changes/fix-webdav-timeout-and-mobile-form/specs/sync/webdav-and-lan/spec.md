## ADDED Requirements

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

