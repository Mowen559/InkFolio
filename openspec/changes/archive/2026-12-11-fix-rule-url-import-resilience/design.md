# 设计文档: 规则直链口令导入高可用下载与诊断透传

## 1. 架构与数据流

```text
rule://<Base64> / ￥home_rule_url￥<URL> / https://...
  │
  ▼
RuleTextResolver._resolveSingleUnit
  │  提取目标直链 URL（过滤尾随空白）
  ▼
AppHttpClient.fetchTextDetailed(url, timeoutMs: 15000)
  ├── 1. Dio 双通道尝试 (directDio [首跳 connect<=4500ms] -> dio [系统代理])
  │      - 若得到非空且非伪错误 HTML 内容 -> 直接返回 (body, statusCode)
  │      - 若首通道为空响应且仍有下一客户端 -> continue（禁止提前 break）
  ├── 2. ResilientHttpConnector.send (DoH 223.5.5.5/1.12.12.12 + IPv4 SNI 并发竞速)
  │      - 若排除系统 IP 后 DoH 候选为空，允许对未拉黑 DoH IPv4 发起 SNI 直连
  │      - 命中字节流后通过 ResponseCharsetDecoder.decodeBytes 解码返回
  └── 3. 全部通道失败 -> 返回 (body: '', statusCode, error: 可读故障摘要)
```

## 2. 关键不变量与防回归约束

1. **向后兼容 `AppHttpClient.fetchText`**：既有 30+ 处 `fetchText(..., silent: true)` 调用方依赖其在失败时静默返回 `''` 而不抛异常。`fetchText` 保持 `Future<String>` 签名与静默返回 `''` 行为，内部复用 `fetchTextDetailed` 从而同步获得空响应回退与 `ResilientHttpConnector` 兜底增益。
2. **保留 `ResilientDnsResolver.markDeadIp` 单测语义**：不在轨道 1 失败时预先把所有系统 IPv4 写入 `_deadIpCache`，避免 IPv6 或代理故障误杀有效 IPv4 节点；仅在 `fixedIp` 真实建连/请求失败时写入 `_deadIpCache`。
3. **文件行数控制**：
   - `http_client.dart`（当前 258 行）保持在 350 行以内；
   - `resilient_http_connector.dart`（当前 317 行）保持在 330 行以内；
   - `rule_text_resolver.dart`（当前 427 行）保持在 460 行以内，严禁触碰 500 行红线。
