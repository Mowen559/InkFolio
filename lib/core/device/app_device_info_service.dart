import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import '../network/http_client.dart';

/// 跨平台应用与硬件设备指纹模型
class AppDeviceInfo {
  final String appName;
  final String packageName;
  final String version;
  final String buildNumber;
  final String osName;
  final String osVersion;
  final String deviceBrand;
  final String deviceModel;
  final String architecture;
  final bool isPhysicalDevice;

  const AppDeviceInfo({
    required this.appName,
    required this.packageName,
    required this.version,
    required this.buildNumber,
    required this.osName,
    required this.osVersion,
    required this.deviceBrand,
    required this.deviceModel,
    required this.architecture,
    required this.isPhysicalDevice,
  });

  /// 客户端语义化版本标签 (例如: v1.0.0+1)
  String get clientVersion => 'v$version+$buildNumber';

  /// 紧凑系统与硬件环境描述 (用于反馈工单和列表副标题)
  String get shortSummary => '$osName $osVersion · $deviceBrand $deviceModel';

  /// 完整的设备诊断指纹 (便于一键复制)
  String get diagnosticText => [
        '【DeepCloud 客户端诊断指纹】',
        '应用名称: $appName ($packageName)',
        '客户端版本: $clientVersion',
        '运行环境: $osName $osVersion',
        '设备品牌: $deviceBrand',
        '硬件型号: $deviceModel',
        '芯片架构: $architecture',
        '物理真机: ${isPhysicalDevice ? "是" : "仿真器/虚拟机"}',
      ].join('\n');
}

/// 工业级跨平台应用与设备信息服务 (AppDeviceInfoService)
class AppDeviceInfoService {
  static final AppDeviceInfoService instance = AppDeviceInfoService._internal();
  factory AppDeviceInfoService() => instance;
  AppDeviceInfoService._internal();

  AppDeviceInfo? _cachedInfo;

  /// 获取当前运行环境的设备与应用信息 (带内存缓存)
  Future<AppDeviceInfo> getDeviceInfo({bool forceRefresh = false}) async {
    if (_cachedInfo != null && !forceRefresh) {
      return _cachedInfo!;
    }

    String appName = 'DeepCloud';
    String packageName = 'cc.mcccd.deepcloud';
    String version = '1.0.0';
    String buildNumber = '1';

    try {
      final pkg = await PackageInfo.fromPlatform();
      appName = pkg.appName.isNotEmpty ? pkg.appName : appName;
      packageName = pkg.packageName.isNotEmpty ? pkg.packageName : packageName;
      version = pkg.version.isNotEmpty ? pkg.version : version;
      buildNumber = pkg.buildNumber.isNotEmpty ? pkg.buildNumber : buildNumber;
    } catch (_) {}

    final rawHardware = await _resolveHardwareInfo();

    _cachedInfo = AppDeviceInfo(
      appName: appName,
      packageName: packageName,
      version: version,
      buildNumber: buildNumber,
      osName: rawHardware.osName,
      osVersion: rawHardware.osVersion,
      deviceBrand: rawHardware.brand,
      deviceModel: rawHardware.model,
      architecture: rawHardware.arch,
      isPhysicalDevice: rawHardware.isPhysical,
    );
    return _cachedInfo!;
  }

  /// 异步安全解析硬件与系统参数 (平台插件异常时静默降级纯 Dart 探测)
  Future<_HardwareBundle> _resolveHardwareInfo() async {
    if (kIsWeb) {
      return const _HardwareBundle(
        osName: 'Web',
        osVersion: 'Browser Engine',
        brand: 'Generic',
        model: 'Web Browser',
        arch: 'wasm/js',
        isPhysical: true,
      );
    }

    try {
      final plugin = DeviceInfoPlugin();
      if (Platform.isAndroid) {
        final info = await plugin.androidInfo;
        AppHttpClient.configureAndroidSdk(info.version.sdkInt);
        final brand = _formatBrand(info.brand.isNotEmpty ? info.brand : info.manufacturer);
        return _HardwareBundle(
          osName: 'Android',
          osVersion: '${info.version.release} (API ${info.version.sdkInt})',
          brand: brand,
          model: info.model.isNotEmpty ? info.model : 'Android Device',
          arch: info.supportedAbis.isNotEmpty ? info.supportedAbis.first : 'arm64-v8a',
          isPhysical: info.isPhysicalDevice,
        );
      } else if (Platform.isWindows) {
        final info = await plugin.windowsInfo;
        return _HardwareBundle(
          osName: 'Windows',
          osVersion: _formatWindowsVersion(info),
          brand: 'PC',
          model: info.computerName.isNotEmpty ? info.computerName : 'Windows Workstation',
          arch: 'x64',
          isPhysical: true,
        );
      } else if (Platform.isIOS) {
        final info = await plugin.iosInfo;
        return _HardwareBundle(
          osName: 'iOS',
          osVersion: info.systemVersion,
          brand: 'Apple',
          model: info.utsname.machine.isNotEmpty ? info.utsname.machine : info.model,
          arch: 'arm64',
          isPhysical: info.isPhysicalDevice,
        );
      } else if (Platform.isMacOS) {
        final info = await plugin.macOsInfo;
        return _HardwareBundle(
          osName: 'macOS',
          osVersion: info.osRelease,
          brand: 'Apple',
          model: info.model.isNotEmpty ? info.model : 'Mac',
          arch: info.arch.isNotEmpty ? info.arch : 'arm64',
          isPhysical: true,
        );
      } else if (Platform.isLinux) {
        final info = await plugin.linuxInfo;
        return _HardwareBundle(
          osName: 'Linux',
          osVersion: info.versionId ?? info.name,
          brand: 'Generic',
          model: info.prettyName.isNotEmpty ? info.prettyName : 'Linux Box',
          arch: 'x86_64',
          isPhysical: true,
        );
      }
    } catch (_) {}

    // 纯 Dart 稳健兜底 (单测、未加载通道环境或特殊平台)
    final os = Platform.operatingSystem;
    final osVer = Platform.operatingSystemVersion;
    return _HardwareBundle(
      osName: os.isNotEmpty ? os[0].toUpperCase() + os.substring(1) : 'HostOS',
      osVersion: osVer.isNotEmpty ? osVer.split(' ').first : 'Unknown',
      brand: 'Device',
      model: Platform.localHostname.isNotEmpty ? Platform.localHostname : 'Emulator',
      arch: 'native',
      isPhysical: true,
    );
  }

  /// 规范化手机与硬件品牌名
  String _formatBrand(String raw) {
    if (raw.isEmpty) return 'Android';
    final trimmed = raw.trim();
    final lower = trimmed.toLowerCase();
    if (lower == 'xiaomi') return 'Xiaomi';
    if (lower == 'huawei') return 'HUAWEI';
    if (lower == 'honor') return 'HONOR';
    if (lower == 'oppo') return 'OPPO';
    if (lower == 'vivo') return 'vivo';
    if (lower == 'samsung') return 'Samsung';
    if (lower == 'meizu') return 'Meizu';
    if (lower == 'oneplus') return 'OnePlus';
    if (lower == 'google') return 'Google Pixel';
    return trimmed.length <= 4 ? trimmed.toUpperCase() : trimmed[0].toUpperCase() + trimmed.substring(1);
  }

  /// 格式化 Windows 版本描述
  String _formatWindowsVersion(WindowsDeviceInfo info) {
    final build = info.buildNumber;
    final isWin11 = build >= 22000;
    final name = isWin11 ? 'Windows 11' : 'Windows 10';
    return '$name ($build)';
  }
}

class _HardwareBundle {
  final String osName;
  final String osVersion;
  final String brand;
  final String model;
  final String arch;
  final bool isPhysical;

  const _HardwareBundle({
    required this.osName,
    required this.osVersion,
    required this.brand,
    required this.model,
    required this.arch,
    required this.isPhysical,
  });
}
