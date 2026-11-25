# Design: Fix WebDAV Timeout and Mobile Form Layout

## 1. WebDAV 传输稳定性设计
- `_createDio(config, {connectTimeout, transferTimeout})`：
  - 连接测试：`connectTimeout = 12s`, `transferTimeout = 15s`
  - 备份推送 / 拉取：`connectTimeout = 20s`, `transferTimeout = 120s`（`sendTimeout` 与 `receiveTimeout` 均 120s，适配坚果云大包上传与移动网络抖动）
- 分块流式 PUT 上传辅助方法 `_putJsonBytes(dio, url, bytes)`：将 `Uint8List` 按 64KB 切片为 `Stream<List<int>>` 并显式声明 `Content-Length` 与 `Content-Type: application/json; charset=utf-8`，避免一次性缓冲卡死与 411 错误；发送超时错误自动输出带体积说明的中文友好诊断。
- `SyncManager.saveWebDavConfig` 移除保存配置时盲目 `unawaited(pushToWebDav())` 的副作用，防止用户输入过程或仅保存配置时触发并发上传拥塞。

## 2. 手机端单列表单与「保存配置（含连通性校验）」
- `WebDavSubpage` 所有 4 个核心输入框均独占一行（纵向间距 14px）：
  1. WebDAV 服务器地址（`keyboardType: TextInputType.url`）
  2. 用户名 / 账号（`keyboardType: TextInputType.emailAddress`）
  3. 密码 / 应用密码（`obscureText` 可通过右侧眼睛图标切换）
  4. 远端存储目录（默认 `/deepcloud`）
- 移除输入框 `onChanged` 逐字写库与触发同步的副作用，改为显式「保存配置」主动作（点击后立即 `await _saveConfig()` 持久化，再自动执行 `testConnectionDetailed`，向用户反馈“已保存 + 连通性检测结果”）；「推送快照」与「拉取恢复」前同样先 `await _saveConfig()`。
