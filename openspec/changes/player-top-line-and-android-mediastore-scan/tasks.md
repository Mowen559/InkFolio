# Tasks: Player Top-Bar Line Selector and Android MediaStore Audio Bridge

## 1. OpenSpec 规范校验
- [x] 1.1 创建 `player-top-line-and-android-mediastore-scan` 四件套规范文档
- [x] 1.2 运行 `openspec validate player-top-line-and-android-mediastore-scan` 与 `openspec validate --specs` 通过校验

## 2. 播放器默认线路移至顶部栏
- [x] 2.1 在 `lib/presentation/pages/player/player_overlays_part.dart` 顶部操作栏新增线路胶囊与线路选择弹窗（大屏/小屏均可见）
- [x] 2.2 从 `lib/presentation/pages/player/player_bottom_bar_part.dart` 移除底部控制栏重复线路胶囊
- [x] 2.3 在 `lib/presentation/pages/player/player_controls_part.dart` 更新顶部栏 TV 焦点链纳入 `_qualityFocusNode`
- [x] 2.4 在 `lib/presentation/pages/player/player_top_bar.dart` 小屏分支同步展示线路菜单

## 3. Android 本地音乐扫描（权限 + MediaStore 原生桥接 + 沙箱垫片）
- [x] 3.1 在 `android/app/src/main/AndroidManifest.xml` 声明 `READ_MEDIA_AUDIO`、`READ_EXTERNAL_STORAGE`（`maxSdkVersion="32"`）与 `requestLegacyExternalStorage`
- [x] 3.2 新增 `AndroidMediaStoreBridge.kt` 并在 `MainActivity.kt` 注册 `deepcloud/media_store` 通道与权限回调转发
- [x] 3.3 在 `isolate_host_rpc_handler.dart`、`isolate_worker_session.dart`、`js_engine.dart`、`js_engine_channel_registrar.dart`、`engine_filesystem_bridge.dart` 打通 `media_store_audio` RPC 与 `__native_queryMediaStoreAudio`
- [x] 3.4 在 `lib/core/engine/shims/java_chaquopy_shim.dart` 补齐 `android.provider.MediaStore.Audio.Media`、`Packages.android`、`getContext()`/`context` 与 `ContentResolver.query` Cursor 垫片

## 4. 测试、校验与真机安装
- [x] 4.1 在 `test/features/java_shims_alignment_test.dart` 补充 `MediaStore` + `ContentResolver.query` Cursor 自动化测试
- [x] 4.2 运行 `node scripts/check-file-size.js`、`flutter analyze` 与相关 `flutter test`
- [x] 4.3 编译 `arm64-v8a` Release APK 并通过 `adb -s 35384df3 install -r` 安装至连接手机验证权限声明
