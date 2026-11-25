# Design: Unified Release Signing, Stable CI, and Rebrand to 墨海云笈

## 1. Android 签名一致性方案
- **双源加载机制（`android/app/build.gradle`）**：
  1. 优先读取环境变量：`ANDROID_KEYSTORE_PATH`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS`、`ANDROID_KEY_PASSWORD`；
  2. 其次读取本地 `android/key.properties`（`storeFile`、`storePassword`、`keyAlias`、`keyPassword`），支持相对 `android/` 目录或绝对路径；
  3. 仅当两者同时具备完整四项且 `.jks` 文件真实存在时激活 `signingConfigs.release`；
  4. 若环境变量 `REQUIRE_RELEASE_SIGNING=true`（GitHub Release CI 默认开启）而缺少正式签名配置，Gradle 配置阶段立即抛出明确异常阻断构建，彻底杜绝静默退回临时 debug 签名。
- **密钥隔离**：`android/key.properties`、`android/keystore/`、`*.jks`、`*.keystore` 全部列入 `.gitignore`，严禁入仓。

## 2. 全端名称统一为「墨海云笈」
- Android：`android/app/src/main/AndroidManifest.xml` -> `android:label="墨海云笈"`
- iOS：`ios/Runner/Info.plist` -> `CFBundleDisplayName` = `墨海云笈`
- macOS：`macos/Runner/Info.plist` -> 新增 `CFBundleDisplayName` = `墨海云笈`（保留 `PRODUCT_NAME` 为 ASCII 防止 Xcode 路径异常）
- Windows：`windows/runner/main.cpp` 窗口标题与 `windows/runner/Runner.rc` 的 `FileDescription`、`ProductName` 均为 `墨海云笈`
- Flutter：`lib/main.dart` 已为 `墨海云笈`，同步更新 DLNA `friendlyName` 为 `墨海云笈 客厅电视`

## 3. GitHub Actions 稳定性与 Android 裸 APK 发布
- **触发与并发**：支持 `push: tags: ['v*']` 与 `workflow_dispatch`（可选构建平台与是否发 Release），配置 `concurrency` 与 `timeout-minutes: 45`。
- **缓存与重试**：Android 作业集成 `gradle/actions/setup-gradle@v4` 缓存与 `flutter pub get` 3 次重试；iOS 作业对齐 `3.29.3` 与 `SERIOUS_PYTHON_SITE_PACKAGES`。
- **产物不压缩直发**：
  - Android 构建产出的三个 `.apk` 直接使用 `MoHaiYunJi-Android-{arch}-{tag}.apk` 命名（规避 GitHub Release REST API 将中文文件名替换成 `.` 的平台限制，同时 App 内安装名 100% 为「墨海云笈」）；
  - 通过 `apksigner verify --print-certs` 校验签名并提取证书 SHA-256 写入 Release Notes；
  - `publish` 作业通过 `softprops/action-gh-release@v2` 直接上传裸 `.apk` 文件至 GitHub Releases，**严禁将 Android APK 打包为 `.zip`**；
  - `publish` 不再被次要平台失败阻断，只要任一平台构建成功即可发布并明确标注未成功平台。
