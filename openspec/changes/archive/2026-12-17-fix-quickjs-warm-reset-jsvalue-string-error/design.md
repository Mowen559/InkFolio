# Design

## Context

详见 `proposal.md`（Why）。核心约束如下：
- 端侧使用 `flutter_js`（`QuickJsRuntime2`）在 Worker Isolate 中执行规则沙箱。只要 `jsRuntime.evaluate(...)` 执行的脚本没有在 JS 侧抛出异常，QuickJS FFI 桥接层便会自动通过 `_jsToDart` 与 `result?.toString()`（底层调用 `jsToCString`）读取脚本最后一个表达式的完成值。
- 业务脚本执行器（`JsEngineCodeExecutor.executeCode`、`executePreRule`、`HikerSelectorExecutor._evaluateInlineJs`）已经包含 Dart 侧 `try/catch` 保护或尾部 `null;` 守卫；但 Worker 会话启动、冷启动初始化、垫片/模块加载以及温热重置（`JsEngineWarmReset.applyWarmReset`）中仍存在多处返回 `globalThis`、`global.$`、函数或对象映射表且缺少 `null;` 终止符的 `evaluate` 调用。
- 尤其是温热复用分支：`JsEngineWarmReset.applyWarmReset` 第 29 行先执行返回 `globalThis` 的 `HikerCoreShim.attachJavaCapabilityBridge(globalThis)`，第 44~54 行才清理上一页遗留的全局键，且整个温热复用路径的异常会直接沿 `isolate_worker_session.dart` → `HikerIsolateRunner` → UI 错误页冒出为 `Bad state: Exception: JSValue cannot convert to string`。

## Goals / Non-Goals

**Goals:**
- 消除温热 Isolate 复用与冷启动初始化所有基础设施 `evaluate` 调用触发 `JSValue cannot convert to string` 的根因。
- 保证 `JsEngineWarmReset.applyWarmReset` 严格按「清理上一页非基线全局键 → 同步规则上下文与变量 → 重绑核心与 Java 能力桥接」顺序执行，且全部以 `null;` 终止。
- 在不降低温热复用池命中率与性能的前提下，确保新增单测可稳定复现并拦截该类回归。

**Non-Goals:**
- 不分叉或修改第三方包 `flutter_js` 源码（保持外部依赖升级兼容）。
- 不关闭 `HikerIsolateWarmPool` 温热复用机制。
- 不更改 `HomeStateViews.buildError` 与 `HikerIsolateRunner` 既有的错误上报语义（真实业务异常仍应正常销毁损坏 Isolate 并暴露诊断信息）。

## Decisions

### 决策 1：在端侧 JS 包装层统一收敛完成值，而非修改 `flutter_js` 原生库
- **选择**：对所有不依赖 `evaluate` 返回值的内部基础设施脚本，统一在末尾显式补齐 `; null;`（或纳入不返回对象的 IIFE）；对极少数需读取字符串结果的探针（如 `String(globalThis.__basePreRuleSig || "")`）增加安全 `try/catch` 兜底。
- **替代方案**：修改 `.pub-cache` 中的 `flutter_js` `QuickJsRuntime2.evaluate` 增加 `evaluateVoid` 或 `try/catch`。由于 `flutter_js` 属于外部 Pub 依赖，本地补丁无法随仓库分发且会在 `flutter pub get` 时丢失，故不采用。

### 决策 2：重构 `JsEngineWarmReset.applyWarmReset` 执行顺序与 Java 桥接重绑时机
- **选择**：移除 `applyWarmReset` 顶部单独的 `jsRuntime.evaluate('if(globalThis.__hikerJavaEnhanced ...)')` 调用，将其迁入主重置 IIFE 内部并置于**清理 `__baseGlobalKeys` 之外的残留键之后**（或紧随 `MY_RULE` / `__syncRuleDynamicBindings` 之后），并用 `try { ... } catch (_) {}` 包裹；同时在主 IIFE 末尾与外层补齐 `null;` 返回值。
- **理由**：
  1. 先清理上一页在 `globalThis` 上遗留的任意对象/代理/异常键，再重绑 `HikerCoreShim.attachJavaCapabilityBridge`，彻底避免旧页面状态污染新桥接初始化；
  2. 减少一次跨 FFI 的 `jsRuntime.evaluate` 往返；
  3. 即使规则侧覆盖了某些全局属性，IIFE 内的 `try/catch` 也能避免重置脚本把未处理的复杂对象暴露给 `jsToCString`。

### 决策 3：全量对齐其余冷启动 `evaluate` 无返回值调用点
- **选择**：同步检查并收敛以下位置，统一末尾返回 `null;` 或改为只读/异常隔离：
  - `isolate_worker_session.dart` 第 125 行（`Object.defineProperty(globalThis, "__hikerJavaEnhanced", ...)` 原返回 `globalThis`）；
  - `js_engine_sandbox_initializer.dart` 第 125、177、181、214、234、253 行；
  - `hiker_module_loader.dart` / `module_resolver_api_script.dart` 末尾（原 `window.$$$ = global.$;` 返回 `global.$`）；
  - `hiker_shim_bridge.dart` 各注入调用及 `engine_network_bridge.dart` 回调注入；
  - `hiker_sandbox_kernel.dart` 构建脚本尾部统一补 `null;`。
- **理由**：避免后续因垫片或规则扩展导致冷启动初始化路径出现同类 `jsToCString` 转换崩溃，符合最小改动原则与《AGENTS.md》极简行数规范。

## Risks / Trade-offs

- **[Risk] 依赖 `evaluate` 返回值的调用点被误加 `null;`** → **Mitigation**: 逐一核对每处 `jsRuntime.evaluate(...)` 是否读取 `.stringResult` / `.rawResult` / `isError`。仅对完全忽略返回值（或仅检查 `isError`）的初始化/注入语句追加 `null;`；像 `String(globalThis.__basePreRuleSig || "")`、`1+1`、`JSON.stringify(...)` 等依赖返回值的位置保持原返回值并仅增加异常处理。
- **[Risk] 将 `attachJavaCapabilityBridge` 移入 `applyWarmReset` IIFE 后，如果 `HikerCoreShim` 依赖 `globalThis.MY_RULE` 或 `globalThis.__nativeNsResolver` 的时序发生变化** → **Mitigation**: 在清除旧非基线全局键且恢复 `__baseCoreBindings` 与 `MY_RULE` 后立即调用 `invalidate()` 与 `attachJavaCapabilityBridge(g)`，既保留原有上下文可见性，又确保运行在洁净全局空间内，并通过 `shared_java_io_quickjs_test.dart` 与新增温热复用回归测试实测验证。
