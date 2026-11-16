# Cross-Platform Packaging Capability

## Purpose
This capability specifies reproducible release build packaging, code obfuscation, symbol splitting, and distribution bundles across Android (APK) and Windows Desktop (x64 standalone green package).

## Requirements

### Requirement: Android Production Obfuscation
The build pipeline MUST produce release APKs with Dart bytecode obfuscation and split debug info symbols to safeguard proprietary assets and minimize package footprint.

#### Scenario: Production APK Generation
- **WHEN** release build command `flutter build apk --release --obfuscate --split-debug-info=...` executes
- **THEN** compiler produces an obfuscated `app-release.apk` with debug symbols extracted into external mapping files.

### Requirement: Windows Desktop Standalone Bundling
The Windows build pipeline MUST assemble a self-contained execution directory containing the Flutter runner, libmpv shared libraries, QuickJS native bridge DLL, and bundled assets.

#### Scenario: Standalone Distribution on Windows
- **WHEN** the Windows release directory is compressed into `seacloud-windows-x64.zip` and unpacked on a clean Windows machine
- **THEN** `deepcloud_mobile.exe` launches directly without requiring external Flutter SDK or Visual Studio runtime installations.
