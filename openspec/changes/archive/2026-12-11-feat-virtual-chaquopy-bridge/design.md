# Design: Chaquopy 全端虚拟化垫片架构设计

## 1. 架构总览

针对《PY源盒子》等小程序的探测与调用时序，构建三级透明虚拟化层：

```
[PY源盒子 小程序 (未做任何改动)]
    │
    ├── 1. core.findRuntime() 探查文件 -> 触发 __native_fileExist
    │       ▼
    │   EngineFileSystemBridge 返回 true (命中 data/chaquopy/ 虚拟桩)
    │
    ├── 2. core.bridgeInner() 反射初始化 -> loadCls("com.chaquo.python.Python")
    │       ▼
    │   HikerJsShims.virtualChaquopyBridge 返回 VirtualPythonClass & DexClassLoader
    │
    └── 3. invoke(sid, path, ext, pb, names, cands) -> 触发 RPC 转换
            ▼
        JS 垫片将 names/cands 解包 -> 组装标准 TvBoxSpider payload
            ▼
        sendMessage('__native_py_rpc', payload)
            ▼
        HikerPythonRunner.dispatchSync / SeriousPython 执行实际 Spider 类
```

## 2. 核心模块与实现设计

### 2.1 虚拟桩脚手架 (Virtual Stubs Scaffolding)
在 `PythonRuntimeLoader.initRuntime()` 中：
- 在沙箱持久化根目录下的 `data/chaquopy/`（以及 `data/PY源盒子/chaquopy/`）创建极简虚拟桩：
  - `chaquopy.apk`（0 字节）
  - `classes.dex`（0 字节）
  - `arm64-v8a/` 目录
  - `libs_py/` 目录（软链接或映射至主 Python 依赖库）
- 在 `EngineFileSystemBridge` 中：
  - `__native_fileExist` 判定不仅使用 `target.existsSync()`，同时检测 `Directory(target.path).existsSync()`，保证目录类型探测 100% 准确。

### 2.2 QuickJS 运行期 Java 反射代理垫片
在 `hiker_js_shims.dart` 中注入：
```javascript
// 1. dalvik / java 包空间
global.Packages = global.Packages || {};
global.Packages.dalvik = {
  system: {
    DexClassLoader: function(dexPath, optPath, libPath, parent) {
      this.loadClass = function(n) { return global.findJavaClass(n); };
      this.getResource = function(r) { return null; };
    }
  }
};

// 2. org.mozilla.javascript.NativeJavaClass 伪构造器
global.org = global.org || {};
global.org.mozilla = {
  javascript: {
    NativeJavaClass: function(scope, clazz) {
      return clazz || {};
    }
  }
};
```

### 2.3 Chaquopy 模块级代理与 invoke 拦截
在 `findJavaClass('com.chaquo.python.Python')` 中返回：
- `isStarted()`: 返回 `true`。
- `getInstance()`:
  - `getModule("sys")`:
    - `get("path").asList()`: 返回虚拟 List 对象。
    - `get("modules")`: 返回支持 `callAttr("get", "pyhub_rt")` 的虚拟字典。
- `pyhub_rt` 模块代理：
  - `callAttr("setup", libs)`: 返回 `"ok"`。
  - `callAttr("warm")`: 返回 `"ok"`。
  - `callAttr("stat")`: 返回 `{ ver: "3.13.0", mods: {}, inst: [], path: [] }`。
  - `callAttr("invoke", sid, path, ext, pb, namesJson, candsJson)`:
    - 解析 `namesJson`（如 `["homeContent"]`）与 `candsJson`（如 `[[true]]`）；
    - 组装 `{ action: 'invoke', key: sid, pyPath: path, method: names[0], args: cands[0] || [] }`；
    - 调用 `sendMessage('__native_py_rpc', ...)` 获取底层结果并按旧规范包装返回字符串。
