# 实施任务清单

- [x] 1. 在 `EngineFileSystemBridge` 新增 `__native_downloadFile` 通道，移除 `SandboxUiActionsScript` 空桩 `downloadFile` 与重复 `getPath`
- [x] 2. 将 `HikerFileEditorDialog` 切换至 `EngineFileSystemBridge` 统一沙箱目录解析
- [x] 3. 在 `HikerNavKind` / `HikerNavigation` / `NavigationActionParser` / `ActionPageNavExecutor` 实现 `fileSelect://` 与 `editFile://...@js=` 回调闭环
- [x] 4. 补充单元测试并通过 `openspec validate`、`flutter analyze`、`flutter test` 与文件行数门禁
