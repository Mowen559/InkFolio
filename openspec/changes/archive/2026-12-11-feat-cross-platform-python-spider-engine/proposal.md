# Proposal

## Why

海阔视界与 TVBox 生态中存在大量基于 Python 编写的高质量数据爬虫与解析规则（如 DrpyHiker v161 py源、TVBox spider.py）。当前 Flutter 跨端客户端仅具备 QuickJS 引擎，`initChaquopy` 和 Python 桥接在 `hiker_js_shims.dart` 中为空桩，导致这些规则在移动端、TV 端与桌面端无法执行。为了实现 Windows、macOS、iOS、Android 及 Android TV 五端无缝复活老规则资产，必须在客户端中引入安全轻量、首期静默内置且架构支持后续按需下载的跨平台 Python 爬虫引擎。

## What Changes

- **跨平台内嵌 Python 运行时内核**：引入轻量级嵌入式 CPython 静态执行环境，覆盖 Windows、macOS、iOS、Android 和 Android TV 五端。
- **静默内置 + 动态扩展双轨加载器**：首期默认静默内置经过极致裁剪的纯 Python 核心依赖（requests, urllib3, pycryptodome 等约 15MB 压缩包），架构设计支持后续无缝解耦切换为从远程 CDN 按需静默下载。
- **QuickJS 与 Python 全链路适配垫片**：在 `hiker_js_shims.dart` 中完整实现 `PythonHiker` 契约（`initChaquopy`, `runPy`, `callFunc`, `toPyJson`, `callAttr("Spider")`），将老规则对 Chaquopy 的调用无感中继至 Dart 引擎层。
- **TVBox Spider 标准生命周期契约兼容**：对齐 `base.spider.Spider` 基类，支持 `homeContent`, `detailContent`, `searchContent`, `playerContent` 等标准方法及参数透传。
- **Dart Isolate 异步隔离与超时熔断**：Python 解释器在后台独立 Isolate 或工作线程中执行，设置超时熔断与异常捕获，确保重型爬虫执行绝不导致 Flutter UI 掉帧卡顿。

## Capabilities

### New Capabilities
- `engine/python-runtime`: 负责客户端跨平台嵌入式 Python 解释器生命周期管理、依赖路径寻址、纯 Python 库解包与 TVBox Spider 规范执行。

### Modified Capabilities
- `engine/hiker-sandbox`: 在 QuickJS 规则沙箱垫片层扩展 PythonHiker 桥接契约与 `initChaquopy` 协议重定向，将 JS 层发起的 Python 爬虫请求安全投递给 Python 运行时。

## Impact

- 依赖变更：引入 `serious_python` 跨平台插件与 Python 纯静态依赖包，安装包增量约为 15MB。
- 影响代码：
  - `deepcloud-client/lib/core/engine/hiker_js_shims.dart`（注入完整 PythonHiker 垫片）；
  - `deepcloud-client/lib/core/engine/js_engine.dart`（拦截并分发 `__native_py_rpc`）；
  - `deepcloud-client/lib/core/engine/python/`（新增 Python 运行时环境初始化与执行管理器）；
  - `deepcloud-client/assets/python/`（内置最小化运行时压缩包）。
