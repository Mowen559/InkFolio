import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../engine/python/python_executable_resolver.dart';
import '../player/magnet/drivers/http_daemon_driver.dart';
import '../workbench/code_environment_config.dart';
import 'dsl_extended_toolkit_router.dart';
import 'runtime_env_models.dart';

export 'runtime_env_models.dart';

/// 轻量化跨端运行环境检测器（QuickJS / Python / Node.js / Java / Magnet）
class RuntimeEnvDetectorService {
  RuntimeEnvDetectorService._();

  static const Map<String, String> _pyCapLabels = {
    'requests': 'requests(HTTP请求)',
    'urllib3': 'urllib3(连接池)',
    'bs4': 'bs4(HTML解析)',
    'lxml': 'lxml(XML/XPath)',
    'pyquery': 'pyquery(选择器)',
    'aiohttp': 'aiohttp(异步并发)',
    'pycryptodome': 'pycryptodome(加解密)',
  };

  static const String _pyProbeScript =
      'import importlib.util,json,platform,sys;'
      'mods=["requests","urllib3","bs4","lxml","pyquery","aiohttp"];'
      'missing=[m for m in mods if importlib.util.find_spec(m) is None];'
      'has_crypto=(importlib.util.find_spec("Crypto") or importlib.util.find_spec("Cryptodome")) is not None;'
      'missing=(missing if has_crypto else missing+["pycryptodome"]);'
      'print(json.dumps({"exe":sys.executable,"ver":platform.python_version(),"missing":missing}))';

  static Future<({int exitCode, String stdout, String stderr})> _defaultRunner(
    String bin,
    List<String> args,
    bool runInShell,
  ) async {
    final res = await Process.run(
      bin,
      args,
      runInShell: runInShell,
      environment: PythonExecutableResolver.cleanProcessEnv(),
    ).timeout(const Duration(seconds: 3));
    return (exitCode: res.exitCode, stdout: '${res.stdout}', stderr: '${res.stderr}');
  }

  static Future<RuntimeEnvReport> probeAll({
    CodeEnvironmentConfig? configOverride,
    EnvCmdRunner? commandRunner,
    Future<Map<String, dynamic>> Function()? jarChecker,
    MagnetHealthChecker? magnetHealthChecker,
    AndroidThunderChecker? thunderChecker,
    String? platformOverride,
  }) async {
    final cfg = configOverride ?? await CodeEnvironmentConfig.load();
    final runner = commandRunner ?? _defaultRunner;
    final plat = platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);

    final results = await Future.wait<RuntimeEnvItem>([
      Future.value(_probeQuickJs(plat)),
      probePython(config: cfg, commandRunner: runner, platformOverride: plat),
      probeNode(config: cfg, commandRunner: runner, platformOverride: plat),
      probeJava(config: cfg, commandRunner: runner, jarChecker: jarChecker, platformOverride: plat),
      probeMagnet(
        config: cfg,
        commandRunner: runner,
        healthChecker: magnetHealthChecker,
        thunderChecker: thunderChecker,
        platformOverride: plat,
      ),
    ]);
    return RuntimeEnvReport(
      platform: plat,
      checkedAtMs: DateTime.now().millisecondsSinceEpoch,
      items: results,
    );
  }

  static Future<RuntimeEnvItem> probeRuntime(
    String runtimeId, {
    CodeEnvironmentConfig? config,
    EnvCmdRunner? commandRunner,
    Future<Map<String, dynamic>> Function()? jarChecker,
    MagnetHealthChecker? magnetHealthChecker,
    AndroidThunderChecker? thunderChecker,
    String? platformOverride,
  }) {
    return switch (runtimeId) {
      'quickjs' => Future.value(_probeQuickJs(platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem))),
      'python' => probePython(config: config, commandRunner: commandRunner, platformOverride: platformOverride),
      'node' => probeNode(config: config, commandRunner: commandRunner, platformOverride: platformOverride),
      'java' => probeJava(config: config, commandRunner: commandRunner, jarChecker: jarChecker, platformOverride: platformOverride),
      'magnet' => probeMagnet(
          config: config,
          commandRunner: commandRunner,
          healthChecker: magnetHealthChecker,
          thunderChecker: thunderChecker,
          platformOverride: platformOverride,
        ),
      _ => Future.value(RuntimeEnvItem(
          id: runtimeId,
          name: runtimeId,
          category: '外部按需依赖',
          available: false,
          requiredFor: '未知运行时',
          note: '不支持的运行时标识: $runtimeId',
        )),
    };
  }

  static RuntimeEnvItem _probeQuickJs(String plat) => const RuntimeEnvItem(
        id: 'quickjs',
        name: '内置脚本与网页引擎',
        category: '内置核心',
        available: true,
        requiredFor: '常规规则脚本、组件扩展与网页渲染',
        binaryPath: '',
        version: '已内置',
        note: '已随应用内置就绪，无需额外配置',
      );

  static Future<RuntimeEnvItem> probePython({
    CodeEnvironmentConfig? config,
    EnvCmdRunner? commandRunner,
    String? platformOverride,
  }) async {
    final cfg = config ?? await CodeEnvironmentConfig.load();
    final plat = platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);
    if (plat == 'web') {
      return RuntimeEnvItem(
        id: 'python',
        name: 'Python 运行时',
        category: '外部按需依赖',
        available: false,
        requiredFor: 'TVBox .py 爬虫与海阔 Python RPC',
        note: '$plat 系统沙箱禁止外部 Python 子进程，请使用桌面端或配置远端执行器。',
      );
    }
    if (plat == 'android') {
      return RuntimeEnvItem(
        id: 'python',
        name: 'Python 运行时',
        category: '移动端内置环境',
        available: true,
        platform: plat,
        requiredFor: 'TVBox .py 扩展与 Python 规则',
        binaryPath: '',
        version: '内置 (3.12)',
        installedItems: const ['内置持久化 Python 运行时', '标准网络与正则/JSON/SSL', 'TVBox .py 轻量规则调度'],
        capabilitySummary: 'Android 端：已内置持久化脚本环境可直接跑常规 .py 规则；受移动系统限制不支持本机 pip 编译二进制轮子，如需重型桌面三方库可配置局域网桌面 Python 远端执行。',
        note: '已内置基础脚本运行时；未安装扩展三方库时仅支持标准库或自定义远端执行器。',
      );
    }
    if (plat == 'ios') {
      return RuntimeEnvItem(
        id: 'python',
        name: 'Python 运行时',
        category: '移动端内置环境',
        available: true,
        platform: plat,
        requiredFor: 'TVBox .py 扩展与 Python 规则',
        binaryPath: '',
        version: '内置 (3.12)',
        installedItems: const ['内置 Python Core', '标准库 HTTP/JSON 解析'],
        capabilitySummary: 'iOS 端：内置 Python Core 可执行基础规则；受 iOS 沙箱限制无法加载外部动态库或安装 pip 轮子。',
        note: '已内置基础脚本运行时；未安装扩展三方库时仅支持标准库或自定义远端执行器。',
      );
    }

    final runner = commandRunner ?? _defaultRunner;
    final candidates = <String>[
      if (cfg.pythonPath.trim().isNotEmpty) cfg.pythonPath.trim(),
      ...await PythonExecutableResolver.resolveOrderedCandidates(),
    ];
    for (final bin in candidates) {
      try {
        final res = await runner(bin, ['-c', _pyProbeScript], PythonExecutableResolver.shouldRunInShell(bin));
        if (res.exitCode != 0) continue;
        final map = tryDecodeLastEnvJsonLine(res.stdout);
        if (map == null) continue;
        final missing = (map['missing'] is List)
            ? (map['missing'] as List).map((e) => '$e').toList()
            : const <String>[];
        final missingSet = missing.toSet();
        final installed = [
          for (final entry in _pyCapLabels.entries)
            if (!missingSet.contains(entry.key)) entry.value,
        ];
        final ver = '${map['ver'] ?? ''}'.trim();
        final exe = '${map['exe'] ?? bin}'.trim();
        return RuntimeEnvItem(
          id: 'python',
          name: 'Python 运行时',
          category: '外部按需依赖',
          available: true,
          platform: plat,
          requiredFor: 'TVBox .py 爬虫与海阔 Python RPC',
          binaryPath: exe,
          version: ver.isNotEmpty ? 'Python $ver' : '可用',
          installedItems: installed,
          missingItems: missing,
          capabilitySummary: '桌面端 (${RuntimeEnvItem.formatPlatformLabel(plat)})：Python ${ver.isNotEmpty ? ver : "就绪"}，已具备 ${installed.length}/${_pyCapLabels.length} 项爬虫能力；${missing.isEmpty ? "全部常用依赖完整就绪。" : "点击下方「补齐缺失 Python 依赖库」可一键 pip 下载 ${missing.join(", ")}。"}',
          note: missing.isEmpty ? '本机 Python 与常用爬虫依赖库全部就绪' : 'Python 已就绪，缺少可选库: ${missing.join(", ")}',
          canConfigurePath: true,
        );
      } catch (_) {}
    }
    return RuntimeEnvItem(
      id: 'python',
      name: 'Python 运行时',
      category: '外部按需依赖',
      available: false,
      platform: plat,
      requiredFor: 'TVBox .py 扩展与 Python 规则',
      missingItems: const ['python'],
      capabilitySummary: '桌面端 (${RuntimeEnvItem.formatPlatformLabel(plat)})：未检测到本机 Python，请使用下方绿色包下载并安装或指定自定义 python 路径。',
      note: '未检测到系统 Python，请按需安装 Python 3.10+ 或指定可执行文件路径。',
      canConfigurePath: true,
    );
  }

  static Future<RuntimeEnvItem> probeNode({
    CodeEnvironmentConfig? config,
    EnvCmdRunner? commandRunner,
    String? platformOverride,
  }) async {
    final cfg = config ?? await CodeEnvironmentConfig.load();
    final plat = platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);
    if (plat != 'windows' && plat != 'macos' && plat != 'linux') {
      final customNode = cfg.nodePath.trim();
      if (customNode.isNotEmpty && File(customNode).existsSync()) {
        return RuntimeEnvItem(
          id: 'node',
          name: 'Node.js (CatVod)',
          category: '外部按需依赖',
          available: true,
          platform: plat,
          requiredFor: 'CatVod 猫源与 drpy-node 扩展脚本',
          binaryPath: customNode,
          version: '沙箱已安装 (${p.basename(customNode)})',
          installedItems: const ['沙箱 libnode.so / Node 动态库', 'CatVod 猫源 (index.js)', 'drpy-node (DS) 本地扩展'],
          capabilitySummary: 'Android 端：已在沙箱就绪 ${p.basename(customNode)}，可直接加载猫源与 drpy-node 规则。',
          note: '已从外部安装包或本地文件载入沙箱运行时',
          canConfigurePath: true,
        );
      }
      return RuntimeEnvItem(
        id: 'node',
        name: 'Node.js (CatVod)',
        category: '外部按需依赖',
        available: false,
        platform: plat,
        requiredFor: 'CatVod 猫源与 drpy-node 扩展脚本',
        missingItems: const ['nodejs-mobile (libnode.so)'],
        capabilitySummary: 'Android 端：未安装 nodejs-mobile（约 57MB，支持 arm64-v8a / armeabi-v7a）。可点击下方「下载并安装」拉取 v18.20.4，或「从文件安装」导入 .zip / libnode.so。',
        note: '尚未安装沙箱 Node.js 运行时，可通过外部插件按需下载或从本地文件导入',
        canConfigurePath: true,
      );
    }

    final runner = commandRunner ?? _defaultRunner;
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final bundled = plat == 'windows' ? p.join(exeDir, 'node', 'node.exe') : p.join(exeDir, 'node', 'node');
    final candidates = <String>[
      if (cfg.nodePath.trim().isNotEmpty) cfg.nodePath.trim(),
      if (File(bundled).existsSync()) bundled,
      'node',
      if (plat == 'windows') 'node.exe',
    ];
    for (final bin in candidates) {
      try {
        final shell = plat == 'windows' && !p.isAbsolute(bin) && !bin.contains(Platform.pathSeparator);
        final res = await runner(bin, ['--version'], shell);
        if (res.exitCode != 0) continue;
        final ver = res.stdout.trim().split(RegExp(r'\r?\n')).first.trim();
        final major = int.tryParse(RegExp(r'v?(\d+)').firstMatch(ver)?.group(1) ?? '') ?? 0;
        final ok = major >= 18;
        return RuntimeEnvItem(
          id: 'node',
          name: 'Node.js (CatVod)',
          category: '外部按需依赖',
          available: ok,
          platform: plat,
          requiredFor: 'CatVod 猫源扩展脚本',
          binaryPath: bin,
          version: ver,
          installedItems: ok ? ['Node $ver (>=18)', 'CatVod 猫源宿主', 'drpy-node / 独立 JS 服务'] : const [],
          missingItems: ok ? const [] : ['Node 18+'],
          capabilitySummary: '桌面端 (${RuntimeEnvItem.formatPlatformLabel(plat)})：${ok ? "Node $ver 已就绪，可运行全部猫源与独立 Node Worker。" : "检测到 $ver 低于 18，请切换桌面绿色包预设并下载更新。"}',
          note: ok ? 'Node.js 版本满足运行要求' : '当前版本 $ver 过低，需安装 Node 18+',
          canConfigurePath: true,
        );
      } catch (_) {}
    }
    return RuntimeEnvItem(
      id: 'node',
      name: 'Node.js (CatVod)',
      category: '外部按需依赖',
      available: false,
      platform: plat,
      requiredFor: 'CatVod 猫源扩展脚本',
      missingItems: const ['Node 18+'],
      capabilitySummary: '桌面端 (${RuntimeEnvItem.formatPlatformLabel(plat)})：未检测到 Node 18+。请在下方选择桌面预置包下载解压，或手动配置 node.exe 路径。',
      note: '未检测到 Node.js，如需运行相关扩展请安装 Node 18+ 或指定路径。',
      canConfigurePath: true,
    );
  }

  static Future<RuntimeEnvItem> probeJava({
    CodeEnvironmentConfig? config,
    EnvCmdRunner? commandRunner,
    Future<Map<String, dynamic>> Function()? jarChecker,
    String? platformOverride,
  }) async {
    final cfg = config ?? await CodeEnvironmentConfig.load();
    final plat = platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);
    if (plat == 'android') {
      final res = await (jarChecker ?? DslExtendedToolkitRouter.checkJarRuntimeSupport)();
      final supported = res['supported'] == true;
      final sdk = '${res['sdkInt'] ?? ''}'.trim();
      return RuntimeEnvItem(
        id: 'java',
        name: 'Java / Android Jar',
        category: '平台能力',
        available: supported,
        platform: plat,
        requiredFor: 'TVBox Android .jar 插件与 Java 工具',
        binaryPath: '',
        version: sdk.isNotEmpty ? 'SDK $sdk' : 'Android',
        installedItems: supported ? const ['Android 原生 .jar / DEX 加载通道', 'TVBox Jar 插件直连'] : const [],
        capabilitySummary: supported
            ? 'Android 端：系统原生 .jar 加载通道已就绪（${sdk.isNotEmpty ? "SDK $sdk" : "Android"}），无需另装桌面 JDK。'
            : 'Android 端：当前设备暂未开启原生 Jar 通道。',
        note: supported ? 'Android 原生 .jar 运行通道就绪' : '当前设备不支持 Jar 通道',
      );
    }
    if (plat == 'ios' || plat == 'web') {
      return const RuntimeEnvItem(
        id: 'java',
        name: 'Java / Jar 运行时',
        category: '外部按需依赖',
        available: false,
        requiredFor: '桌面 Java 工具 & Android TVBox .jar',
        note: '当前平台受系统限制不支持本地 Java 与 .jar 运行，建议使用远端执行器。',
      );
    }

    final runner = commandRunner ?? _defaultRunner;
    final javaVer = await _probeFirstLine(runner, [cfg.effectiveJavaBin, if (cfg.javaPath.trim().isEmpty) 'java'], ['-version'], plat);
    final javacVer = await _probeFirstLine(runner, [cfg.effectiveJavacBin, if (cfg.javacPath.trim().isEmpty) 'javac'], ['-version'], plat);
    final hasJava = javaVer != null;
    final hasJavac = javacVer != null;
    final verNum = RegExp(r'(\d+(?:\.\d+)+)').firstMatch(javaVer?.ver ?? '')?.group(1) ?? '';
    final shortVer = hasJava ? (hasJavac ? 'JDK ${verNum.isNotEmpty ? verNum : "已就绪"}' : 'JRE ${verNum.isNotEmpty ? verNum : "已就绪"}') : '';
    final verDisplay = [if (javaVer != null) javaVer.ver, if (javacVer != null) 'javac: ${javacVer.ver}'].join(' · ');
    return RuntimeEnvItem(
      id: 'java',
      name: 'Java / Jar 运行时',
      category: '外部按需依赖',
      available: hasJava,
      platform: plat,
      requiredFor: '桌面 Java 编译调试（注意 TVBox .jar 仅限 Android）',
      binaryPath: javaVer?.bin ?? '',
      version: shortVer,
      installedItems: [if (hasJava) 'java 运行时', if (hasJavac) 'javac 编译器'],
      missingItems: [if (!hasJava) 'java', if (!hasJavac) 'javac'],
      capabilitySummary: '${verDisplay.isNotEmpty ? "$verDisplay · " : ""}${hasJava ? (hasJavac ? "JDK 就绪；TVBox Android .jar 请用手机端或局域网协同" : "已具备 java 运行环境（缺少 javac）") : "未检测到 java/javac"}',
      note: hasJava
          ? (hasJavac
              ? '本机 JDK 就绪（java + javac）；注：TVBox Android .jar 插件仅移动端支持'
              : '检测到 java 运行时（缺少 javac 编译器）；TVBox Android .jar 仅移动端支持')
          : '未检测到本机 java/javac，如需 Java 支持请按需安装 JDK 17/21 或配置路径',
      canConfigurePath: true,
    );
  }

  static Future<RuntimeEnvItem> probeMagnet({
    CodeEnvironmentConfig? config,
    EnvCmdRunner? commandRunner,
    MagnetHealthChecker? healthChecker,
    AndroidThunderChecker? thunderChecker,
    String? platformOverride,
  }) async {
    final cfg = config ?? await CodeEnvironmentConfig.load();
    final plat = platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);
    final endpoint = cfg.effectiveMagnetEndpoint;
    final daemonHealthy = await (healthChecker != null ? healthChecker(endpoint) : HttpDaemonEngineDriver(baseUrl: endpoint).isAvailable());
    final trackerCnt = cfg.trackerCount;
    final archLabel = plat == 'android' ? 'arm64-v8a' : (plat == 'windows' ? 'windows-x64' : plat);

    if (plat == 'android') {
      final thunderOk = await (thunderChecker != null ? thunderChecker() : _defaultAndroidThunderCheck());
      final thunderInstalled = thunderOk || (cfg.thunderPath.trim().isNotEmpty && File(cfg.thunderPath.trim()).existsSync());
      final localBinOk = cfg.magnetPath.trim().isNotEmpty && File(cfg.magnetPath.trim()).existsSync();
      final openBtOk = daemonHealthy || localBinOk;
      final available = thunderInstalled || openBtOk;
      final modes = <String>[if (thunderInstalled) '迅雷引擎', if (openBtOk) '开源BT'];
      return RuntimeEnvItem(
        id: 'magnet',
        name: '磁力解析引擎 (Magnet)',
        category: '外部按需依赖',
        available: available,
        platform: plat,
        requiredFor: 'magnet:// / thunder:// 边下边播与 Torrent 解析',
        binaryPath: daemonHealthy ? endpoint : (localBinOk ? cfg.magnetPath.trim() : cfg.thunderPath.trim()),
        version: modes.isNotEmpty ? modes.join(' + ') : '',
        installedItems: [if (thunderInstalled) '迅雷下载引擎', if (daemonHealthy) 'HTTP 守护 ($endpoint)', if (localBinOk) '本地 Torrest/rqbit'],
        missingItems: available ? const [] : const ['迅雷库或开源 BT 引擎'],
        capabilitySummary: 'Android 端：优先建议启用迅雷引擎；备选可下载 Torrest 或配置局域网 HTTP 守护。',
        note: available ? '磁力边下边播就绪（${modes.join(" / ")}）' : 'Android 原生磁力与开源守护均未就绪',
        canConfigurePath: true,
        extras: {
          'isAndroid': true,
          'archLabel': archLabel,
          'btArchLabel': '64 位',
          'thunderAvailable': thunderInstalled,
          'thunderStatusText': thunderInstalled ? '已就绪' : '未安装',
          'openBtAvailable': openBtOk,
          'openBtStatusText': daemonHealthy ? 'HTTP 在线' : (localBinOk ? '已装本地包' : '未安装，开源磁力待配置'),
          'trackerCount': trackerCnt,
          'trackerNote': trackerCnt > 0 ? '已加载 $trackerCnt 个加速节点' : '内置/未拉取外部列表',
        },
      );
    }

    String localBin = cfg.magnetPath.trim();
    if (localBin.isNotEmpty && !File(localBin).existsSync()) localBin = '';
    if (localBin.isEmpty && (plat == 'windows' || plat == 'macos' || plat == 'linux')) {
      final probeBin = await _probeFirstLine(commandRunner ?? _defaultRunner, const ['torrest', 'librqbit', 'rqbit'], const ['--version'], plat);
      if (probeBin != null) localBin = probeBin.bin;
    }
    final openBtOk = daemonHealthy || localBin.isNotEmpty;
    return RuntimeEnvItem(
      id: 'magnet',
      name: '磁力解析引擎 (Magnet)',
      category: '外部按需依赖',
      available: openBtOk,
      platform: plat,
      requiredFor: 'magnet:// 边下边播与 Torrent 解析',
      binaryPath: daemonHealthy ? endpoint : localBin,
      version: daemonHealthy ? 'HTTP 在线' : (localBin.isNotEmpty ? '已装本地引擎' : ''),
      installedItems: [if (daemonHealthy) 'HTTP 守护 ($endpoint)', if (localBin.isNotEmpty) p.basename(localBin)],
      missingItems: openBtOk ? const [] : const ['Torrest/rqbit 或 HTTP 守护'],
      capabilitySummary: '桌面端：推荐安装 Torrest / rqbit 或连接局域网 HTTP 守护 ($endpoint)。',
      note: daemonHealthy ? 'HTTP 在线: $endpoint' : (localBin.isNotEmpty ? '已安装本地引擎: $localBin' : '未检测到 HTTP 守护 ($endpoint) 或本地二进制'),
      canConfigurePath: true,
      extras: {
        'isAndroid': false,
        'archLabel': archLabel,
        'btArchLabel': '64 位',
        'thunderAvailable': false,
        'thunderStatusText': '仅 Android 支持（桌面请使用下方开源引擎）',
        'openBtAvailable': openBtOk,
        'openBtStatusText': daemonHealthy ? 'HTTP 在线' : (localBin.isNotEmpty ? '已安装本地包' : '未安装，磁力服务未启动'),
        'trackerCount': trackerCnt,
        'trackerNote': trackerCnt > 0 ? '已加载 $trackerCnt 个加速节点' : '未拉取外部 Tracker 订阅',
      },
    );
  }

  static Future<bool> _defaultAndroidThunderCheck() async {
    try {
      const ch = MethodChannel('deepcloud/thunder');
      final res = await ch.invokeMethod<dynamic>('isSupported');
      if (res == true) return true;
      if (res is Map && res['supported'] == true) return true;
    } catch (_) {}
    return false;
  }

  static Future<({String bin, String ver})?> _probeFirstLine(
    EnvCmdRunner runner,
    List<String> bins,
    List<String> args,
    String plat,
  ) async {
    for (final bin in bins.toSet()) {
      if (bin.trim().isEmpty) continue;
      try {
        final shell = plat == 'windows' && !p.isAbsolute(bin) && !bin.contains(Platform.pathSeparator);
        final res = await runner(bin, args, shell);
        if (res.exitCode != 0) continue;
        final text = '${res.stdout}\n${res.stderr}'.trim();
        final line = text.isNotEmpty ? text.split(RegExp(r'\r?\n')).first.trim() : '已就绪';
        return (bin: bin, ver: line);
      } catch (_) {}
    }
    return null;
  }
}
