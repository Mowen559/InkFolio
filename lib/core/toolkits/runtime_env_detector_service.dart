import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../engine/python/python_executable_resolver.dart';
import '../workbench/code_environment_config.dart';
import 'dsl_extended_toolkit_router.dart';

/// 单个运行时的轻量级探测状态条目（绝不内置重型二进制，仅做真实探测与指引）
class RuntimeEnvItem {
  final String id;
  final String name;
  final String category;
  final bool available;
  final String requiredFor;
  final String binaryPath;
  final String version;
  final List<String> missingItems;
  final String note;
  final bool canConfigurePath;

  const RuntimeEnvItem({
    required this.id,
    required this.name,
    required this.category,
    required this.available,
    required this.requiredFor,
    this.binaryPath = '',
    this.version = '',
    this.missingItems = const [],
    this.note = '',
    this.canConfigurePath = false,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category,
        'available': available,
        'requiredFor': requiredFor,
        'binaryPath': binaryPath,
        'version': version,
        'missingItems': missingItems,
        'note': note,
        'canConfigurePath': canConfigurePath,
      };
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

/// 轻量化跨端运行环境检测器（QuickJS / Python / Node.js / Java & Android Jar）
class RuntimeEnvDetectorService {
  RuntimeEnvDetectorService._();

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
    ]);
    return RuntimeEnvReport(
      platform: plat,
      checkedAtMs: DateTime.now().millisecondsSinceEpoch,
      items: results,
    );
  }

  static RuntimeEnvItem _probeQuickJs(String plat) => RuntimeEnvItem(
        id: 'quickjs',
        name: 'QuickJS / HTML5',
        category: '内置核心',
        available: true,
        requiredFor: '海阔 JS 规则、Forward 组件与网页渲染',
        binaryPath: 'flutter_js (内置)',
        version: 'ES2020+',
        note: '随客户端内置就绪（$plat），无需外部依赖',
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
    if (plat == 'android' || plat == 'ios') {
      final label = plat == 'ios' ? 'iOS' : 'Android';
      return RuntimeEnvItem(
        id: 'python',
        name: 'Python 运行时',
        category: '移动端受限沙箱',
        available: true,
        requiredFor: 'TVBox .py 爬虫与海阔 Python RPC',
        binaryPath: 'MobilePersistentPython / serious_python (内置持久化桥接)',
        version: 'Embedded (3.12)',
        note: '$label 已内置持久化嵌入式 CPython 运行时（外部子进程受系统沙箱禁止）；未附带离线三方库包时仅支持标准库或自配远端 Runner。',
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
        final map = _tryDecodeLastJsonLine(res.stdout);
        if (map == null) continue;
        final missing = (map['missing'] is List)
            ? (map['missing'] as List).map((e) => '$e').toList()
            : const <String>[];
        final ver = '${map['ver'] ?? ''}'.trim();
        final exe = '${map['exe'] ?? bin}'.trim();
        return RuntimeEnvItem(
          id: 'python',
          name: 'Python 运行时',
          category: '外部按需依赖',
          available: true,
          requiredFor: 'TVBox .py 爬虫与海阔 Python RPC',
          binaryPath: exe,
          version: ver.isNotEmpty ? 'Python $ver' : '可用',
          missingItems: missing,
          note: missing.isEmpty ? '本机 Python 与常用爬虫依赖库全部就绪' : 'Python 已就绪，缺少可选库: ${missing.join(", ")}',
          canConfigurePath: true,
        );
      } catch (_) {}
    }
    return const RuntimeEnvItem(
      id: 'python',
      name: 'Python 运行时',
      category: '外部按需依赖',
      available: false,
      requiredFor: 'TVBox .py 爬虫与海阔 Python RPC',
      note: '未检测到系统 Python（墨海不内置 Python 二进制），请按需安装 Python 3.10+ 或指定路径。',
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
      return RuntimeEnvItem(
        id: 'node',
        name: 'Node.js (CatVod)',
        category: '外部按需依赖',
        available: false,
        requiredFor: 'CatVod 猫源 index.js (worker_threads)',
        note: '仅桌面端支持 CatVod Node Worker，$plat 端暂不支持。',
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
          requiredFor: 'CatVod 猫源 index.js (worker_threads)',
          binaryPath: bin,
          version: ver,
          note: ok ? 'Node.js 版本满足 CatVod worker_threads 要求' : '当前版本 $ver 过低，CatVod 需 Node 18+',
          canConfigurePath: true,
        );
      } catch (_) {}
    }
    return const RuntimeEnvItem(
      id: 'node',
      name: 'Node.js (CatVod)',
      category: '外部按需依赖',
      available: false,
      requiredFor: 'CatVod 猫源 index.js (worker_threads)',
      note: '未检测到 Node.js（墨海不内置 Node 二进制），如需运行 CatVod 请安装 Node 18+ 或指定路径。',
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
        requiredFor: 'TVBox Android .jar 插件与 Java 工具',
        binaryPath: 'Android Dalvik / ART',
        version: sdk.isNotEmpty ? 'SDK $sdk' : 'Android',
        note: supported ? 'Android 原生 .jar 运行通道就绪' : '当前设备不支持 Jar 通道',
      );
    }
    if (plat == 'ios' || plat == 'web') {
      return RuntimeEnvItem(
        id: 'java',
        name: 'Java / Jar 运行时',
        category: '外部按需依赖',
        available: false,
        requiredFor: '桌面 JVM 工具 & Android TVBox .jar',
        note: '$plat 沙箱禁止 JVM 与 Dalvik .jar 运行，建议使用远端执行器。',
      );
    }

    final runner = commandRunner ?? _defaultRunner;
    final javaVer = await _probeFirstLine(runner, [cfg.effectiveJavaBin, if (cfg.javaPath.trim().isEmpty) 'java'], ['-version'], plat);
    final javacVer = await _probeFirstLine(runner, [cfg.effectiveJavacBin, if (cfg.javacPath.trim().isEmpty) 'javac'], ['-version'], plat);
    final hasJava = javaVer != null;
    final hasJavac = javacVer != null;
    final verDisplay = [if (javaVer != null) javaVer.ver, if (javacVer != null) 'javac: ${javacVer.ver}'].join(' · ');
    return RuntimeEnvItem(
      id: 'java',
      name: 'Java / Jar 运行时',
      category: '外部按需依赖',
      available: hasJava,
      requiredFor: '桌面 Java 编译调试（注意 TVBox .jar 仅限 Android）',
      binaryPath: javaVer?.bin ?? '',
      version: verDisplay,
      missingItems: [if (!hasJava) 'java', if (!hasJavac) 'javac'],
      note: hasJava
          ? (hasJavac
              ? '本机 JDK 就绪（java + javac）；注：TVBox Android .jar 插件仅移动端支持'
              : '检测到 java 运行时（缺少 javac 编译器）；TVBox Android .jar 仅移动端支持')
          : '未检测到本机 java/javac（墨海不内置 JDK），如需 Java 支持请按需安装 JDK 17/21 或配置路径',
      canConfigurePath: true,
    );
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

  static Map<String, dynamic>? _tryDecodeLastJsonLine(String stdout) {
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
}
