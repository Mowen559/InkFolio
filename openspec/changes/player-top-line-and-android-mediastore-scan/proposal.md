# Proposal: Player Top-Bar Line Selector and Android MediaStore Audio Bridge

## Why
1. **播放器线路/画质入口位置不一致且小屏缺失**：当前 `PlayerPage` 的线路切换按钮（如 `默认线路` / `1080P`）位于底部控制栏右侧的大屏分支（`_buildLargeBottomControls`），手机竖屏/小屏底部栏完全不显示该入口，且用户期望在播放器顶部操作栏直接看到并切换线路。
2. **Android 真机扫描不到本地音乐文件**：部分低代码规则通过 Android 标准 `MediaStore.Audio.Media.EXTERNAL_CONTENT_URI` + `getContext().getContentResolver().query(...)` 以及外部存储目录遍历扫描本地音频。当前 Android 客户端既未在 `AndroidManifest.xml` 中声明音频读取权限（`READ_MEDIA_AUDIO` / `READ_EXTERNAL_STORAGE`），也缺少原生 `MediaStore` 桥接与 QuickJS 沙箱 `android.provider.MediaStore` / `ContentResolver` 垫片，导致 Android 13~16 机型扫描结果恒为 0。

## What Changes
- **播放器顶部线路切换入口**：
  - 将线路/画质胶囊按钮（展示当前 `_currentTrack?.label ?? '默认线路'`）从底部控制栏迁移至播放器顶部栏（`_buildTopBarActions`），并在大屏与小屏/竖屏上统一展示。
  - 点击顶部线路胶囊时：多线路弹出清晰的线路选择面板供直接切换，单线路提示当前线路状态；同步更新 TV 遥控器顶部栏焦点链，移除底部栏重复入口，并对齐 `PlayerTopBar` 小屏分支。
- **Android 通用本地音频权限与 MediaStore 沙箱桥接**：
  - 在 `AndroidManifest.xml` 声明 `READ_MEDIA_AUDIO`（Android 13+）与 `READ_EXTERNAL_STORAGE`（`maxSdkVersion="32"`），并启用 `requestLegacyExternalStorage`。
  - 新增 `AndroidMediaStoreBridge.kt`，通过 MethodChannel `deepcloud/media_store` 在需要时动态申请运行时音频权限并异步查询 `MediaStore.Audio.Media.EXTERNAL_CONTENT_URI`，返回通用音频元数据列表（`_data`/`_size`/`_display_name`/`title`/`artist`/`album`/`duration`/`mime_type`/`date_modified`）。
  - 通过现有 Worker Isolate <-> Host RPC（`media_store_audio`）将查询结果同步桥接至 QuickJS `__native_queryMediaStoreAudio`，并在 `HikerJavaChaquopyShim` 中补齐通用 `android.provider.MediaStore.Audio.Media`、`Packages.android`、`getContext()`/`context` 与 `ContentResolver.query(...)` Cursor 垫片（严格保持零规则硬编码）。

## Impact
- 影响模块：`deepcloud-client` 播放器 UI 切片、Android 原生权限与桥接、QuickJS 规则沙箱与 Isolate RPC。
- 无破坏性 API 变更，不引入任何特定规则硬编码或预置脚本。
