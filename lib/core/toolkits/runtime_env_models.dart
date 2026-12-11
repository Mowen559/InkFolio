import 'dart:convert';

/// 单个运行时的轻量级探测状态条目（绝不内置重型二进制，仅做真实探测、能力梳理与平台区分）
class RuntimeEnvItem {
  final String id;
  final String name;
  final String category;
  final bool available;
  final String requiredFor;
  final String platform;
  final String binaryPath;
  final String version;
  final List<String> installedItems;
  final List<String> missingItems;
  final String capabilitySummary;
  final String note;
  final bool canConfigurePath;
  final bool canDownloadLocal;
  final bool canConfigureEndpoint;
  final Map<String, dynamic> extras;

  const RuntimeEnvItem({
    required this.id,
    required this.name,
    required this.category,
    required this.available,
    required this.requiredFor,
    this.platform = '',
    this.binaryPath = '',
    this.version = '',
    this.installedItems = const [],
    this.missingItems = const [],
    this.capabilitySummary = '',
    this.note = '',
    this.canConfigurePath = false,
    this.canDownloadLocal = true,
    this.canConfigureEndpoint = false,
    this.extras = const {},
  });

  static String formatPlatformLabel(String plat) => switch (plat.toLowerCase()) {
        'android' => 'Android 移动端',
        'ios' => 'iOS 移动端',
        'ohos' => 'HarmonyOS 鸿蒙端',
        'windows' => 'Windows 桌面端',
        'macos' => 'macOS 桌面端',
        'linux' => 'Linux 桌面端',
        'web' => 'Web 浏览器沙箱',
        _ => plat.isEmpty ? '当前端' : plat,
      };

  Map<String, dynamic> toJson() {
    final platLabel = formatPlatformLabel(platform);
    final summary = capabilitySummary.trim().isNotEmpty
        ? capabilitySummary.trim()
        : (note.trim().isNotEmpty ? '$platLabel · ${note.trim()}' : platLabel);
    return {
      'id': id,
      'name': name,
      'category': category,
      'available': available,
      'requiredFor': requiredFor,
      'platform': platform,
      'platformLabel': platLabel,
      'binaryPath': binaryPath,
      'version': version,
      'statusBadge': available ? '已安装' : '未安装',
      'statusLabel': available ? (version.isNotEmpty ? version : '已安装') : '未安装',
      'installedItems': installedItems,
      'installedText': installedItems.isEmpty ? '暂无已就绪扩展能力' : installedItems.join('、'),
      'missingItems': missingItems,
      'missingText': missingItems.isEmpty ? '无缺失' : missingItems.join('、'),
      'capabilitySummary': summary,
      'note': note,
      'canConfigurePath': canConfigurePath,
      'canDownloadLocal': canDownloadLocal,
      'canConfigureEndpoint': canConfigureEndpoint,
      ...extras,
    };
  }
}

/// 跨端运行时环境探测汇总结果
class RuntimeEnvReport {
  final String platform;
  final int checkedAtMs;
  final List<RuntimeEnvItem> items;

  const RuntimeEnvReport({
    required this.platform,
    required this.checkedAtMs,
    required this.items,
  });

  RuntimeEnvItem? byId(String id) {
    for (final it in items) {
      if (it.id == id) return it;
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
        'platform': platform,
        'checkedAtMs': checkedAtMs,
        'items': items.map((e) => e.toJson()).toList(),
      };
}

typedef EnvCmdRunner = Future<({int exitCode, String stdout, String stderr})> Function(
  String bin,
  List<String> args,
  bool runInShell,
);

class RuntimeDownloadProgress {
  final String runtimeId;
  final String label;
  final int receivedBytes;
  final int totalBytes;
  final String phase;

  const RuntimeDownloadProgress({
    required this.runtimeId,
    required this.label,
    required this.receivedBytes,
    required this.totalBytes,
    this.phase = '正在下载',
  });

  double? get ratio => totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : null;
  int? get percent => ratio != null ? (ratio! * 100).round() : null;
}

typedef MagnetHealthChecker = Future<bool> Function(String endpoint);
typedef AndroidThunderChecker = Future<bool> Function();

Map<String, dynamic>? tryDecodeLastEnvJsonLine(String stdout) {
  for (final line in stdout.split(RegExp(r'\r?\n')).reversed) {
    final t = line.trim();
    if (!t.startsWith('{')) continue;
    try {
      final d = jsonDecode(t);
      if (d is Map) return Map<String, dynamic>.from(d);
    } catch (_) {}
  }
  return null;
}
