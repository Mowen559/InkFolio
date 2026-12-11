# 提案: 对齐端侧虚拟文件协议 (hiker://files、downloadFile、fileSelect://、editFile://@js=) (align-virtual-file-protocols)

## 1. 为什么提出此变更 (Why)

对照海阔原生实现与 PC 端，`deepcloud-client` 虚拟文件协议存在四处断层：
1. **`SandboxUiActionsScript` 覆盖 `downloadFile` 为空桩**：导致规则调用 `downloadFile(url, "hiker://files/...", headers)` 静默失败返回空串，且原 `SandboxStorageScript` 文本 `fetch` 方案会损坏 `.mp3`/图片等二进制文件。
2. **`HikerFileEditorDialog` 沙箱目录漂移**：`editFile://` 与 `openFile://` 弹窗硬编码读写 `Directory.systemTemp/deepcloud_hiker_files`，与 `EngineFileSystemBridge` 持久化沙箱目录不一致。
3. **`editFile://路径@js=回调` 缺失**：保存后仅刷新页面，未按原生契约执行 `@js=` 回调并注入 `input` 文件路径。
4. **`fileSelect://` 协议缺失**：`pubspec.yaml` 已集成 `file_picker`，但路由未解析 `fileSelect://`，导致规则的文件导入入口落入 `unknown` 分支。

## 2. 变更内容 (What Changes)

1. 在 `EngineFileSystemBridge` 新增 `__native_downloadFile` 通道（支持自定义 Header 的二进制字节流落盘），移除 `SandboxUiActionsScript` 中的空桩 `downloadFile` 及重复 `getPath`，统一在 `SandboxStorageScript` 调用原生下载通道。
2. 将 `HikerFileEditorDialog` 的读写路径统一委托给 `EngineFileSystemBridge.resolveHikerFile` / `resolveReadableHikerFile`。
3. 在 `NavigationActionParser` / `HikerNavigation` / `ActionPageNavExecutor` 中新增 `HikerNavKind.fileSelect` 与 `editFile://路径@js=回调` 解析与调度：
   - `fileSelect://` 调起 `FilePicker.platform.pickFiles()`，将所选路径（`/` 规范化）同时作为 `input` 与 `MY_PATH` 注入回调 JS 执行；
   - `editFile://path@js=code` 在用户保存后以文件路径为 `input` 执行回调 JS。
4. 补充单元测试覆盖 `fileSelect://`、`editFile://...@js=`、`downloadFile` 与沙箱目录一致性。

## 3. 验收标准 (Acceptance Criteria)

1. `openspec validate` 校验 100% 通过；
2. `HikerActionParser.parseNavigation` 正确识别 `fileSelect://js:...` 与 `editFile://hiker://files/a.txt@js=...`；
3. `downloadFile` 在 QuickJS 沙箱中不再为空桩且可通过 `__native_downloadFile` 正确落盘；
4. `flutter analyze`、`flutter test` 与 `node scripts/check-file-size.js` 全部通过。
