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
  final bool isBuiltin;
  final bool canUninstall;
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
    this.isBuiltin = false,
    this.canUninstall = false,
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
      'hasMissing': missingItems.isNotEmpty,
      'missingText': missingItems.isEmpty ? '无缺失' : missingItems.join('、'),
      'capabilitySummary': summary,
      'note': note,
      'canConfigurePath': canConfigurePath,
      'canDownloadLocal': canDownloadLocal,
      'canConfigureEndpoint': canConfigureEndpoint,
      'isInstalled': available,
      'isBuiltin': isBuiltin,
      'canUninstall': canUninstall,
      'showDownloadControls': !isBuiltin && canDownloadLocal && (!canUninstall || missingItems.isNotEmpty),
      'showLocalImport': !isBuiltin && canDownloadLocal && (!canUninstall || missingItems.isNotEmpty),
      'primaryActionLabel': isBuiltin ? '已内置就绪' : (canUninstall ? '删除卸载' : '下载并安装'),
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

  Map<String, dynamic> buildScenarioSummary() {
    final py = byId('python');
    final node = byId('node');
    final java = byId('java');
    final mag = byId('magnet');
    final isAndroid = platform == 'android';

    final tvboxReady = isAndroid
        ? (java?.available ?? false)
        : ((java?.available ?? false) &&
            !(java?.missingItems.contains('dex2jar(.dex转换)') ?? false) &&
            !(java?.missingItems.contains('tvbox-runtime-deps-jvm(公共库)') ?? false));
    final tvboxHint = tvboxReady
        ? (isAndroid ? 'Android 原生 Jar 与轻量 Python 已内置，导入 TVBox 订阅即看' : 'TVBox 受管 JRE 与 Jar 沙箱已完整就绪')
        : (isAndroid ? '点击检查 Android Jar/Python 通道状态' : '一键安装下方 Java / TVBox 受管全套包即可运行全部 .jar 源');

    final catvodReady = node?.available ?? false;
    final catvodHint = catvodReady
        ? 'Node.js 运行时已就绪，可直接运行 CatVod 猫源与 drpy-node'
        : (platform == 'ios' || platform == 'ohos' || platform == 'web'
            ? '当前系统受沙箱限制，建议配对局域网桌面端代跑猫源'
            : '需补充安装 Node.js (CatVod) 运行时方可启用猫源');

    final magReady = mag?.available ?? false;
    final thunderReady = mag?.extras['thunderAvailable'] == true;
    final openBtReady = mag?.extras['openBtAvailable'] == true;
    final magnetHint = magReady
        ? (isAndroid
            ? (thunderReady && openBtReady
                ? '内置迅雷 + 开源 BT 双引擎就绪，支持互为兜底'
                : (thunderReady ? 'APK 内置迅雷引擎已就绪（建议开启自动兜底）' : '开源 BT 引擎已就绪'))
            : '开源 BT / HTTP 磁力守护已就绪')
        : '点开磁力引擎，按平台准备迅雷库或开源 BT 服务';

    final pyReady = py?.available ?? false;
    return {
      'tvboxReady': tvboxReady,
      'tvboxStatus': tvboxReady ? '已就绪' : '待准备',
      'tvboxHint': tvboxHint,
      'catvodReady': catvodReady,
      'catvodStatus': catvodReady ? '已就绪' : '待安装',
      'catvodHint': catvodHint,
      'magnetReady': magReady,
      'magnetStatus': magReady ? '已就绪' : '待配置',
      'magnetHint': magnetHint,
      'pythonReady': pyReady,
      'allReady': tvboxReady && catvodReady && magReady,
    };
  }

  Map<String, dynamic> toJson() {
    final scenarios = buildScenarioSummary();
    return {
      'platform': platform,
      'checkedAtMs': checkedAtMs,
      'items': items.map((e) => e.toJson()).toList(),
      'scenarios': scenarios,
      ...scenarios,
    };
  }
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
