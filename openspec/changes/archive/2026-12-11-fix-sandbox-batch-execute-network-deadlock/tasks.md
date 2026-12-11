# 任务清单: fix-sandbox-batch-execute-network-deadlock

- [x] 1. 修复网络桥接选项解构与纯 Dart 宿主契约 (`lib/core/engine/bridge/engine_network_bridge.dart`)
- [x] 2. 增强 Isolate 宿主接收端参数兼容 (`lib/core/engine/hiker_isolate_runner.dart`)
- [x] 3. 优化系统 curl 弹性超时与信封参数透传 (`lib/core/engine/hiker_network_bridge.dart`)
- [x] 4. 优化 `batchExecute` 进度计数智能防重机制 (`lib/core/engine/sandbox/sandbox_ui_actions_script.dart`)
- [x] 5. 为 `HikerNetworkBridge` 开放通用断路器接口并打通 `HikerHttpExecutor` (`lib/core/engine/hiker_network_bridge.dart` & `hiker_http_executor.dart`)
- [x] 6. 为 `batchExecute` 引入嵌套批处理时间墙预算守卫 (`lib/core/engine/sandbox/sandbox_ui_actions_script.dart`)
- [x] 7. 编写针对断路器秒级拦截与嵌套批处理时间墙的专项单元测试
- [x] 8. 运行全量测试验证与 `openspec validate --all` 校验
