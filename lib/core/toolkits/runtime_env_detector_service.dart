import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../engine/catvod/catvod_android_node_bridge.dart';
import '../engine/python/python_executable_resolver.dart';
import '../player/magnet/drivers/http_daemon_driver.dart';
import '../workbench/code_environment_config.dart';
import 'dsl_extended_toolkit_router.dart';
import 'pc_jar_runtime_bridge.dart';
import 'pc_unidbg_spider_runner.dart';
import 'runtime_env_archive_extractor.dart';
import 'runtime_env_macos_resolver.dart';
import 'runtime_env_models.dart';
import 'runtime_env_platform_probes.dart';
import 'runtime_env_uninstaller.dart';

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
    IosPythonChecker? iosPythonChecker,
    AndroidNodeProbeFn? androidNodeChecker,
    String? platformOverride,
  }) async {
    final cfg = configOverride ?? await CodeEnvironmentConfig.load();
    final runner = commandRunner ?? _defaultRunner;
    final plat = platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);

    final results = await Future.wait<RuntimeEnvItem>([
      Future.value(_probeQuickJs(plat)),
      probePython(config: cfg, commandRunner: runner, iosPythonChecker: iosPythonChecker, platformOverride: plat),
      probeNode(config: cfg, commandRunner: runner, androidNodeChecker: androidNodeChecker, platformOverride: plat),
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
    IosPythonChecker? iosPythonChecker,
    AndroidNodeProbeFn? androidNodeChecker,
    String? platformOverride,
  }) {
    return switch (runtimeId) {
      'quickjs' => Future.value(_probeQuickJs(platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem))),
      'python' => probePython(config: config, commandRunner: commandRunner, iosPythonChecker: iosPythonChecker, platformOverride: platformOverride),
      'node' => probeNode(config: config, commandRunner: commandRunner, androidNodeChecker: androidNodeChecker, platformOverride: platformOverride),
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
        canDownloadLocal: false,
        isBuiltin: true,
      );

  static Future<RuntimeEnvItem> probePython({
    CodeEnvironmentConfig? config,
    EnvCmdRunner? commandRunner,
    IosPythonChecker? iosPythonChecker,
    String? platformOverride,
  }) async {
    final cfg = config ?? await CodeEnvironmentConfig.load();
    final plat = platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);
    if (plat == 'android' || plat == 'ios' || plat == 'ohos' || plat == 'web') {
      final iosReady = plat == 'ios' ? await (iosPythonChecker ?? RuntimeEnvPlatformProbes.defaultIosPythonCheck)() : false;
      return RuntimeEnvPlatformProbes.buildRestrictedPythonItem(plat: plat, iosBundleReady: iosReady);
    }

    final runner = commandRunner ?? _defaultRunner;
    final candidates = {
      if (cfg.pythonPath.trim().isNotEmpty) cfg.pythonPath.trim(),
      ...await PythonExecutableResolver.resolveOrderedCandidates(),
      if (plat == 'macos') ...RuntimeEnvMacosResolver.collectPythonCandidates(),
    }.toList();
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
          requiredFor: 'TVBox .py 爬虫与 Python RPC',
          binaryPath: exe,
          version: ver.isNotEmpty ? 'Python $ver' : '可用',
          installedItems: installed,
          missingItems: missing,
          capabilitySummary: '桌面端 (${RuntimeEnvItem.formatPlatformLabel(plat)})：Python ${ver.isNotEmpty ? ver : "就绪"}，已具备 ${installed.length}/${_pyCapLabels.length} 项爬虫能力；${missing.isEmpty ? "全部常用依赖完整就绪。" : "点击下方「补齐缺失 Python 依赖库」可一键 pip 下载 ${missing.join(", ")}。"}',
          note: missing.isEmpty ? '本机 Python 与常用爬虫依赖库全部就绪' : 'Python 已就绪，缺少可选库: ${missing.join(", ")}',
          canConfigurePath: true,
          canUninstall: RuntimeEnvUninstaller.hasSandboxArtifact('python', binaryPath: exe),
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
    AndroidNodeProbeFn? androidNodeChecker,
    String? platformOverride,
  }) async {
    final cfg = config ?? await CodeEnvironmentConfig.load();
    final plat = platformOverride ?? (kIsWeb ? 'web' : Platform.operatingSystem);
    if (plat == 'ios' || plat == 'ohos' || plat == 'web') {
      return RuntimeEnvPlatformProbes.buildRestrictedNodeItem(plat);
    }
    if (plat == 'android') {
      return CatVodAndroidNodeBridge.buildAndroidProbeItem(
        config: cfg,
        platform: plat,
        androidNodeChecker: androidNodeChecker,
      );
    }

    final runner = commandRunner ?? _defaultRunner;
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final bundled = plat == 'windows' ? p.join(exeDir, 'node', 'node.exe') : p.join(exeDir, 'node', 'node');
    final candidates = {
      if (cfg.nodePath.trim().isNotEmpty) cfg.nodePath.trim(),
      if (File(bundled).existsSync()) bundled,
      if (plat == 'macos') ...RuntimeEnvMacosResolver.collectNodeCandidates(),
      'node',
      if (plat == 'windows') 'node.exe',
    }.toList();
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
          canUninstall: RuntimeEnvUninstaller.hasSandboxArtifact('node', binaryPath: bin),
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
      capabilitySummary: '桌面端 (${RuntimeEnvItem.formatPlatformLabel(plat)})：未检测到 Node 18+。请在下方选择桌面预置包下载解压，或手动配置 ${plat == 'windows' ? 'node.exe' : 'node'} 路径。',
      note: '未检测到 Node.js，如需运行相关扩展请安装 Node 18+ 或指定路径。',
      canConfigurePath: true,
    );
  }

  static Future<RuntimeEnvItem> probeJava({
    CodeEnvironmentConfig? config,
    EnvCmdRunner? commandRunner,
    Future<Map<String, dynamic>> Function()? jarChecker,
    String? platformOverride,
    String? managedJavaBin,
    String? managedShimsJar,
    String? managedDex2Jar,
    String? managedDepsJar,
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
        canDownloadLocal: false,
        isBuiltin: true,
      );
    }
    if (plat == 'ios' || plat == 'ohos' || plat == 'web') {
      return RuntimeEnvPlatformProbes.buildRestrictedJavaItem(plat);
    }

    final runner = commandRunner ?? _defaultRunner;
    final managedJava = managedJavaBin ?? await PcJarRuntimeBridge.findManagedJavaExe();
    final managedShims = managedShimsJar ?? await PcJarRuntimeBridge.findManagedShimsJar();
    final hasDex2Jar = (managedDex2Jar ?? await PcJarRuntimeBridge.findManagedDex2Jar() ?? '').trim().isNotEmpty;
    final hasDepsJar = (managedDepsJar ?? await PcJarRuntimeBridge.findManagedDepsJar() ?? '').trim().isNotEmpty;
    final hasUnidbgPack = (await PcUnidbgSpiderRunner.resolveUnidbgPaths(
          persistentRoot: EngineFileSystemBridge.persistentRootDirectory,
          findDex2Jar: PcJarRuntimeBridge.findManagedDex2Jar,
          findDepsJar: PcJarRuntimeBridge.findManagedDepsJar,
        )) !=
        null;
    final javaBins = [
      cfg.effectiveJavaBin,
      if (managedJava != null && managedJava.trim().isNotEmpty) managedJava.trim(),
      if (plat == 'macos') ...RuntimeEnvMacosResolver.collectJavaCandidates('java'),
      if (cfg.javaPath.trim().isEmpty) 'java',
    ];
    final javacBins = [
      cfg.effectiveJavacBin,
      if (plat == 'macos') ...RuntimeEnvMacosResolver.collectJavaCandidates('javac'),
      if (cfg.javacPath.trim().isEmpty) 'javac',
    ];
    final javaVer = await _probeFirstLine(runner, javaBins, ['-version'], plat);
    final javacVer = await _probeFirstLine(runner, javacBins, ['-version'], plat);
    return RuntimeEnvPlatformProbes.buildDesktopJavaItem(
      plat: plat,
      javaBin: javaVer?.bin ?? '',
      javaRawVer: javaVer?.ver ?? '',
      javacRawVer: javacVer?.ver ?? '',
      hasJava: javaVer != null,
      hasJavac: javacVer != null,
      hasManagedShims: (managedShims ?? '').trim().isNotEmpty,
      hasDex2Jar: hasDex2Jar,
      hasDepsJar: hasDepsJar,
      hasUnidbgPack: hasUnidbgPack,
      canUninstall: RuntimeEnvUninstaller.hasSandboxArtifact('java', binaryPath: javaVer?.bin ?? ''),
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
    final archLabel = switch (plat) {
      'android' => RuntimeEnvArchiveExtractor.resolveTargetAbi(isAndroid: true) ?? 'arm64-v8a',
      'windows' => 'windows-x64',
      'macos' => RuntimeEnvMacosResolver.resolveArchLabel(),
      _ => plat,
    };

    if (plat == 'ios' || plat == 'ohos' || plat == 'web') {
      return RuntimeEnvPlatformProbes.buildRestrictedMagnetItem(
        plat: plat,
        endpoint: endpoint,
        daemonHealthy: daemonHealthy,
        trackerCnt: trackerCnt,
      );
    }

    if (plat == 'android') {
      final thunderOk = await (thunderChecker != null ? thunderChecker() : _defaultAndroidThunderCheck());
      final thunderInstalled = thunderOk || (cfg.thunderPath.trim().isNotEmpty && File(cfg.thunderPath.trim()).existsSync());
      final thunderSandbox = !thunderOk && RuntimeEnvUninstaller.hasSandboxArtifact('thunder', binaryPath: cfg.thunderPath);
      final localBinOk = cfg.magnetPath.trim().isNotEmpty && File(cfg.magnetPath.trim()).existsSync();
      final openBtSandbox = RuntimeEnvUninstaller.hasSandboxArtifact('magnet', binaryPath: cfg.magnetPath);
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
        capabilitySummary: 'Android 端：${thunderOk ? "已随安装包内置迅雷引擎（免下载）" : "可导入迅雷支持库"}；支持开启开源 Torrest / 局域网 HTTP 守护作为自动兜底。',
        note: available ? '磁力边下边播就绪（${modes.join(" / ")}）' : 'Android 原生磁力与开源守护均未就绪',
        canConfigurePath: true,
        isBuiltin: thunderOk && !openBtOk && !thunderSandbox,
        canUninstall: openBtSandbox || thunderSandbox,
        extras: {
          'isAndroid': true,
          'archLabel': archLabel,
          'btArchLabel': '64 位',
          'thunderAvailable': thunderInstalled,
          'thunderBuiltin': thunderOk,
          'thunderShowDownload': !thunderOk && !thunderInstalled,
          'thunderCanUninstall': thunderSandbox,
          'thunderStatusText': thunderOk ? '已随安装包内置就绪 (libxl_thunder_sdk.so)' : (thunderInstalled ? '已安装自定义扩展库' : '未就绪'),
          'openBtAvailable': openBtOk,
          'openBtShowDownload': !openBtSandbox,
          'openBtCanUninstall': openBtSandbox,
          'openBtStatusText': daemonHealthy ? 'HTTP 在线' : (localBinOk ? '已装本地包' : '未安装，可选作双引擎兜底'),
          'trackerCount': trackerCnt,
          'trackerNote': trackerCnt > 0 ? '已加载 $trackerCnt 个加速节点' : '内置/未拉取外部列表',
        },
      );
    }

    String localBin = cfg.magnetPath.trim();
    if (localBin.isNotEmpty && !File(localBin).existsSync()) localBin = '';
    if (localBin.isEmpty && (plat == 'windows' || plat == 'macos' || plat == 'linux')) {
      final magnetBins = [if (plat == 'macos') ...RuntimeEnvMacosResolver.collectMagnetCandidates(), 'torrest', 'librqbit', 'rqbit'];
      final probeBin = await _probeFirstLine(commandRunner ?? _defaultRunner, magnetBins, const ['--version'], plat);
      if (probeBin != null) localBin = probeBin.bin;
    }
    final openBtOk = daemonHealthy || localBin.isNotEmpty;
    final desktopOpenBtSandbox = RuntimeEnvUninstaller.hasSandboxArtifact('magnet', binaryPath: localBin);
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
      canUninstall: desktopOpenBtSandbox,
      extras: {
        'isAndroid': false,
        'archLabel': archLabel,
        'btArchLabel': '64 位',
        'thunderAvailable': false,
        'thunderBuiltin': false,
        'thunderShowDownload': false,
        'thunderCanUninstall': false,
        'thunderStatusText': '仅 Android 支持（桌面请使用下方开源引擎）',
        'openBtAvailable': openBtOk,
        'openBtShowDownload': !desktopOpenBtSandbox,
        'openBtCanUninstall': desktopOpenBtSandbox,
        'openBtStatusText': daemonHealthy ? 'HTTP 在线' : (localBin.isNotEmpty ? '已安装本地包' : '未安装，磁力服务未启动'),
        'trackerCount': trackerCnt,
        'trackerNote': trackerCnt > 0 ? '已加载 $trackerCnt 个加速节点' : '未拉取外部 Tracker 订阅',
      },
    );
  }

  static Future<bool> _defaultAndroidThunderCheck() async {
    try {
      final res = await const MethodChannel('deepcloud/thunder').invokeMethod<dynamic>('isSupported');
      return res == true || (res is Map && res['supported'] == true);
    } catch (_) {
      return false;
    }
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
        return (bin: bin, ver: text.isNotEmpty ? text.split(RegExp(r'\r?\n')).first.trim() : '已就绪');
      } catch (_) {}
    }
    return null;
  }
}
