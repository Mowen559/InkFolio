# engine/chaquopy-virtualization Specification

## Purpose
TBD - created by archiving change feat-virtual-chaquopy-bridge. Update Purpose after archive.

## Requirements

### Requirement: Chaquopy Java 反射与类加载虚拟化
沙箱 MUST 提供对 `Packages.dalvik.system.DexClassLoader`、`java.lang.Class.forName`、`org.mozilla.javascript.NativeJavaClass` 以及 `com.chaquo.python.Python` 的虚拟实现。

#### Scenario: 小程序初始化 Chaquopy 反射
- **GIVEN** 小程序在 QuickJS 沙箱中调用 `new Packages.dalvik.system.DexClassLoader(...)` 或 `findJavaClass('com.chaquo.python.Python')`
- **WHEN** 脚本执行类加载或初始化检查
- **THEN** 系统 MUST 返回虚拟代理对象，`isStarted()` 返回 `true`，且不抛出语法或类型异常。

### Requirement: invoke 调度转码与 TVBox 协议桥接
沙箱代理的 `pyhub_rt` 模块 MUST 能够拦截 `invoke(sid, path, ext, pb, namesJson, candsJson)` 调用，并安全分发给跨端 Python 运行时。

#### Scenario: 触发首页数据加载
- **GIVEN** 用户在小程序中选择了一个 py 爬虫源并触发 `homeData`
- **WHEN** 小程序调用 `rt.callAttr('invoke', sid, path, ext, pb, namesJson, candsJson)`
- **THEN** 虚拟垫片 MUST 正确解构出方法名与入参，经由 `__native_py_rpc` 调用底层 `HikerPythonRunner`，并将 JSON 结果按旧版规约包装返回。
