# 设计: 修复沙箱批处理执行器网络死锁与信封协议断层 (fix-sandbox-batch-execute-network-deadlock)

## 1. 架构与数据流图

```
JavaScript 沙箱环境 (QuickJS)
   │
   ├─► batchExecute(tasks, listener) [外层: 多源聚合搜索, Depth=1, Budget=25s]
   │       │
   │       ▼
   │   Task 1 (玩偶哥哥): 嵌套 batchExecute(autoUrl) [内层: 多域名探活, Depth=2, Budget=3.5s]
   │       │
   │       ├── 超过 3.5s 强制时间墙 ──► stop = true，秒级中断探活推进至下一源
   │       │
   │       ▼
   ├─► global.fetch(url, { withStatusCode: true, timeout: 3000 })
           │
           ▼
[EngineNetworkBridge]
   │
   ├─► 优先路径: 纯 Dart HikerHttpExecutor (零 curl 依赖, 连接复用, 微秒级分发)
   │       │
   │       ├── 断路器拦截: isHostBlocked(host) ? 0ms 返回错误信封 : 发起请求
   │       ├── 故障捕获: 遇到 TimeoutException / SocketException 立即 recordHostFailure(host, 20s)
   │       └── 成功响应: resetHostFailure(host) 恢复正常状态
   │
   └─► 回退路径: HikerNetworkBridge.executeFetchSync (系统 curl)
           │
           ├── 透传完整 withStatusCode / onlyHeaders 选项
           └── 弹性超时: clamp(2, 30) 秒，单次超时触发 curFail >= 1 熔断 15 秒
```

## 2. 详细接口设计

### 2.1 HikerNetworkBridge 断路器接口
- `static bool isHostBlocked(String host)`
- `static void recordHostFailure(String host, [int durationMs = 20000])`
- `static void resetHostFailure(String host)`

### 2.2 HikerHttpExecutor 接入熔断表
- 请求前：检查 `HikerNetworkBridge.isHostBlocked(host)`，命中则立刻返回 `_errorMeta`；
- 超时/连接失败：捕获 `TimeoutException` 和 `SocketException`，触发 `HikerNetworkBridge.recordHostFailure(host)`；
- 成功返回：触发 `HikerNetworkBridge.resetHostFailure(host)`。

### 2.3 batchExecute 嵌套时间墙设计
- 全局维护 `_beDepth` 计数器；
- 循环开始前记录 `startTime = Date.now()`；
- 当 `_beDepth > 1` 时设定 `maxBudgetMs = 3500`；顶层任务为 `25000`；
- 每次循环前后检查 `Date.now() - startTime > maxBudgetMs`，超时直接 `stop = true` 强行截断。
