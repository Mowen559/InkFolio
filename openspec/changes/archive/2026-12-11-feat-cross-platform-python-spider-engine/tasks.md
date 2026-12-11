# Tasks

## 1. 基础设施与双源运行时加载器

- [x] 1.1 在 `pubspec.yaml` 中配置 `serious_python` 与 `assets/python/` 资源打包声明
- [x] 1.2 实现 `PythonRuntimeLoader`，优先寻址本地持久化目录 `filesDir/python_runtime/`，未命中时回退挂载内置 `assets/python/app.zip`
- [x] 1.3 预留支持后续不内置时的 CDN 静默按需拉取、SHA256 校验与解压扩展接口

## 2. Dart 异步隔离执行引擎与 TVBox Spider 适配

- [x] 2.1 实现 `HikerPythonRunner` 调度层，基于 Dart 后台工作 Isolate 或原生线程池运行，配置 10 秒强制超时熔断
- [x] 2.2 移植并内置 `BaseSpider` 契约抽象基类与基础网络层兜底，对齐 `homeContent`, `detailContent`, `searchContent` 等标准方法
- [x] 2.3 在 `lib/core/engine/js_engine.dart` 中注册 `__native_py_rpc` 消息中继监听，完成 JSON 请求与响应的反序列化

## 3. QuickJS 沙箱垫片与老规则兼容

- [x] 3.1 改造 `lib/core/engine/hiker_js_shims.dart`，移除 `initChaquopy` 空桩，完整实现 `PythonHiker` 门面与 Chaquopy 兼容接口
- [x] 3.2 补齐 `runPy`, `callFunc`, `toPyJson`, `callAttr("Spider")` 的方法映射与异常安全捕获
- [x] 3.3 接入 `EngineFileSystemBridge`，实现 `hiker://` 虚拟路径向真实物理文件路径的透明解析

## 4. 端到端验证与契约门禁

- [x] 4.1 编写集成测试验证 `PythonRuntimeLoader` 的内置资源解压与加载机制
- [x] 4.2 使用真实 TVBox `spider.py` 爬虫源用例测试 `homeContent` 和 `searchContent` 的数据解析闭环
- [x] 4.3 运行 `openspec validate` 与全量测试套件，确保 100% 契约验证通过
