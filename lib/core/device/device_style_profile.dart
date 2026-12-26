import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'app_device_info_service.dart';
import 'device_profile.dart';

/// 端专属视觉样式画像（严格隔离 TV / 移动端 / 平板 / Windows / macOS 样式表现）。
enum DeviceStyleProfile {
  windowsDesktop,
  macosDesktop,
  mobilePhone,
  tablet,
  tv,
}

/// 综合原生硬件特征与设备指纹的判定输入信号。
@immutable
class DeviceFingerprintSignal {
  final String osName;
  final String deviceBrand;
  final String deviceModel;
  final List<String> systemFeatures;
  final NativeDeviceCapabilities? capabilities;
  final FormFactorOverride overrideMode;
  final Size logicalSize;
  final NavigationMode navigationMode;
  final bool isDesktopPlatform;
  final bool isMacOs;

  const DeviceFingerprintSignal({
    this.osName = '',
    this.deviceBrand = '',
    this.deviceModel = '',
    this.systemFeatures = const [],
    this.capabilities,
    this.overrideMode = FormFactorOverride.auto,
    required this.logicalSize,
    this.navigationMode = NavigationMode.traditional,
    this.isDesktopPlatform = false,
    this.isMacOs = false,
  });
}

/// 基于设备指纹与硬件能力的端专属样式画像解析器。
class DeviceStyleProfileResolver {
  DeviceStyleProfileResolver._();

  static AppDeviceInfo? _cachedDeviceInfo;
  static List<String> _cachedSystemFeatures = const [];
  @visibleForTesting
  static DeviceStyleProfile? debugOverride;

  static final RegExp _tvModelBrandRegex = RegExp(
    r'\b(mitv|mibox|bravia|shield|fire\s?tv|android\s?tv|google\s?tv|apple\s?tv|atv|himedia|zidoo|dangbei|xgimi|jmgo|hisense\s?tv|tcl\s?tv|skyworth|changhong|konka|stb)\b',
    caseSensitive: false,
  );

  /// 缓存设备指纹信息（由启动阶段或硬件探测异步预热，UI 构建时零阻塞读取）。
  static void updateFingerprintCache({
    AppDeviceInfo? deviceInfo,
    List<String>? systemFeatures,
  }) {
    if (deviceInfo != null) _cachedDeviceInfo = deviceInfo;
    if (systemFeatures != null) _cachedSystemFeatures = List.unmodifiable(systemFeatures);
  }

  /// 在桌面/移动端冷启动时异步预热硬件指纹缓存。
  static Future<void> warmUp() async {
    try {
      final info = await AppDeviceInfoService.instance.getDeviceInfo();
      _cachedDeviceInfo = info;
    } catch (_) {}
  }

  /// 纯函数判定端样式画像（确保 TV 与相近分辨率移动端严格隔离）。
  static DeviceStyleProfile resolveFromFingerprint(DeviceFingerprintSignal signal) {
    // 1. 用户手动覆盖优先级最高
    switch (signal.overrideMode) {
      case FormFactorOverride.tv:
        return DeviceStyleProfile.tv;
      case FormFactorOverride.tablet:
        return DeviceStyleProfile.tablet;
      case FormFactorOverride.phone:
        return DeviceStyleProfile.mobilePhone;
      case FormFactorOverride.auto:
        break;
    }

    // 2. 桌面操作系统直接区分为 Windows / macOS 画像
    final osLower = signal.osName.toLowerCase();
    if (signal.isMacOs || osLower == 'macos') {
      return DeviceStyleProfile.macosDesktop;
    }
    if (signal.isDesktopPlatform || osLower == 'windows' || osLower == 'linux') {
      return DeviceStyleProfile.windowsDesktop;
    }

    // 3. 原生硬件能力快照（Android TV_UI_MODE / Leanback / 无触屏）
    final caps = signal.capabilities;
    if (caps != null) {
      if (caps.isTvHardware || !caps.hasTouchscreen) {
        return DeviceStyleProfile.tv;
      }
      if (caps.hasTelephony) {
        return signal.logicalSize.shortestSide >= 600
            ? DeviceStyleProfile.tablet
            : DeviceStyleProfile.mobilePhone;
      }
    }

    // 4. 设备指纹特征（系统特性列表 & 品牌型号电视盒子特征；带通话能力触屏手机排除）
    final featuresLower = signal.systemFeatures.map((e) => e.toLowerCase()).toSet();
    final hasTvFeature = featuresLower.contains('android.hardware.type.television') ||
        featuresLower.contains('android.software.leanback');
    final hasTelephonyFeature = featuresLower.contains('android.hardware.telephony');
    if (hasTvFeature && !hasTelephonyFeature) {
      return DeviceStyleProfile.tv;
    }

    final brandModel = '${signal.deviceBrand} ${signal.deviceModel}'.trim();
    if (!hasTelephonyFeature && brandModel.isNotEmpty && _tvModelBrandRegex.hasMatch(brandModel)) {
      return DeviceStyleProfile.tv;
    }

    // 5. 几何与导航模式回退（复用 DeviceProfile 权威防误判逻辑）
    final orientation = signal.logicalSize.width >= signal.logicalSize.height
        ? Orientation.landscape
        : Orientation.portrait;
    final factor = DeviceProfile.resolveNonDesktopFormFactor(
      size: signal.logicalSize,
      orientation: orientation,
      navigationMode: signal.navigationMode,
      capabilities: caps,
    );
    switch (factor) {
      case DeviceFormFactor.tv:
        return DeviceStyleProfile.tv;
      case DeviceFormFactor.tablet:
        return DeviceStyleProfile.tablet;
      case DeviceFormFactor.desktop:
        return DeviceStyleProfile.windowsDesktop;
      case DeviceFormFactor.phone:
        return DeviceStyleProfile.mobilePhone;
    }
  }

  /// 从当前 BuildContext 同步解析端样式画像。
  static DeviceStyleProfile ofContext(BuildContext context) {
    if (debugOverride != null) return debugOverride!;
    final mq = MediaQuery.of(context);
    final isDesk = !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
    final isMac = !kIsWeb && Platform.isMacOS;
    return resolveFromFingerprint(
      DeviceFingerprintSignal(
        osName: _cachedDeviceInfo?.osName ?? (kIsWeb ? 'Web' : Platform.operatingSystem),
        deviceBrand: _cachedDeviceInfo?.deviceBrand ?? '',
        deviceModel: _cachedDeviceInfo?.deviceModel ?? '',
        systemFeatures: _cachedSystemFeatures,
        capabilities: DeviceProfile.nativeCapabilities,
        overrideMode: DeviceProfile.overrideMode,
        logicalSize: mq.size,
        navigationMode: mq.navigationMode,
        isDesktopPlatform: isDesk,
        isMacOs: isMac,
      ),
    );
  }
}

extension DeviceStyleProfileX on DeviceStyleProfile {
  bool get isDesktop =>
      this == DeviceStyleProfile.windowsDesktop || this == DeviceStyleProfile.macosDesktop;
  bool get isTv => this == DeviceStyleProfile.tv;
  bool get isMobile =>
      this == DeviceStyleProfile.mobilePhone || this == DeviceStyleProfile.tablet;

  String get defaultDensity => switch (this) {
        DeviceStyleProfile.windowsDesktop || DeviceStyleProfile.macosDesktop => 'compact',
        DeviceStyleProfile.tv => 'comfortable',
        DeviceStyleProfile.mobilePhone || DeviceStyleProfile.tablet => 'default',
      };

  String get defaultControlStyle => switch (this) {
        DeviceStyleProfile.tv => 'glow',
        DeviceStyleProfile.macosDesktop => 'glass',
        _ => 'flat',
      };
}
