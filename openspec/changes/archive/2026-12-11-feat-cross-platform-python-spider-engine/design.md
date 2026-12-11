# Design

## Context

当前 Flutter 客户端通过 `flutter_js` 在独立的 Dart Isolate（`HikerJsEngine`）中运行 QuickJS 沙箱。PC 桌面端历史上通过独立的 `scraper-service`（18000 端口）支撑 Python 爬虫，而 Android/iOS/TV 移动端无法运行独立外部进程，且 iOS 严格禁止动态执行未签名二进制代码。`hiker_js_shims.dart` 中原有的 `initChaquopy` 和 Python 调用目前为空桩。

## Goals / Non-Goals

**Goals:**
- 实现 Windows、macOS、iOS、Android 和 Android TV 五端统一的 Python 爬虫解释执行能力。
- 采用“静默内置 + 架构支持按需下载”双轨制：默认随包内置约 15MB 经过裁剪的纯 Python 核心依赖（`requests`, `urllib3`, `pycryptodome`, `bs4`），加载器具备从本地持久化缓存优先加载、从远程 CDN 静默拉取扩展的能力。
- 100% 对齐老海阔规则中的 `PythonHiker` 契约（`initChaquopy`, `runPy`, `callFunc`, `toPyJson`, `callAttr("Spider")`）。
- 解释器全部在后台工作 Isolate 或专用原生线程中异步执行，单次执行设 10 秒超时熔断，确保 UI 绝不掉帧。

**Non-Goals:**
- 不支持包含复杂 C/C++ 动态链接库的重型扩展（如 OpenCV、PyTorch、Selenium、无头 Chromium）。
- 不破坏端侧“低代码白盒测试器与零内置业务代码”铁律，Python 引擎只作为中立执行容器，不内置任何具体站点的爬虫脚本。

## Decisions

### 1. 采用“双源资产加载器”（Dual-Source Asset Loader）
- **选型与方案**：设计 `PythonRuntimeLoader`，遵循三级寻址查找：
  1. 优先检查本地私有目录 `filesDir/python_runtime/`（支持动态热更新与按需静默下载覆盖）；
  2. 若本地无动态包，自动解压挂载随包内置的 `assets/python/app.zip`；
  3. 若未来打包策略开启纯按需下载模式，触发静默下载管道。
- **收益**：现阶段保证用户开箱即用，未来只需调整配置即可将包体积完全卸载到 CDN。

### 2. QuickJS 与 Dart 之间采用统一 JSON-RPC 消息管道
- **机制**：
  在 `hiker_js_shims.dart` 中注入完整的 `PythonHiker` 门面对象，规则调用 `runPy` 或 `callFunc` 时，统一通过 `sendMessage('__native_py_rpc', jsonPayload)` 与 Dart 通信。
- **协议格式**：
  ```json
  {
    "action": "invoke" | "load" | "init",
    "pyPath": "hiker://files/rules/.../spider.py",
    "func": "homeContent",
    "args": [true]
  }
  ```

### 3. TVBox Spider 规范执行器适配
- **复用既有资产**：将 `scraper-service/app/spider_runner.py` 中经过验证的 `BaseSpider` 抽象与动态加载逻辑移植为端侧通用的内置执行内核，提供 `from base.spider import Spider` 自动注入与 `_FallbackResponse` 网络兜底。

## Risks / Trade-offs

- **体积增量 (~15MB)**：通过预先编译 `.pyc`、剔除标准库非必要模块（测试、GUI、文档）、以及 Android 分 ABI 架构打包，将静态增量控制在 15MB 左右。
- **网络 I/O 阻塞风险**：部分爬虫可能存在网络死循环。在 Dart 调用层增加 `timeout(Duration(seconds: 10))` 强制超时守卫与资源清理。
