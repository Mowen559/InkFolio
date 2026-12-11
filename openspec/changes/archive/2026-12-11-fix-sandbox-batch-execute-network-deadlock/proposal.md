# 提案: 修复沙箱批处理执行器网络死锁与信封协议断层 (fix-sandbox-batch-execute-network-deadlock)

## 1. 为什么提出此变更 (Why)

用户在海阔视界仿真器（`deepcloud-client`）中使用聚合规则（如《云盘君.简》）执行多源搜索时，界面卡死在 **“加载第 1 页中，进度：1/10”** 且列表空白无结果。
经过深入源码排查，发现以下核心根因链条：
1. **纯 Dart 零 curl 网络桥接键名不匹配导致通道穿透**：
   `engine_network_bridge.dart` 向 `httpFetchSync` 发起请求时使用了 `'rawUrl'`，而 `HikerIsolateRunner._handleHost` 读取的是 `spec['url']`。导致纯 Dart 高性能网络执行器（`HikerHttpExecutor`）收到的 URL 永远为空字符串，使得纯 Dart 通道每一次都静默失效返回空。
2. **纯 Dart 执行器缺少断路器，多候选域名串行探活导致耗时线性累加**：
   规则脚本（如玩偶哥哥等）常内置 5 个备用域名并进行探活。当前沙箱内 `batchExecute` 为串行循环，若多个备用域名均无法直连，`HikerHttpExecutor` 内部缺乏断路器熔断机制，使得 5 个死域名依次等满超时（3s × 5 = 15s），拖死整个聚合搜索。
3. **系统 curl 回退通道选项丢失与超长锁死**：
   因纯 Dart 通道失效掉入系统 curl 时，`executeFetchSync` 漏传了 `withStatusCode` 与 `onlyHeaders` 选项，导致规则调用 `fetch(item, { withStatusCode: true })` 时仅拿到纯 HTML 文本，触发 `JSON.parse` 语法解析异常。并且，Windows 下 curl 超时被底层写死强制 `.clamp(10, 20)` 秒。
4. **批处理缺乏时间预算壁垒（Global Time Budget）**：
   嵌套 `batchExecute`（如外层搜索源中嵌套备用域名探活）缺乏时间上限熔断，单源死等拖垮整个队列。

## 2. 变更内容 (What Changes)

1. **补齐并对齐网络桥接全选项契约 (`lib/core/engine/bridge/engine_network_bridge.dart`)**：
   - 传给 `httpFetchSync` 与回退 `executeFetchSync` 时，双向支持 `'url'` 与 `'rawUrl'`、`'timeout'` 与 `'timeoutMs'`；
   - 完整提取并透传 `withStatusCode`、`onlyHeaders`、`redirect` 等核心信封选项。
2. **宿主通道参数兼容与解构防护 (`lib/core/engine/hiker_isolate_runner.dart`)**：
   - `_handleHost` 接收 `http_fetch` 时，兼容 `spec['url'] ?? spec['rawUrl']` 与 `spec['timeout'] ?? spec['timeoutMs']`，确保纯 Dart 零 curl 通道 100% 命中生效。
3. **纯 Dart 与 curl 双通道统一智能断路器 (`lib/core/engine/hiker_network_bridge.dart` & `hiker_http_executor.dart`)**：
   - 在 `HikerNetworkBridge` 暴露标准断路器接口（`isHostBlocked`, `recordHostFailure`, `resetHostFailure`）；
   - 在 `HikerHttpExecutor` 中接入断路器，单次超时或网络故障后即刻将死域名熔断 20 秒，后续相同域名请求 0ms 秒级跳过；
   - curl 回退超时废除写死 10~20 秒，按调用方参数弹性收敛至 2~6 秒。
4. **`batchExecute` 嵌套时间预算壁垒与进度守护 (`lib/core/engine/sandbox/sandbox_ui_actions_script.dart`)**：
   - 跟踪 `_beDepth` 嵌套深度，对嵌套探活任务赋予 3500ms 强制时间墙，超时自动中断当前探活并推进下一源；
   - 智能进度计数守护，防范规则作者自主递增与引擎递增产生双重累加冲突。

## 3. 验收标准 (Acceptance Criteria)

1. **契约校验**：执行 `openspec validate --all` 100% 通过无报错；
2. **纯 Dart 网络通道生效**：`withStatusCode: true` 正常返回带 `statusCode` 与响应头的 JSON 信封对象；
3. **断路器与超时熔断**：死域名单次超时后立即熔断，后续请求 0ms 拦截，嵌套批处理探活在 3.5 秒内强行收敛；
4. **测试门禁**：`deepcloud-client` 全量单元测试绿色通过（`flutter test`）。
