# 提案: 修复桌面端沙箱文件桥接与本地目录扫描兼容性 (fix-desktop-local-scan-filesystem-bridge)

## 1. 为什么提出此变更 (Why)

在 Windows / macOS 等桌面端运行海阔视界规则（例如包含本地媒体扫描功能的规则）时，规则脚本会尝试调用 Android `MediaStore` 或递归遍历 `/storage/emulated/0`、`/storage/emulated/0/Music`、`/storage/emulated/0/Download` 等 Android 存储路径（借助 `new java.io.File(dir)` 的 `exists()`、`isDirectory()`、`listFiles()`、`getAbsolutePath()`、`length()`）。

当前端侧沙箱实现存在以下断层，导致桌面端本地扫描始终返回 0 条结果：
1. **`__native_fileExist` 未与 `__native_listDir` 对齐路径映射**：仅 `__native_listDir` 将 `/storage/emulated/0` 映射为用户主目录（`USERPROFILE`/`HOME`），而 `EngineFileSystemBridge.resolveHikerFile` / `resolveReadableHikerFile` 未做同构映射，导致 `f.exists()` / `f.isDirectory()` 在进入 `listFiles()` 前即返回 `false`。
2. **Windows 目录命名与路径分隔符差异**：桌面端常见系统目录为 `Downloads`（复数）与 `Music`，而规则传入 `Download`、`下载`、`音乐`；且 Windows 物理路径含反斜杠 `\`，导致规则用 `lastIndexOf('/')` 提取文件名及拼接 `file://` URL 异常。
3. **Windows Junction 符号链接与权限隔离容错缺失**：用户主目录下存在 `Application Data` 等受保护 Junction，`listSync` 单项异常或链接项未做过滤会导致整个目录列表失败返回空数组。
4. **`java.io.File` 元数据与 `Packages.java` 桥接缺失**：`isDirectory()` / `isFile()` 未区分文件与目录，`length()` 硬编码返回 0，且 `Packages.java` 未在 `HikerJavaChaquopyShim` 初始化阶段挂载。

## 2. 变更内容 (What Changes)

1. 统一在 `EngineFileSystemBridge` 提取桌面端 Android 虚拟存储路径映射助手（支持 `/storage/emulated/0`、`/sdcard`、`/mnt/sdcard` 及 `Download`/`下载`/`音乐` 到桌面端用户目录的智能回退映射）。
2. 在 `resolveHikerFile`、`resolveReadableHikerFile`、`__native_listDir` 及新增 `__native_fileStat` 通道中复用同一映射逻辑。
3. `__native_listDir` 过滤 `Link` 类型并做逐项安全 stat，Windows 下统一输出 `/` 分隔符路径以兼容海阔规则路径解析。
4. 更新 `HikerJavaChaquopyShim`：挂载 `global.Packages.java = global.java`，`java.io.File` 的 `exists()`/`isDirectory()`/`isFile()`/`length()`/`lastModified()` 通过 `__native_fileStat` 获取真实元数据。

## 3. 验收标准 (Acceptance Criteria)

1. `openspec validate --all` 校验 100% 通过；
2. 桌面端下通过 `new java.io.File('/storage/emulated/0/Music')`、`new Packages.java.io.File(...)` 可正确判断 `exists()`、`isDirectory()` 并遍历返回 `/` 规范路径的文件列表及真实大小；
3. `flutter test` 相关沙箱与文件桥接测试全量通过，修改文件行数严格控制在 500 行以内。
