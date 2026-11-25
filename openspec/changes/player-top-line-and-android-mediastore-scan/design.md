# Design: Player Top-Bar Line Selector and Android MediaStore Audio Bridge

## 1. 播放器顶部线路入口设计
- **组件位置迁移**：
  - `lib/presentation/pages/player/player_overlays_part.dart`：在 `_buildTopBarActions(bool isSmallScreen)` 中，当 `_m3u8Tracks.isNotEmpty` 时渲染线路切换胶囊（绑定 `_qualityFocusNode` 与 `_handleTopBarKeyEvent`），文本优先展示 `_currentTrack?.label ?? '默认线路'`，在小屏下限制最大宽度并省略号截断以防顶部溢出。
  - 点击交互：`_m3u8Tracks.length > 1` 时弹出模态底部线路列表（或通过统一辅助方法 `_showTrackSelectorSheet`）允许直接切换任意线路；仅有一条线路时通过 `_showOsd` 提示当前线路名称。
  - `lib/presentation/pages/player/player_bottom_bar_part.dart`：从 `_buildLargeBottomControls` 移除原有的 `_qualityFocusNode` 胶囊块，消除底部冗余入口。
  - `lib/presentation/pages/player/player_controls_part.dart`：将 `_qualityFocusNode` 纳入 `_isFocusOnTopBar`、`_focusTopBarRightOrFallback` 与 `_handleTopBarKeyEvent` 的左右方向键焦点环，保持 TV 遥控器全链路可达。
  - `lib/presentation/pages/player/player_top_bar.dart`：在 `isSmallScreen` 分支中同步展示 `_buildTrackPopupMenu()`（当 `m3u8Tracks.isNotEmpty`）。

## 2. Android 本地音频扫描通用桥接架构
### 2.1 权限与原生层 (`AndroidMediaStoreBridge.kt`)
- `AndroidManifest.xml` 增加：
  - `<uses-permission android:name="android.permission.READ_MEDIA_AUDIO"/>`
  - `<uses-permission android:name="android.permission.READ_EXTERNAL_STORAGE" android:maxSdkVersion="32"/>`
  - `<application android:requestLegacyExternalStorage="true" ...>`
- `AndroidMediaStoreBridge` 注册 `MethodChannel(messenger, "deepcloud/media_store")`，处理 `queryAudioFiles`：
  1. 按系统版本判定所需权限（`Build.VERSION.SDK_INT >= 33` 使用 `READ_MEDIA_AUDIO`，`23..32` 使用 `READ_EXTERNAL_STORAGE`）。
  2. 若未授权，记录待回调 `Result` 列表并在主线程调用 `ActivityCompat.requestPermissions`，由 `MainActivity.onRequestPermissionsResult` 回调唤醒；若用户拒绝，返回空列表而不抛异常。
  3. 已授权后在工作线程查询 `MediaStore.Audio.Media.EXTERNAL_CONTENT_URI`，读取 `_data`、`_size`、`_display_name`、`title`、`artist`、`album`、`duration`、`mime_type`、`date_modified`（若 `_data` 为空且 API >= 29，通过 `RELATIVE_PATH` + `DISPLAY_NAME` 拼回 `/storage/emulated/0/...` 兜底），并在主线程返回结果。

### 2.2 Isolate RPC 与 QuickJS 沙箱层
- `IsolateHostRpcHandler` 新增 `case 'media_store_audio':`：在 Android 平台通过 `MethodChannel('deepcloud/media_store').invokeMethod<List<dynamic>>('queryAudioFiles')` 获取列表，非 Android 或异常时安全降级返回 `[]`。
- `isolate_worker_session.dart` -> `HikerJsEngine` -> `JsEngineChannelRegistrar` -> `EngineFileSystemBridge` 透传可选回调 `mediaStoreAudioHandler`（在 Worker Isolate 中调用 `askHost('media_store_audio', uri, const Duration(seconds: 45))`，预留用户确认权限弹窗的时间窗口），注册 QuickJS 通道 `__native_queryMediaStoreAudio`。
- `HikerJavaChaquopyShim` 增加通用 Android 垫片：
  - `global.android.provider.MediaStore.Audio.Media`（含 `EXTERNAL_CONTENT_URI`、`INTERNAL_CONTENT_URI` 及标准列名常量）与 `global.Packages.android = global.android`。
  - `global.context`、`global.getContext()` 及 `global.getCurrentActivity().getApplicationContext()` / `.getContentResolver()`。
  - `ContentResolver.query(uri, projection, selection, selectionArgs, sortOrder)`：调用 `__native_queryMediaStoreAudio`，返回符合 Android `Cursor` 语义的对象（`moveToNext`、`moveToFirst`、`moveToPosition`、`getCount`、`getColumnIndex`、`getString`、`getLong`、`getInt`、`isNull`、`close`）。
