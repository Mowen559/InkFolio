# Tasks: feat-virtual-chaquopy-bridge

## 1. 规范与脚手架准备
- [x] 1.1 编写 OpenSpec 提案、设计与 Capability 规格说明并通过校验 <!-- id: 1.1 -->
- [x] 1.2 在 `EngineFileSystemBridge` 增加对目录型实体的存在性判定 (`Directory.existsSync`) <!-- id: 1.2 -->
- [x] 1.3 在 `PythonRuntimeLoader` 增加 `data/chaquopy/` 虚拟桩脚手架自动生成逻辑 <!-- id: 1.3 -->

## 2. QuickJS Java 反射与 Chaquopy 垫片实现
- [x] 2.1 在 `hiker_js_shims.dart` 注入 `Packages.dalvik.system.DexClassLoader` 与 `org.mozilla.javascript.NativeJavaClass` 虚拟宿主 <!-- id: 2.1 -->
- [x] 2.2 在 `findJavaClass` / `loadCls` 注入 `com.chaquo.python.Python` 虚拟门面与系统模块代理 <!-- id: 2.2 -->
- [x] 2.3 在 `pyhub_rt` 虚拟模块实现 `invoke` 拦截，将请求转码并分发至 `__native_py_rpc` <!-- id: 2.3 -->

## 3. 端到端测试与集成验证
- [x] 3.1 编写 `py_source_box_evaluation_test.dart` 验证 `findRuntime` 与 `core.diagnose()` 检测全绿 <!-- id: 3.1 -->
- [x] 3.2 模拟注入一个真实的 TVBox Python Spider 源，测试 `core.homeData` 触发 `invoke` 并成功返回视频分类和海报数据 <!-- id: 3.2 -->
- [x] 3.3 运行全量单元测试与 OpenSpec 规范门禁校验 <!-- id: 3.3 -->
