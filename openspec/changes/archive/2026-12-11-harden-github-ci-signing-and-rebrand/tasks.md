# Tasks: Harden GitHub CI Packaging, Unified Release Signing, and Rebrand to 墨海云笈

## 1. OpenSpec 规范校验
- [x] 1.1 创建 `harden-github-ci-signing-and-rebrand` 提案与规范文档
- [x] 1.2 运行 `openspec validate harden-github-ci-signing-and-rebrand` 与 `openspec validate --specs`

## 2. 密钥隔离、本地正式签名生成与 Gradle 签名对齐
- [x] 2.1 更新根 `.gitignore` 与 `deepcloud-client/.gitignore` 忽略 `key.properties`、`android/keystore/`、`*.jks`、`*.keystore`
- [x] 2.2 生成本地持久化正式密钥 `deepcloud-client/android/keystore/mohaiyunji-release.jks` 与 `android/key.properties`
- [x] 2.3 改造 `deepcloud-client/android/app/build.gradle` 支持环境变量 / `key.properties` 统一加载 `signingConfigs.release` 及 `REQUIRE_RELEASE_SIGNING` 门禁
- [x] 2.4 新增无密文导出辅助脚本 `deepcloud-client/scripts/export-android-signing-secrets.ps1`

## 3. 全端应用名称统一改为「墨海云笈」
- [x] 3.1 更新 Android `AndroidManifest.xml`、iOS `Info.plist`、macOS `Info.plist`、Windows `main.cpp` & `Runner.rc`、Flutter `main.dart`

## 4. GitHub Actions 稳定性加固与 Android 裸 APK 直发
- [x] 4.1 重构 `deepcloud-client/.github/workflows/mobile-release.yml`（缓存、重试、并发、超时、正式签名校验、按架构独立上传裸 APK、解耦发布）
- [x] 4.2 同步加固 `deepcloud-client/.github/workflows/build-ios.yml` 与根 `.github/workflows/mobile-release.yml`

## 5. 本地正式签名验证
- [x] 5.1 运行 `check-file-size` 与本地 `flutter build apk --release --target-platform android-arm64 --split-per-abi` 验证正式签名构建与 SHA-256 指纹
