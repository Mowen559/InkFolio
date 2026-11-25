# 实施任务清单

- [x] 1. 在 `EngineFileSystemBridge` 中抽取桌面端 Android 存储路径映射助手并接入 `resolveHikerFile`、`resolveReadableHikerFile`、`__native_listDir` 与新增 `__native_fileStat`
- [x] 2. 在 `HikerJavaChaquopyShim` 中挂载 `Packages.java` 并接入 `__native_fileStat` 与规范路径处理
- [x] 3. 提取 `HikerActionDispatcher.resolvePageTitle`（优先 `extra.pageTitle`）并修复 `HomePage` 顶栏标题优先级
- [x] 4. 在 `IsolateAssetsAndStorage` 追踪 `variableWriteRevision`，退回父页面/首页时自动失效缓存并静默刷新
- [x] 5. 补充单元测试并通过 `openspec validate`、`flutter analyze`、`flutter test` 与文件行数门禁
