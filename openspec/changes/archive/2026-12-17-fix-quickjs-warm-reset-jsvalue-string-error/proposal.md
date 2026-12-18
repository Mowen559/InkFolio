# Proposal

## Why

在 Android 端使用 QuickJS 规则沙箱并命中温热 Isolate 复用池（如从首页/列表/搜索进入影视二级详情页）时，沙箱初始化与温热重置路径中部分 `jsRuntime.evaluate(...)` 调用未在脚本末尾显式返回安全原始值（`null;`），且 `JsEngineWarmReset.applyWarmReset` 在清理上一页残留全局键之前就调用了返回 `globalThis` 的 `HikerCoreShim.attachJavaCapabilityBridge(globalThis)`。这导致 QuickJS C 桥接层（`jsToCString`）尝试将包含代理对象或无原型对象等不可序列化属性在内的复杂 JS 值转换为 Dart 字符串，从而抛出 `Bad state: Exception: JSValue cannot convert to string` 阻断首进加载（用户必须点击「重试」销毁该池化 Isolate 并触发冷启动才能恢复）。

## What Changes

- 规范化 `HikerJsEngine` 冷启动与温热复用路径中的所有基础设施级 `jsRuntime.evaluate(...)` 求值守卫：脚本末尾统一追加安全原始值终止符（`null;`），杜绝 QuickJS 尝试对 `globalThis`、`global.$`、函数对象或绑定的基础设施表执行隐式 `_jsToDart` 与 `jsToCString` 转换。
- 调整 `JsEngineWarmReset.applyWarmReset` 的执行顺序与容错边界：先清理上一页遗留的全局污染键并重置核心上下文，再在内部幂等重新挂载 `HikerCoreShim.attachJavaCapabilityBridge(globalThis)`，并为温热重置中的 `String(globalThis.__basePreRuleSig || "")` 读取与 `eval` 增加防御性异常兜底。
- 补充温热 Isolate 复用专项回归测试，覆盖“上一页在 `globalThis` 残留 `Proxy` / `Object.create(null)` / 不可转字符串对象且启用 Java 增强桥接后，下一页复用同一温热 Isolate”场景，确保不抛出 `JSValue cannot convert to string`。
- 本次变更不修改 `flutter_js` 第三方包源码，不改变 `HikerIsolateWarmPool` 复用池淘汰策略与上层 UI 错误展示契约。

## Capabilities

### New Capabilities

（无）

### Modified Capabilities

- `engine/hiker-sandbox`: 新增对温热 Isolate 重置及沙箱基础设施 `evaluate` 边界的强约束，要求初始化与温热重置脚本必须以安全原始值终止并在清理残留全局状态后再重绑桥接能力，防止触发 `JSValue cannot convert to string`。

## Impact

- 沙箱初始化与温热重置：`lib/core/engine/js_engine/js_engine_warm_reset.dart`、`lib/core/engine/js_engine/js_engine_sandbox_initializer.dart`
- Worker 会话与模块/垫片注入：`lib/core/engine/isolate/isolate_worker_session.dart`、`lib/core/engine/sandbox/hiker_module_loader.dart`、`lib/core/engine/sandbox/hiker_shim_bridge.dart`、`lib/core/engine/sandbox/hiker_sandbox_kernel.dart`、`lib/core/engine/bridge/engine_network_bridge.dart`
- 回归测试：`test/core/warm_isolate_var_sync_test.dart`（或同目录独立沙箱温热重置测试文件）
- 台账与门禁：主仓 `docs/contracts/2026-12/ledger-2026-12-W3.md`、`契约问题台账.md`、`npm run check:file-size`、`flutter analyze` 与 `flutter test`
