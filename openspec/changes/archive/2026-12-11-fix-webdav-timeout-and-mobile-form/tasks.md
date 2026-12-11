# Tasks: Fix WebDAV Timeout and Mobile Form Layout

## 1. OpenSpec 规范校验
- [x] 1.1 创建 `fix-webdav-timeout-and-mobile-form` 规范四件套
- [x] 1.2 运行 `openspec validate fix-webdav-timeout-and-mobile-form`

## 2. WebDAV 超时与并发拥堵修复
- [x] 2.1 在 `webdav_sync_service.dart` 提升上传/拉取超时至 120 秒、改为分块流式 PUT 并优化超时错误提示（严格控制行数 ≤ 基线）
- [x] 2.2 在 `sync_manager.dart` 移除 `saveWebDavConfig` 自动盲推副作用

## 3. 手机端单列舒展布局与「保存配置（保存时测试有效性）」
- [x] 3.1 重构 `webdav_subpage.dart`：地址/账号/密码（带显隐开关）/目录各占一行，将「测试连接」改为「保存配置」并在保存后自动校验有效性

## 4. 过渡期兼容签名开关与真机安装
- [x] 4.1 在 `android/app/build.gradle` 增加非 CI 场景 `USE_DEBUG_SIGNING=true` 本地过渡开关
- [x] 4.2 补充单测并运行 `check-file-size`、`flutter analyze`、`flutter test`
- [x] 4.3 使用 `USE_DEBUG_SIGNING=true` 编译兼容当前手机旧签名的 APK 并无损覆盖安装至 `35384df3`
