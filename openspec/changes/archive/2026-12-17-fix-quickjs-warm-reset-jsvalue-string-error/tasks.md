# Tasks

## 1. 温热重置与沙箱初始化求值返回值守卫

- [x] 1.1 修改 `lib/core/engine/js_engine/js_engine_warm_reset.dart`：移除顶部独立调用的 `HikerCoreShim.attachJavaCapabilityBridge(globalThis)` 语句，将其移入主重置 IIFE 内部并置于 `__baseGlobalKeys` 残留全局键清理及 `__baseCoreBindings` / `MY_RULE` 恢复之后（包裹 `try { ... } catch (_) {}`），同时在脚本末尾追加 `null;`；通过 `flutter analyze lib/core/engine/js_engine/js_engine_warm_reset.dart` 确认无静态问题。
- [x] 1.2 修改 `lib/core/engine/js_engine/js_engine_sandbox_initializer.dart`：为 `HikerSandboxKernel.buildMicroKernelScript()`、`envScript`、`__baseCoreBindings`、`__basePreRuleSig` 写入等基础设施 `evaluate` 调用补齐 `; null;` 终止符，并为 `String(globalThis.__basePreRuleSig || "")` 读取添加异常回退守卫；通过 `flutter analyze lib/core/engine/js_engine/js_engine_sandbox_initializer.dart` 验证。
- [x] 1.3 修改 `lib/core/engine/isolate/isolate_worker_session.dart` 第 125 行（`Object.defineProperty(...)` 后补 `; null;`）、`lib/core/engine/sandbox/hiker_module_loader.dart`（模块加载脚本尾部补 `null;`）、`lib/core/engine/sandbox/hiker_shim_bridge.dart`（无返回值垫片脚本尾部补 `null;`）以及 `lib/core/engine/bridge/engine_network_bridge.dart` 异步回调 `evaluate` 尾部补 `; null;`；运行 `flutter analyze lib/core/engine/` 确认零告警。

## 2. 温热复用回归测试与台账双写

- [x] 2.1 在 `test/core/warm_isolate_var_sync_test.dart`（或同目录独立专项测试文件）新增回归用例，覆盖“启用 Java 兼容增强且上一页在 `globalThis` 遗留 `Proxy`、`Object.create(null)` 与异常 `toString` 对象时，下一页复用同一温热 Isolate 不抛出 `JSValue cannot convert to string` 并正确重绑 Java 能力桥接”，运行 `flutter test test/core/warm_isolate_var_sync_test.dart`、`flutter test test/features/shared_java_io_quickjs_test.dart` 与 `flutter test test/features/hiker_isolate_runner_test.dart` 全部通过。
- [x] 2.2 按《契约问题台账》双写规范将本次修复与验证结果登记至 `../docs/contracts/2026-12/ledger-2026-12-W3.md` 与 `../契约问题台账.md`，并在根仓执行 `npm run check:file-size` 及端侧执行 `openspec validate --specs` 与 `openspec validate fix-quickjs-warm-reset-jsvalue-string-error` 全部通过。

## Workflow follow-up

- 待所有任务实施并通过验证后，执行 `openspec archive fix-quickjs-warm-reset-jsvalue-string-error` 将变更归档至 `openspec/specs/engine/hiker-sandbox/spec.md`。
