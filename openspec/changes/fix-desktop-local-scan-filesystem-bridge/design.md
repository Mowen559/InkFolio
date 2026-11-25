# 设计: 桌面端沙箱文件桥接与 `java.io.File` 同构映射

## 架构要点

1. **单一路径映射入口 (`EngineFileSystemBridge._mapDesktopVirtualStoragePath`)**
   - 仅在桌面端 (`Platform.isWindows || Platform.isMacOS || Platform.isLinux`) 且输入路径以 `/storage/emulated/0`、`/sdcard`、`/mnt/sdcard` 开头时触发。
   - 基础映射为系统环境变量 `USERPROFILE` / `HOME`。
   - 对高频子目录名做「不存在即回退」适配：若映射后 `Download` 或 `下载` 不存在且 `Downloads` 存在则回退到 `Downloads`；若 `音乐` 不存在且 `Music` 存在则回退到 `Music`。
2. **精确元数据通道 (`__native_fileStat`)**
   - 复用 `resolveReadableHikerFile` 返回 `{exists, isDirectory, isFile, size, mtime}` JSON 字符串（避免 `flutter_js` 跨语言布尔与数字转换歧义）。
   - `HikerJavaChaquopyShim` 保留原有 Chaquopy 虚拟路径特判后，委托 `__native_fileStat` 获取精确状态，并保持对旧版 `global.fileExist` 的兼容。
3. **跨平台路径归一化**
   - `__native_listDir` 在 Windows 返回 `entity.path.replaceAll('\\', '/')`，使海阔规则中 `lastIndexOf('/')`、`split('/')` 与 `file://` URI 拼接零改造直接可用。
