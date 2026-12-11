## ADDED Requirements

### Requirement: Android 通用音频权限与 MediaStore 沙箱桥接
Android 端 MUST 声明音频媒体读取权限并在首次查询本机媒体库时动态请求运行时授权；规则沙箱 MUST 提供通用的 `android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI`、`Packages.android`、`getContext()`/`context` 与 `ContentResolver.query(...)` Cursor 垫片，通过宿主 Isolate RPC 安全查询设备本地音频文件列表并返回标准列值（含 `_data`、`_size`、`_display_name` 等），且不得包含任何特定规则硬编码。

#### Scenario: 规则脚本通过 MediaStore Cursor 扫描 Android 本地音频
- **WHEN** 规则脚本在沙箱内调用 `getContext().getContentResolver().query(android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, ["_data", "_size"], null, null, null)`
- **THEN** 沙箱通过宿主原生通道确保权限并查询系统音频媒体库，返回支持 `moveToNext()`、`getString(index)`、`getLong(index)`、`getColumnIndex(name)` 与 `close()` 的 Cursor 对象；若用户拒绝权限或在非 Android 平台无数据源，安全返回空 Cursor 且不抛出未捕获异常。
