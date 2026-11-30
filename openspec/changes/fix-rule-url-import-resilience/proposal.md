# 提案: 修复规则直链口令 (`rule://` / `home_rule_url`) 移动端拉取失败与静默吞错问题 (fix-rule-url-import-resilience)

## 1. 为什么提出此变更 (Why)

用户导入 `rule://<Base64>`（内部解码为 `￥home_rule_url￥https://...`）或远端规则直链时，在移动网络（尤其是 5G IPv6 / Cloudflare 节点 / 存在系统代理的环境）下频繁报错：
`未能从规则直链下载到有效规则内容: <url>`，即使该直链在常规网络下正常返回 HTTP 200 与完整规则 JSON。

根因排查如下：
1. **`AppHttpClient.fetchText` 吞掉全部网络异常且未接入 `ResilientHttpConnector`**：`fetchText` 仅走普通 `Dio` + 系统 DNS，在移动 5G IPv6 不通或节点握手超时时不会启用 DoH（`223.5.5.5` / `1.12.12.12`）与 IPv4 Happy Eyeballs 竞速，直接返回空字符串 `''`，上层无法区分超时/DNS/TLS/HTTP 状态码错误。
2. **`AppHttpClient.fetchText` 首选客户端空响应提前 `break`**：`clients = [directDio, dio]` 时，若 `directDio` 收到空 body 会直接 `break` 跳过 `dio` 代理通道；且 `directDio` 未限制首跳建连超时，弱网直连失败前耗尽总预算。
3. **`ResilientHttpConnector` 误将全部系统 IPv4 标记死亡**：当轨道 1 因 IPv6 或代理故障失败时，`_captureSystemIpsQuickly` 把所有系统 IPv4 一起加入 `markDeadIp` 与 `excludeIps`，若 DoH 返回相同 IPv4 集合，轨道 3 候选列表直接为空而放弃竞速。
4. **`RuleTextResolver` 缺少诊断透传**：`home_rule_url` 与纯 HTTP 直链下载失败时仅统一抛出「未能从规则直链下载到有效规则内容」。

## 2. 变更内容 (What Changes)

1. 加固 [resilient_http_connector.dart](../../../lib/core/network/resilient_http_connector.dart)：Track 1 失败时不再盲目将全部系统 IPv4 提前 `markDeadIp` 封死；当排除系统 IP 后候选为空时，保留 DoH 解析出的未失效 IPv4 继续通过 SNI 竞速建连（真正单 IP 失败再由 `_raceCandidateIps` 标记 `markDeadIp`）。
2. 增强 [http_client.dart](../../../lib/core/network/http_client.dart)：新增 `fetchTextDetailed`（保留 `fetchText` 现有静默降级契约不变），修复非末尾客户端空响应直接 `break` 跳过回退的问题，收敛 `directDio` 首跳建连切片，并在 `Dio` 双通道失败或为空时自动回退至 `ResilientHttpConnector.send` + `ResponseCharsetDecoder.decodeBytes`，同时返回结构化 `statusCode` 与可读网络错误原因。
3. 更新 [rule_text_resolver.dart](../../../lib/core/market/import/rule_text_resolver.dart)：在 `home_rule_url` 与纯 HTTP 直链解析路径改用 `fetchTextDetailed`（并支持 `@visibleForTesting` 注入），将具体网络错误原因或 HTTP 状态码透传至异常消息。
4. 补充单元测试覆盖：验证 `rule://<Base64(￥home_rule_url￥...)>` 成功解包、IPv4 Happy Eyeballs 绕过失效系统节点恢复，以及失败时准确透传网络诊断原因。

## 3. 验收标准 (Acceptance Criteria)

1. `openspec validate fix-rule-url-import-resilience --strict` 与 `openspec validate --specs` 100% 通过；
2. 规则直链下载在常规直连、代理回退与 DoH IPv4 竞速三条通道下均可稳定获取规则正文；
3. 当直链确实不可达或返回错误状态码时，错误提示包含明确诊断原因而非仅返回笼统空响应提示；
4. `dart analyze`、`flutter test` 与主仓 `npm run check:file-size` 全部通过。
