## ADDED Requirements

### Requirement: Android 正式签名跨环境一致性
Android Release 构建 MUST 支持从 CI 环境变量或本地 `android/key.properties` 加载同一正式签名密钥（`signingConfigs.release`），并在 `REQUIRE_RELEASE_SIGNING=true` 模式下缺失密钥时快速失败，杜绝 GitHub Actions 与本地电脑签名不一致导致无法覆盖升级。密钥文件与口令配置 MUST 纳入 `.gitignore` 禁止入仓。

#### Scenario: GitHub Actions 与本地构建输出同一签名指纹的 APK
- **WHEN** 本地通过 `android/key.properties` 与 GitHub Actions 通过 Secrets 解码同一 `.jks` 密钥分别执行 `flutter build apk --release`
- **THEN** 两端生成的 APK 均使用 `signingConfigs.release` 签名且 `apksigner verify --print-certs` 输出完全一致的 SHA-256 证书指纹，可在同一台设备上无缝覆盖安装。

### Requirement: 墨海云笈品牌标识与 Android 裸 APK 直发
全端打包安装显示名称 MUST 统一为「墨海云笈」。GitHub Actions 发布流水线 MUST 启用 Gradle 缓存、依赖重试与单平台容错发布，且 Android 发行资产 MUST 以独立裸 `.apk` 文件直接上传至 GitHub Releases，禁止将多个 Android APK 打包为单个 `.zip` 压缩包。

#### Scenario: 发布版本提供独立可直装 APK
- **WHEN** 推送 `v*` 标签或手动触发发布流水线完成 Android 编译
- **THEN** GitHub Release 资产列表直接包含各架构独立 `.apk` 文件与证书 SHA-256 校验信息，Android 端下载后无需解压即可直接安装，且桌面图标显示名称为「墨海云笈」。
