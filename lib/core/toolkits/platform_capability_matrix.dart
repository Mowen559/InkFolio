import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../engine/catvod/ios_node_host_bridge.dart';
import '../market/market_rule_item.dart';
import 'ios_jar_runtime_bridge.dart';
import 'neutral_lan_rpc_bridge.dart';
import 'runtime_env_detector_service.dart';

/// 跨端能力支持分级
enum CapabilitySupportLevel {
  native('原生支持'),
  degradedFallback('降级可用'),
  lanRelayRequired('需局域网协同'),
  unsupported('当前端不支持');

  final String label;
  const CapabilitySupportLevel(this.label);

  bool get isConstrained => this == lanRelayRequired || this == unsupported;
}

/// 单项跨端能力评估结果
class PlatformCapabilityItem {
  final String id;
  final String title;
  final CapabilitySupportLevel level;
  final String summary;
  final String fallbackHint;

  const PlatformCapabilityItem({
    required this.id,
    required this.title,
    required this.level,
    required this.summary,
    this.fallbackHint = '',
  });
}

/// 跨端能力矩阵完整报告
class PlatformCapabilityReport {
  final String platform;
  final bool hasLanRelay;
  final String lanEndpoint;
  final List<PlatformCapabilityItem> items;

  const PlatformCapabilityReport({
    required this.platform,
    required this.hasLanRelay,
    required this.lanEndpoint,
    required this.items,
  });

  PlatformCapabilityItem? byId(String id) {
    for (final it in items) {
      if (it.id == id) return it;
    }
    return null;
  }

  int countByLevel(CapabilitySupportLevel level) => items.where((e) => e.level == level).length;
  bool get hasAnyRelayPending => !hasLanRelay && items.any((e) => e.level == CapabilitySupportLevel.lanRelayRequired);
}

/// 规则市场或本地导入前的兼容性告警条目
class ImportCompatibilityNotice {
  final String targetTitle;
  final List<PlatformCapabilityItem> blockedOrRelayItems;
  final bool hasLanRelay;

  const ImportCompatibilityNotice({
    required this.targetTitle,
    required this.blockedOrRelayItems,
    required this.hasLanRelay,
  });

  bool get shouldWarn => blockedOrRelayItems.isNotEmpty && !hasLanRelay;
}

/// 全端显式能力矩阵评估器（收敛 Desktop / Android / iOS 边界与降级/局域网协同路径）
class PlatformCapabilityMatrix {
  PlatformCapabilityMatrix._();

  static String detectPlatform([String? platformOverride]) =>
      (platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem)).trim().toLowerCase();

  static Future<PlatformCapabilityReport> evaluateCurrent({
    RuntimeEnvReport? envReport,
    String? platformOverride,
    String? lanEndpointOverride,
  }) async {
    final plat = detectPlatform(platformOverride);
    final env = envReport ?? await RuntimeEnvDetectorService.probeAll(platformOverride: plat);
    var endpoint = lanEndpointOverride?.trim() ?? '';
    if (lanEndpointOverride == null) {
      try {
        endpoint = (await NeutralLanRpcBridge.loadConfig()).endpoint.trim();
      } catch (_) {}
    }
    final iosNode = plat == 'ios' ? await IosNodeHostBridge.isAvailable() : false;
    return buildFromReport(
      platform: plat,
      envReport: env,
      lanEndpoint: endpoint,
      iosNodeAvailable: iosNode,
    );
  }

  static PlatformCapabilityReport buildFromReport({
    required String platform,
    RuntimeEnvReport? envReport,
    String lanEndpoint = '',
    bool? iosZeroJvmAvailable,
    bool iosNodeAvailable = false,
  }) {
    final plat = detectPlatform(platform);
    final hasRelay = lanEndpoint.trim().isNotEmpty;
    final isApple = plat == 'ios' || plat == 'macos';
    final iosZeroJvm = iosZeroJvmAvailable ?? (plat == 'ios' && IosJarRuntimeBridge.isSupported);
    final py = envReport?.byId('python');
    final node = envReport?.byId('node');
    final java = envReport?.byId('java');
    final magnet = envReport?.byId('magnet');

    final items = <PlatformCapabilityItem>[
      PlatformCapabilityItem(
        id: 'js_dsl_sandbox',
        title: 'JS / DeepApp DSL 沙箱',
        level: CapabilitySupportLevel.native,
        summary: isApple ? '系统 JavaScriptCore 原生高速求值' : '内置 QuickJS Isolate 沙箱求值',
      ),
      _evalPython(plat, py),
      _evalNode(plat, node, hasRelay, iosNodeAvailable: iosNodeAvailable),
      _evalJava(plat, java, hasRelay, iosZeroJvm: iosZeroJvm),
      _evalMagnet(plat, magnet, hasRelay),
      const PlatformCapabilityItem(
        id: 'audio_media_playback',
        title: '音视频 / 听书 / 小说 / 漫画',
        level: CapabilitySupportLevel.native,
        summary: '内置硬件解码器、LRC 歌词与本地章节/漫画阅读器全端可用',
      ),
      PlatformCapabilityItem(
        id: 'system_media_controls',
        title: '系统锁屏 / 媒体控制中心',
        level: plat == 'web' ? CapabilitySupportLevel.unsupported : CapabilitySupportLevel.native,
        summary: switch (plat) {
          'windows' => 'Windows SMTC 系统媒体控件已对接',
          'macos' => 'macOS NowPlaying / 媒体按键已对接',
          'ios' => 'iOS 锁屏 NowPlaying 与后台音频会话已对接',
          'android' => 'Android MediaSession 通知栏已对接',
          _ => '受限平台不支持系统锁屏控制',
        },
      ),
      PlatformCapabilityItem(
        id: 'desktop_floating_lyrics',
        title: '独立桌面半透明悬浮歌词',
        level: switch (plat) {
          'windows' => CapabilitySupportLevel.native,
          'macos' || 'linux' => CapabilitySupportLevel.degradedFallback,
          _ => CapabilitySupportLevel.unsupported,
        },
        summary: switch (plat) {
          'windows' => '支持 Win32 置顶透明歌词窗与鼠标穿透锁定',
          'macos' || 'linux' => '可配置通用外观参数，独立顶层窗口依宿主实现退化为应用内歌词条',
          _ => '移动端系统沙箱限制全局浮窗，由音频大舞台与全局胶囊承担歌词展示',
        },
      ),
    ];

    return PlatformCapabilityReport(
      platform: plat,
      hasLanRelay: hasRelay,
      lanEndpoint: lanEndpoint.trim(),
      items: items,
    );
  }

  static PlatformCapabilityItem _evalPython(String plat, RuntimeEnvItem? py) {
    if (py?.available == true) {
      return PlatformCapabilityItem(
        id: 'python_scripts',
        title: 'Python 爬虫与脚本扩展',
        level: CapabilitySupportLevel.native,
        summary: '本机/内置 Python 已就绪 (${py!.version.isNotEmpty ? py.version : "可用"})',
      );
    }
    if (plat == 'ios') {
      return const PlatformCapabilityItem(
        id: 'python_scripts',
        title: 'Python 爬虫与脚本扩展',
        level: CapabilitySupportLevel.degradedFallback,
        summary: '缺失 python.bundle，自动降级为内置 Skulpt 纯 JS 解释器运行基础脚本',
        fallbackHint: '含复杂原生库的脚本可配对局域网桌面节点远端代跑',
      );
    }
    return PlatformCapabilityItem(
      id: 'python_scripts',
      title: 'Python 爬虫与脚本扩展',
      level: plat == 'ohos' || plat == 'web' ? CapabilitySupportLevel.lanRelayRequired : CapabilitySupportLevel.degradedFallback,
      summary: '未配置本机 Python 环境，将先降级内置解释器或提示补装',
    );
  }

  static PlatformCapabilityItem _evalNode(
    String plat,
    RuntimeEnvItem? node,
    bool hasRelay, {
    bool iosNodeAvailable = false,
  }) {
    if (plat == 'ios' && iosNodeAvailable) {
      return const PlatformCapabilityItem(
        id: 'node_extension',
        title: 'Node.js / CatVod 猫源引擎',
        level: CapabilitySupportLevel.native,
        summary: '已检测到自签包内建 L2 NodeMobile 运行时（支持 worker_threads 与按需 polywasm）',
      );
    }
    if (node?.available == true && node?.binaryPath == 'javascriptcore-inprocess') {
      return PlatformCapabilityItem(
        id: 'node_extension',
        title: 'Node.js / CatVod 猫源引擎',
        level: CapabilitySupportLevel.degradedFallback,
        summary: hasRelay
            ? '已启用 JavaScriptCore 纯 JS 兼容运行，并绑定局域网协同兜底原生扩展'
            : '已启用 JavaScriptCore 本地兼容运行纯 JS 猫源（原生 Node 扩展需协同）',
        fallbackHint: '若遇依赖 .node / worker_threads 的猫源，可在同局域网桌面端或 Android 端配对协同节点',
      );
    }
    if (node?.available == true) {
      return const PlatformCapabilityItem(
        id: 'node_extension',
        title: 'Node.js / CatVod 猫源引擎',
        level: CapabilitySupportLevel.native,
        summary: 'Node 运行时已就绪',
      );
    }
    if (plat == 'ios' || plat == 'ohos' || plat == 'web') {
      return PlatformCapabilityItem(
        id: 'node_extension',
        title: 'Node.js / CatVod 猫源引擎',
        level: hasRelay ? CapabilitySupportLevel.degradedFallback : CapabilitySupportLevel.lanRelayRequired,
        summary: hasRelay ? '已绑定局域网协同节点，可远端执行猫源扩展' : 'iOS 沙箱禁止未签名动态库与 Node 进程',
        fallbackHint: '请在同局域网桌面端或 Android 端配对「算力协同」节点',
      );
    }
    return const PlatformCapabilityItem(
      id: 'node_extension',
      title: 'Node.js / CatVod 猫源引擎',
      level: CapabilitySupportLevel.degradedFallback,
      summary: '本机尚未安装 Node 18+，可在环境配置中下载受管包或走局域网协同',
    );
  }

  static PlatformCapabilityItem _evalJava(String plat, RuntimeEnvItem? java, bool hasRelay, {bool iosZeroJvm = false}) {
    if (java?.available == true) {
      return const PlatformCapabilityItem(
        id: 'java_jar_sandbox',
        title: 'Java / TVBox JAR 爬虫沙箱',
        level: CapabilitySupportLevel.native,
        summary: '本地 Java / JAR 沙箱已就绪',
      );
    }
    if (plat == 'ios' && iosZeroJvm) {
      return PlatformCapabilityItem(
        id: 'java_jar_sandbox',
        title: 'Java / TVBox JAR 爬虫沙箱',
        level: CapabilitySupportLevel.degradedFallback,
        summary: hasRelay
            ? '已启用 iOS 进程内 Zero JVM，并绑定局域网协同兜底原生 .so 壳'
            : '已启用 iOS 进程内无 JIT Zero JVM（支持纯 Java/DEX JAR）',
        fallbackHint: '含 Android 原生 .so 加密壳或低内存机型可配对局域网节点加速',
      );
    }
    if (plat == 'ios' || plat == 'ohos' || plat == 'web') {
      return PlatformCapabilityItem(
        id: 'java_jar_sandbox',
        title: 'Java / TVBox JAR 爬虫沙箱',
        level: hasRelay ? CapabilitySupportLevel.degradedFallback : CapabilitySupportLevel.lanRelayRequired,
        summary: hasRelay ? '已绑定局域网协同节点，自动接力运行 JAR 源' : 'iOS 沙箱严禁下载运行 JVM 与 .jar/.dex 二进制',
        fallbackHint: '配对同局域网 Android 或桌面端协同节点后可直接观看 JAR 源',
      );
    }
    return const PlatformCapabilityItem(
      id: 'java_jar_sandbox',
      title: 'Java / TVBox JAR 爬虫沙箱',
      level: CapabilitySupportLevel.degradedFallback,
      summary: '尚未安装本机受管 JRE/JAR 依赖包，安装或配对节点后即可运行',
    );
  }

  static PlatformCapabilityItem _evalMagnet(String plat, RuntimeEnvItem? magnet, bool hasRelay) {
    if (magnet?.available == true) {
      return PlatformCapabilityItem(
        id: 'magnet_engine',
        title: '磁力解析引擎 (Magnet / BT)',
        level: CapabilitySupportLevel.native,
        summary: plat == 'android' ? '原生磁力引擎已就绪' : '磁力守护进程已在线',
      );
    }
    if (plat == 'ios' || plat == 'ohos' || plat == 'web') {
      return const PlatformCapabilityItem(
        id: 'magnet_engine',
        title: '磁力解析引擎 (Magnet / BT)',
        level: CapabilitySupportLevel.lanRelayRequired,
        summary: 'iOS 不支持本地原生 BT/迅雷底层库',
        fallbackHint: '可在设置中填入局域网/NAS 的 Torrest / rqbit HTTP 守护地址',
      );
    }
    return const PlatformCapabilityItem(
      id: 'magnet_engine',
      title: '磁力解析引擎 (Magnet / BT)',
      level: CapabilitySupportLevel.degradedFallback,
      summary: '本机磁力服务未启动，可在运行环境页一键安装或接入远端 HTTP 守护',
    );
  }

  /// 检查市场规则在当前平台是否有受限但未配对协同的依赖
  static ImportCompatibilityNotice inspectMarketItem(
    MarketRuleItem item,
    PlatformCapabilityReport report,
  ) {
    final text = [
      item.id,
      item.title,
      item.category,
      item.rawCategory,
      item.ruleUrl,
      item.findRule ?? '',
      ...item.roles,
      ...item.protocols,
    ].join(' ').toLowerCase();

    final flagged = <PlatformCapabilityItem>[];
    if (RegExp(r'\b(tvbox[_-]?jar|jar|spider\.jar)\b|\.jar\b').hasMatch(text)) {
      final cap = report.byId('java_jar_sandbox');
      if (cap != null && cap.level.isConstrained) flagged.add(cap);
    }
    if (RegExp(r'\b(catvod|tvbox[_-]?cat|drpy[_-]?node|nodejs)\b').hasMatch(text)) {
      final cap = report.byId('node_extension');
      if (cap != null && cap.level.isConstrained) flagged.add(cap);
    }
    if (RegExp(r'\b(magnet|torrent|bt[_-]?engine)\b|magnet://').hasMatch(text)) {
      final cap = report.byId('magnet_engine');
      if (cap != null && cap.level.isConstrained) flagged.add(cap);
    }
    return ImportCompatibilityNotice(
      targetTitle: item.title,
      blockedOrRelayItems: flagged,
      hasLanRelay: report.hasLanRelay,
    );
  }

  /// 检查本地文件导入路径在当前平台的受限能力提醒
  static ImportCompatibilityNotice inspectImportPaths(
    List<String> paths,
    PlatformCapabilityReport report, {
    String label = '本地导入包',
  }) {
    final flagged = <PlatformCapabilityItem>{};
    for (final raw in paths) {
      final lower = p.basename(raw).toLowerCase();
      if (lower.endsWith('.jar')) {
        final c = report.byId('java_jar_sandbox');
        if (c != null && c.level.isConstrained) flagged.add(c);
      } else if (lower == 'index.js' || lower.contains('catvod')) {
        final c = report.byId('node_extension');
        if (c != null && c.level.isConstrained) flagged.add(c);
      } else if (lower.endsWith('.torrent')) {
        final c = report.byId('magnet_engine');
        if (c != null && c.level.isConstrained) flagged.add(c);
      }
    }
    return ImportCompatibilityNotice(
      targetTitle: label,
      blockedOrRelayItems: flagged.toList(),
      hasLanRelay: report.hasLanRelay,
    );
  }
}
