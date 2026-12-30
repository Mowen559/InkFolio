import 'dart:convert';
import 'dart:io';
import 'managed_proxy_system_helper.dart';

/// 中立受管代理内核适配器接口（解耦宿主生命周期与具体内核格式，支持 Mihomo / sing-box 等热插拔扩展）
abstract class ProxyEngineAdapter {
  String get engineId;
  String get displayName;
  String get defaultReleaseApi;
  String get configFileName;
  String get healthCheckPath => '/version';

  String binaryFileName({required bool isWindows});

  String sanitizeConfig({
    required String rawConfig,
    required int mixedPort,
    required int controllerPort,
    required String secret,
    String mode = 'rule',
  });

  List<String> buildLaunchArgs({
    required Directory rootDir,
    required File configFile,
  });

  bool isAllowedControllerPath(String path);

  String selectReleaseAssetUrl(dynamic releaseJson, {Map<String, dynamic>? manifest});

  Map<String, dynamic> toDescriptor() => {
        'engineId': engineId,
        'displayName': displayName,
        'configFileName': configFileName,
        'defaultReleaseApi': defaultReleaseApi,
      };
}

/// Mihomo (Clash Meta) 内核适配器
class MihomoProxyEngineAdapter extends ProxyEngineAdapter {
  @override
  String get engineId => 'mihomo';

  @override
  String get displayName => 'Mihomo (Clash Meta)';

  @override
  String get defaultReleaseApi => 'https://api.github.com/repos/MetaCubeX/mihomo/releases/latest';

  @override
  String get configFileName => 'config.yaml';

  @override
  String binaryFileName({required bool isWindows}) => isWindows ? 'mihomo.exe' : 'mihomo';

  @override
  String sanitizeConfig({
    required String rawConfig,
    required int mixedPort,
    required int controllerPort,
    required String secret,
    String mode = 'rule',
  }) =>
      ManagedProxySystemHelper.prepareManagedClashYaml(
        rawYaml: rawConfig,
        mixedPort: mixedPort,
        controllerPort: controllerPort,
        secret: secret,
        mode: mode,
      );

  @override
  List<String> buildLaunchArgs({required Directory rootDir, required File configFile}) =>
      ['-d', rootDir.path, '-f', configFile.path];

  @override
  bool isAllowedControllerPath(String path) =>
      ManagedProxySystemHelper.isAllowedControllerPath(path);

  @override
  String selectReleaseAssetUrl(dynamic releaseJson, {Map<String, dynamic>? manifest}) =>
      ManagedProxySystemHelper.selectMihomoReleaseAssetUrl(releaseJson, manifest: manifest);
}

/// sing-box 内核适配器（JSON 配置强制环回 mixed inbound + Clash API 控制器安全清洗）
class SingBoxProxyEngineAdapter extends ProxyEngineAdapter {
  @override
  String get engineId => 'sing-box';

  @override
  String get displayName => 'sing-box';

  @override
  String get defaultReleaseApi => 'https://api.github.com/repos/SagerNet/sing-box/releases/latest';

  @override
  String get configFileName => 'config.json';

  @override
  String binaryFileName({required bool isWindows}) => isWindows ? 'sing-box.exe' : 'sing-box';

  @override
  String sanitizeConfig({
    required String rawConfig,
    required int mixedPort,
    required int controllerPort,
    required String secret,
    String mode = 'rule',
  }) {
    final safeMode = ManagedProxySystemHelper.allowedModes.contains(mode.trim().toLowerCase())
        ? mode.trim().toLowerCase()
        : 'rule';
    final decoded = jsonDecode(rawConfig);
    if (decoded is! Map) {
      throw const FormatException('sing-box 配置根节点必须为 JSON 对象');
    }
    final cfg = Map<String, dynamic>.from(decoded);
    final rawInbounds = cfg['inbounds'] is List ? List<dynamic>.from(cfg['inbounds'] as List) : <dynamic>[];
    final filteredInbounds = rawInbounds.where((item) {
      if (item is! Map) return false;
      final t = '${item['type'] ?? ''}'.trim().toLowerCase();
      return t != 'tun' && t != 'mixed' && t != 'http' && t != 'socks' && t != 'tproxy' && t != 'redirect';
    }).toList();
    filteredInbounds.insert(0, {
      'type': 'mixed',
      'tag': 'mohai-mixed-in',
      'listen': '127.0.0.1',
      'listen_port': mixedPort,
    });
    cfg['inbounds'] = filteredInbounds;

    final exp = cfg['experimental'] is Map
        ? Map<String, dynamic>.from(cfg['experimental'] as Map)
        : <String, dynamic>{};
    exp['clash_api'] = {
      'external_controller': '127.0.0.1:$controllerPort',
      'secret': secret,
      'default_mode': safeMode,
    };
    cfg['experimental'] = exp;
    return const JsonEncoder.withIndent('  ').convert(cfg);
  }

  @override
  List<String> buildLaunchArgs({required Directory rootDir, required File configFile}) =>
      ['run', '-D', rootDir.path, '-c', configFile.path];

  @override
  bool isAllowedControllerPath(String path) =>
      ManagedProxySystemHelper.isAllowedControllerPath(path);

  @override
  String selectReleaseAssetUrl(dynamic releaseJson, {Map<String, dynamic>? manifest}) {
    if (manifest != null) {
      return ManagedProxySystemHelper.selectMihomoReleaseAssetUrl(releaseJson, manifest: manifest);
    }
    if (releaseJson is! Map || releaseJson['assets'] is! List) {
      throw const FormatException('无法解析 sing-box 最新发布清单');
    }
    final arch = Platform.version.toLowerCase().contains('arm64') ? 'arm64' : 'amd64';
    final osTag = Platform.isWindows ? 'windows' : (Platform.isMacOS ? 'darwin' : 'linux');
    final ext = Platform.isWindows ? '.zip' : '.tar.gz';
    for (final rawAsset in releaseJson['assets'] as List) {
      if (rawAsset is! Map) continue;
      final name = '${rawAsset['name'] ?? ''}'.toLowerCase();
      final url = '${rawAsset['browser_download_url'] ?? ''}'.trim();
      if (url.isNotEmpty && name.endsWith(ext) && name.contains('-$osTag-$arch')) {
        return url;
      }
    }
    throw FormatException('未在 sing-box 发布中找到匹配 $osTag-$arch 的内核包');
  }
}

/// 受管代理内核适配器注册中心
class ProxyEngineRegistry {
  ProxyEngineRegistry._();
  static final ProxyEngineRegistry instance = ProxyEngineRegistry._();

  final Map<String, ProxyEngineAdapter> _adapters = {
    'mihomo': MihomoProxyEngineAdapter(),
    'sing-box': SingBoxProxyEngineAdapter(),
  };

  void register(ProxyEngineAdapter adapter) {
    _adapters[adapter.engineId.trim().toLowerCase()] = adapter;
  }

  ProxyEngineAdapter resolve(String? engineId) {
    final key = (engineId ?? '').trim().toLowerCase();
    return _adapters[key] ?? _adapters['mihomo']!;
  }

  List<Map<String, dynamic>> listDescriptors() =>
      _adapters.values.map((e) => e.toDescriptor()).toList();
}
