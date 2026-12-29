# iOS Embedded Zero JVM Runtime (Phase 1)

Optional in-process **OpenJDK Mobile Zero Interpreter** runtime targeting **`iOS 14.0+`** (`arm64-apple-ios14.0`).
Enables running pure Java/DEX TVBox (`type=3`) spiders on non-jailbroken iOS devices **without LAN relay**.

## Scope & Limitations
- **Phase 1 only**: pure Java/DEX JAR execution. Does **NOT** include `Unicorn` / `unidbg`; spiders containing Android native `.so` shells return `requiresAndroidNative: true` and fall back to `NeutralLanRpcBridge`.
- **Self-signed IPA only**: embedding a JVM and dynamically loading bytecode is intended for sideload/self-signed distribution, not standard App Store review.
- **Zero impact by default**: `build-ios.yml` defaults to `include_apple_jvm: false`. When `TVAppleRuntime.xcframework` is absent, `IosJarRuntimeBridge.isSupported` returns `false` and the app stays in `lanRelayRequired` mode without compile/link errors.

## Prebuilding via CI
Trigger `.github/workflows/build-ios-apple-jvm.yml` manually on `macos-latest` (or push tag `apple-jvm-v*`).
It produces `TVAppleRuntime-iphoneos-iOS14.0.tar.gz` (or the configured `ios_min_version`) containing:
- `TVAppleRuntime.xcframework` (static library exporting `TVAppleRuntimeRequest` and `TVAppleRuntimeTrimIfStarted`)
- `Resources/lib/` (single `jimage` `modules`, `cacerts`, `java.security`, `tzdb.dat`)
- `Resources/JavaHost/apple-bootstrap.jar` (compiled from `assets/shims/tvbox-jar-shim`)
- `Resources/JavaHost/lib/` (optional pure-Java `dex2jar` jars when `DEX2JAR_LIB_DIR` is supplied)

## Linking Note (Dead-Strip Prevention)
Because `TVAppleRuntime.xcframework` is a static archive queried via `dlsym` / Dart `DynamicLibrary.process().lookup`,
pass `-force_load` to the static library in `OTHER_LDFLAGS` when enabling it in Xcode / CI so the linker retains
`_TVAppleRuntimeRequest` and `_TVAppleRuntimeTrimIfStarted`.

## Open-Source Licenses & Attribution
When distributing binaries built with this prebuilt runtime, preserve notices and offer corresponding source code for:
- **OpenJDK Mobile (`openjdk/mobile`)**: GPLv2 + Classpath Exception
- **libffi 3.4.8**: MIT License
- **AppleRuntime / `openjdk-apple-zero.patch`** (derived from `jo32/tvbox-silicon`): GPL-3.0-only
- **墨海云笈 (`deepcloud-client`)**: AGPL-3.0 (check repository license)
