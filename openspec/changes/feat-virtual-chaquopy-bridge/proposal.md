# Proposal: Chaquopy 全端虚拟化垫片与旧版 Python 小程序无缝兼容

## Why

以《PY源盒子》为代表的海阔视界原生 Python 小程序，在历史演进中深度绑定了 Android Dalvik 虚拟机与 Java 反射（通过 Rhino 引擎调用 `Packages.dalvik.system.DexClassLoader`、`loadCls("com.chaquo.python.Python")` 以及对 `chaquopy.apk`、`classes.dex`、`arm64-v8a` 和 `libs_py` 目录的存在性探测）。
在当前跨平台（Windows / macOS / iOS / Android / TV）环境下，因宿主非 JVM 容器且架构基于 QuickJS，导致此类优质小程序直接报错 `未找到 Python 扩展` 或 Java 反射缺失。
为了践行《AGENTS.md》中“白盒测试器中立性与零篡改用户规则”红线，客户端引擎必须在沙箱垫片层提供 **Chaquopy 全端虚拟化垫片 (Virtual Chaquopy Bridge)**，使得此类小程序在跨端环境无需修改任何代码即可正常加载并调度底层 Python 爬虫。

## What Changes

- **运行时目录存在性虚拟化**：在 `EngineFileSystemBridge` 中增强 `fileExist` 对目录实体的检测能力；在 `PythonRuntimeLoader` 初始化时自动生成 `data/chaquopy/` 虚拟桩（`chaquopy.apk`, `classes.dex`, `arm64-v8a`, `libs_py`），满足小程序前置探查。
- **Dalvik 与 Java 反射沙箱垫片**：在 `hiker_js_shims.dart` 中为 QuickJS 注入 `Packages.dalvik.system.DexClassLoader`、`java.lang.Class.forName`、`getCurrentActivity` 等轻量虚拟类与方法。
- **Python / Chaquopy 模块级虚拟代理**：在 `findJavaClass` 与 `loadCls` 访问 `com.chaquo.python.Python` 时，提供虚拟 Python 单例，并实现 `pyhub_rt` 辅助模块的 `invoke` 拦截。
- **Invoke 到 TvBoxSpiderAdapter 协议转换**：将小程序的 `invoke(sid, path, ext, pb, namesJson, candsJson)` 转换为底层 `__native_py_rpc` 标准请求，复用跨端 Python 爬虫引擎的 `homeContent`, `categoryContent`, `detailContent`, `searchContent` 执行能力。

## Capabilities

### New Capabilities
- `engine/chaquopy-virtualization`: 负责拦截海阔旧版小程序对 Android Chaquopy、DexClassLoader 及 Java 反射的访问，无感中继至跨端 Python 爬虫运行时。

### Modified Capabilities
- `engine/hiker-sandbox`: 扩展文件系统桥接器 `__native_fileExist` 对目录实体的识别能力，并在 JS 垫片层注入虚拟 Java 类与模块代理。

## Impact

- 保持用户小程序规则代码 100% 原始完整性，无需任何手工修补。
- 零额外体积开销（纯 Dart/JS 虚拟垫片，无原生二进制负担）。
- 兼容 Windows、macOS、iOS、Android、Android TV 全平台。
