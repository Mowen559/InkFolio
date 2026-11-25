# 技术设计: 端侧虚拟文件协议对齐

## 1. 二进制安全的 `__native_downloadFile` 通道

- 在 `EngineFileSystemBridge` 注册 `__native_downloadFile` 消息通道（接收 `{ url, path, headers }`）：
  - 若目标路径解析有效（支持 `hiker://files/...` 与本地路径），使用 `HttpClient` 同步/异步下载？注意 `flutter_js` 的 `onMessage` 回调是同步返回或 Future：检查 `EngineFileSystemBridge` 及 `HikerNetworkBridge` 的同步桥接机制——使用同步 `downloadToFile` 或异步触发（`downloadFile` 在海阔中既支持同步文本/小文件也常用于后台下载大音频！采用 `unawaited` 后台下载或 `HttpClient` 短超时落地：若使用 `DownloadService` 或异步 `HttpClient` 写入 `target`，对小文件可同步返回目标路径并在后台/同步落盘，且对 `http(s)` 支持自定义 `headers`）。
  - 为确保 `downloadFile` 兼顾同步可读（小文件）与不阻塞 QuickJS Isolate（大音频），在 `SandboxStorageScript` 优先调用 `sendMessage('__native_downloadFile', ...)`；Dart 侧在 `EngineFileSystemBridge` 中以 `HttpClient` 拉取字节流并写入 `resolveHikerFile(dst)`（自动 `create(recursive: true)`），返回最终虚拟路径或物理路径。

## 2. `HikerFileEditorDialog` 单一路径事实源

- 移除 `HikerFileEditorDialog._resolveSandboxFile` 中硬编码的 `Directory.systemTemp`，改为优先调用 `EngineFileSystemBridge.resolveReadableHikerFile`（读取）与 `EngineFileSystemBridge.resolveHikerFile`（写入），并保持对 `editFile://` 剥离 `@js=` 后纯净路径的支持。

## 3. `fileSelect://` 与 `editFile://...@js=` 路由契约

- `HikerNavKind` 新增 `fileSelect`；`HikerNavigation` 新增可选字段 `callbackJs`（供 `fileSelect://` 与 `editFile://...@js=` 复用）。
- `NavigationActionParser`:
  - `fileSelect://...`：剥离 `fileSelect://` 后解析回调代码（兼容 `js:`、`.js:` 或裸 JS 表达式），产出 `HikerNavigation(kind: HikerNavKind.fileSelect, url: url, callbackJs: code)`。
  - `editFile://...`：按 `@js=` 拆出 `filePath` 与可选 `callbackJs`。
- `ActionPageNavExecutor`:
  - `HikerNavKind.fileSelect`：调用 `FilePicker.platform.pickFiles()` 选取本地文件，规范化路径分隔符为 `/`，构造带 `var MY_PATH = ...;` 的回调脚本通过 `ActionScriptHandler.executeScriptAndDispatch` 执行并注入 `input = selectedPath`；
  - `HikerNavKind.editFile`：当 `saved == true` 且 `nav.callbackJs` 非空时，通过 `ActionScriptHandler.executeScriptAndDispatch` 执行 `nav.callbackJs`（注入 `input = targetPath`），否则执行 `onRefresh()`。
