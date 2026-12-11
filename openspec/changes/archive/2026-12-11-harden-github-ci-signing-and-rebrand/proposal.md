# Proposal: Harden GitHub CI Packaging, Unified Release Signing, and Rebrand to 墨海云笈

## Why
1. **GitHub 构建与本机签名不一致导致无法覆盖安装**：`android/app/build.gradle` 当前写死 `signingConfig = signingConfigs.debug`，GitHub Actions 每次都会生成随机临时 `debug.keystore`，导致云端 APK 与本地电脑 APK 签名冲突、无法覆盖升级。
2. **Android 产物在 CI 中被打包成 111MB 压缩包且易受其他平台失败拖累**：`mobile-release.yml` 把 3 个 ABI 的 APK 混入单个 Artifact 打包下载，且 `publish` 强依赖 Windows 等平台全部成功才发 Release，导致无法直接下载单架构裸 `.apk`。
3. **应用安装显示名未统一为「墨海云笈」**：`AndroidManifest.xml` 仍显示「海阔视界」，iOS / Windows / macOS 仍为 `Deepcloud Mobile` / `DeepCloud`。
4. **GitHub Actions 缺乏缓存、超时、并发控制、手动触发与签名强校验**，构建稳定性不足。

## What Changes
- **Android 正式签名统一对齐**：
  - 升级 `android/app/build.gradle` 支持通过 CI 环境变量（`ANDROID_KEYSTORE_PATH`/`ANDROID_KEYSTORE_PASSWORD`/`ANDROID_KEY_ALIAS`/`ANDROID_KEY_PASSWORD`）或本地 gitignored `android/key.properties` 加载同一把 Release 签名密钥；设置 `REQUIRE_RELEASE_SIGNING=true` 时缺密钥立即失败，杜绝静默退回随机 debug 签名。
  - 在 `.gitignore` 严格忽略 `key.properties`、`*.jks`、`*.keystore` 与 `android/keystore/`；提供无密文的本地导出辅助脚本 `scripts/export-android-signing-secrets.ps1`。
- **全端安装名称统一为「墨海云笈」**：
  - 更新 Android `AndroidManifest.xml`、iOS `Info.plist`、macOS `Info.plist`、Windows `main.cpp` & `Runner.rc`、Flutter `main.dart` 中的应用显示名称。
- **GitHub Actions 稳定性加固与 Android 裸 APK 直发**：
  - 加固 `deepcloud-client/.github/workflows/mobile-release.yml`：启用 `workflow_dispatch`、`concurrency`、`timeout-minutes`、`gradle/actions/setup-gradle@v4` 缓存、`flutter pub get` 重试、Release 签名校验（`apksigner verify --print-certs`）并将证书 SHA-256 写入 Release 说明。
  - **Android 绝不打成压缩包**：Release 资产直接上传各架构独立裸 `.apk`（`MoHaiYunJi-Android-arm64-v8a-*.apk`、`MoHaiYunJi-Android-armeabi-v7a-*.apk`、`MoHaiYunJi-Android-universal-*.apk`）；Actions 中间 Artifact 也按架构拆分为单文件（`compression-level: 0`）。
  - 解耦 `publish` 门槛：只要任一核心平台构建成功即可正常发布 Release，不再因无关平台波动阻断 Android 裸 APK 发布。
  - 同步加固 `build-ios.yml`（对齐 Flutter `3.29.3` 与 `SERIOUS_PYTHON_SITE_PACKAGES`）。

## Impact
- 影响文件：`deepcloud-client/android/app/build.gradle`、`deepcloud-client/.gitignore`、根 `.gitignore`、各平台清单/窗口标题、GitHub Actions workflows 与签名导出辅助脚本。
- 首次切换正式签名安装到手机需卸载旧 debug 签名包一次（后续 GitHub 与本机所有版本将永久签名对齐、无缝覆盖升级）。
