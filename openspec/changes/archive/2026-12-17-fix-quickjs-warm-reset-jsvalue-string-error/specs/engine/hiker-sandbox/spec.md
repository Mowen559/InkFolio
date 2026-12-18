# Spec Delta

## ADDED Requirements

### Requirement: 温热 Isolate 重置与基础设施求值返回值安全边界
沙箱在冷启动初始化、垫片/模块加载以及温热 Isolate 复用重置阶段执行的内部基础设施 JS 脚本，MUST 以安全原始值（`null` 或原始字符串/布尔值）作为脚本末尾求值结果，并在温热重置时先清理上一页残留全局键再重绑 Java 能力桥接，防止 QuickJS FFI 对复杂对象、代理对象或无原型对象执行隐式字符串转换而抛出 `JSValue cannot convert to string`。

#### Scenario: 上一页残留代理或无原型对象且启用 Java 兼容增强时复用温热 Isolate
- **WHEN** 规则启用 Java 兼容增强，上一页执行在 `globalThis` 上遗留了 `Proxy`、无原型对象（`Object.create(null)`）或自定义 `toString` 异常对象，随后下一页通过温热复用池接管同一 Isolate 执行温热重置与后续页面规则
- **THEN** 沙箱 MUST 先清除非基线全局属性再执行 Java 能力桥接重绑，且所有内部重置求值均返回安全原始值
- **AND** 下一页首进加载 MUST 正常完成，不得抛出 `Exception: JSValue cannot convert to string` 或触发重试兜底页面

#### Scenario: 冷启动初始化与垫片注入不返回复杂全局对象
- **WHEN** 沙箱在新建 Worker Isolate 中依次注入微内核、环境变量、通用垫片、模块加载器及核心绑定备份脚本
- **THEN** 各初始化求值脚本 MUST 以安全原始值（如 `null;`）结尾，避免 QuickJS 桥接层对 `globalThis`、`global.$` 或函数映射表调用 `jsToCString`
- **AND** 沙箱仍 MUST 保留全部既有全局绑定与 `preRule` / `executeCode` 行为契约
