import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import 'code_language.dart';

/// 代码沙箱环境配置（支持本地自定义编译器路径与移动端/云端远端执行器）
class CodeEnvironmentConfig {
  static const String _storageKey = 'sys_code_env_config_v1';

  final String nodePath;
  final String pythonPath;
  final String goPath;
  final String javacPath;
  final String javaPath;
  final String magnetPath;
  final String magnetEndpoint;
  final String thunderPath;
  final int trackerCount;
  final String remoteRunnerUrl;
  final String remoteRunnerToken;
  final bool preferRemoteForCli;

  const CodeEnvironmentConfig({
    this.nodePath = '',
    this.pythonPath = '',
    this.goPath = '',
    this.javacPath = '',
    this.javaPath = '',
    this.magnetPath = '',
    this.magnetEndpoint = '',
    this.thunderPath = '',
    this.trackerCount = 0,
    this.remoteRunnerUrl = '',
    this.remoteRunnerToken = '',
    this.preferRemoteForCli = false,
  });

  String get effectiveNodeBin => nodePath.trim().isNotEmpty ? nodePath.trim() : 'node';
  String get effectivePythonBin => pythonPath.trim().isNotEmpty ? pythonPath.trim() : 'python';
  String get effectiveGoBin => goPath.trim().isNotEmpty ? goPath.trim() : 'go';
  String get effectiveJavacBin => javacPath.trim().isNotEmpty ? javacPath.trim() : 'javac';
  String get effectiveJavaBin => javaPath.trim().isNotEmpty ? javaPath.trim() : 'java';
  String get effectiveMagnetEndpoint => magnetEndpoint.trim().isNotEmpty ? magnetEndpoint.trim().replaceFirst(RegExp(r'/+$'), '') : 'http://127.0.0.1:3030';
  bool get hasRemoteRunner => remoteRunnerUrl.trim().isNotEmpty;

  Map<String, dynamic> toJson() => {
        'nodePath': nodePath,
        'pythonPath': pythonPath,
        'goPath': goPath,
        'javacPath': javacPath,
        'javaPath': javaPath,
        'magnetPath': magnetPath,
        'magnetEndpoint': magnetEndpoint,
        'thunderPath': thunderPath,
        'trackerCount': trackerCount,
        'remoteRunnerUrl': remoteRunnerUrl,
        'remoteRunnerToken': remoteRunnerToken,
        'preferRemoteForCli': preferRemoteForCli,
      };

  factory CodeEnvironmentConfig.fromJson(Map<String, dynamic> json) => CodeEnvironmentConfig(
        nodePath: '${json['nodePath'] ?? ''}',
        pythonPath: '${json['pythonPath'] ?? ''}',
        goPath: '${json['goPath'] ?? ''}',
        javacPath: '${json['javacPath'] ?? ''}',
        javaPath: '${json['javaPath'] ?? ''}',
        magnetPath: '${json['magnetPath'] ?? ''}',
        magnetEndpoint: '${json['magnetEndpoint'] ?? ''}',
        thunderPath: '${json['thunderPath'] ?? ''}',
        trackerCount: int.tryParse('${json['trackerCount'] ?? 0}') ?? 0,
        remoteRunnerUrl: '${json['remoteRunnerUrl'] ?? ''}',
        remoteRunnerToken: '${json['remoteRunnerToken'] ?? ''}',
        preferRemoteForCli: json['preferRemoteForCli'] == true,
      );

  CodeEnvironmentConfig copyWith({
    String? nodePath,
    String? pythonPath,
    String? goPath,
    String? javacPath,
    String? javaPath,
    String? magnetPath,
    String? magnetEndpoint,
    String? thunderPath,
    int? trackerCount,
    String? remoteRunnerUrl,
    String? remoteRunnerToken,
    bool? preferRemoteForCli,
  }) =>
      CodeEnvironmentConfig(
        nodePath: nodePath ?? this.nodePath,
        pythonPath: pythonPath ?? this.pythonPath,
        goPath: goPath ?? this.goPath,
        javacPath: javacPath ?? this.javacPath,
        javaPath: javaPath ?? this.javaPath,
        magnetPath: magnetPath ?? this.magnetPath,
        magnetEndpoint: magnetEndpoint ?? this.magnetEndpoint,
        thunderPath: thunderPath ?? this.thunderPath,
        trackerCount: trackerCount ?? this.trackerCount,
        remoteRunnerUrl: remoteRunnerUrl ?? this.remoteRunnerUrl,
        remoteRunnerToken: remoteRunnerToken ?? this.remoteRunnerToken,
        preferRemoteForCli: preferRemoteForCli ?? this.preferRemoteForCli,
      );

  static Future<CodeEnvironmentConfig> load() async {
    try {
      final raw = await AppDatabase.instance.getVar(_storageKey);
      if (raw == null || raw.trim().isEmpty) return const CodeEnvironmentConfig();
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) return CodeEnvironmentConfig.fromJson(decoded);
      if (decoded is Map) return CodeEnvironmentConfig.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {}
    return const CodeEnvironmentConfig();
  }

  static Future<void> save(CodeEnvironmentConfig cfg) async {
    try {
      await AppDatabase.instance.putVar(_storageKey, jsonEncode(cfg.toJson()));
    } catch (_) {}
  }
}

/// 单个语言真实运行时环境探测结果
class ToolchainProbeResult {
  final CodeLanguage language;
  final bool availableLocally;
  final String resolvedBinary;
  final String versionText;
  final String diagnosticNote;

  const ToolchainProbeResult({
    required this.language,
    required this.availableLocally,
    required this.resolvedBinary,
    required this.versionText,
    required this.diagnosticNote,
  });
}

/// 真实系统工具链探测器（桌面端直接调用 Process 校验版本，移动端准确反映系统沙箱边界）
class CodeEnvironmentProbe {
  CodeEnvironmentProbe._();

  static bool get isDesktopPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  static Future<Map<CodeLanguage, ToolchainProbeResult>> probeAll(
    CodeEnvironmentConfig cfg,
  ) async {
    final results = <CodeLanguage, ToolchainProbeResult>{};
    results[CodeLanguage.javascript] = await _probeJs(cfg);
    results[CodeLanguage.html] = _probeHtml();
    if (!isDesktopPlatform) {
      results[CodeLanguage.python] = const ToolchainProbeResult(
        language: CodeLanguage.python,
        availableLocally: false,
        resolvedBinary: '',
        versionText: '',
        diagnosticNote: '移动端系统沙箱禁止调用外部 CLI 进程，请配置远端 Runner URL 运行调试。',
      );
      results[CodeLanguage.go] = const ToolchainProbeResult(
        language: CodeLanguage.go,
        availableLocally: false,
        resolvedBinary: '',
        versionText: '',
        diagnosticNote: 'iOS/Android 沙箱受 W^X 与不可 fork 限制，Go 编译运行需配置远端或桌面执行器。',
      );
      results[CodeLanguage.java] = const ToolchainProbeResult(
        language: CodeLanguage.java,
        availableLocally: false,
        resolvedBinary: '',
        versionText: '',
        diagnosticNote: 'iOS 沙箱禁止无越狱 JIT 与 javac 子进程，Java 编译调试需配置远端执行器。',
      );
      return results;
    }

    final parallel = await Future.wait([
      _probeCli(
        language: CodeLanguage.python,
        candidates: [cfg.effectivePythonBin, if (cfg.pythonPath.trim().isEmpty) 'python3'],
        args: const ['--version'],
        missingHint: '未在系统 PATH 中检测到 Python，请在环境配置中指定 python.exe / python3 路径或配置远端执行器。',
      ),
      _probeCli(
        language: CodeLanguage.go,
        candidates: [cfg.effectiveGoBin],
        args: const ['version'],
        missingHint: '未在系统 PATH 中检测到 Go 工具链，请安装 Go 或填写 go 可执行文件绝对路径。',
      ),
      _probeCli(
        language: CodeLanguage.java,
        candidates: [cfg.effectiveJavacBin],
        args: const ['-version'],
        missingHint: '未检测到 JDK 编译器 javac，请安装 JDK 17/21 或填写 javac 绝对路径。',
      ),
    ]);
    for (final r in parallel) {
      results[r.language] = r;
    }
    return results;
  }

  static Future<ToolchainProbeResult> _probeJs(CodeEnvironmentConfig cfg) async {
    String note = '内置脚本引擎全平台可用';
    if (isDesktopPlatform) {
      final node = await _probeCli(
        language: CodeLanguage.javascript,
        candidates: [cfg.effectiveNodeBin],
        args: const ['--version'],
        missingHint: '',
      );
      if (node.availableLocally) {
        note = '内置脚本引擎就绪 · 同时检测到本机 Node.js ${node.versionText}';
      }
    }
    return ToolchainProbeResult(
      language: CodeLanguage.javascript,
      availableLocally: true,
      resolvedBinary: '内置脚本引擎',
      versionText: 'ES2020+',
      diagnosticNote: note,
    );
  }

  static ToolchainProbeResult _probeHtml() {
    return const ToolchainProbeResult(
      language: CodeLanguage.html,
      availableLocally: true,
      resolvedBinary: '内置网页引擎',
      versionText: 'HTML5 / ES6',
      diagnosticNote: '使用内置网页引擎实时渲染页面并捕获控制台日志',
    );
  }

  static Future<ToolchainProbeResult> _probeCli({
    required CodeLanguage language,
    required List<String> candidates,
    required List<String> args,
    required String missingHint,
  }) async {
    for (final bin in candidates) {
      if (bin.trim().isEmpty) continue;
      try {
        final res = await Process.run(bin, args).timeout(const Duration(seconds: 3));
        if (res.exitCode == 0) {
          final out = '${res.stdout}\n${res.stderr}'.trim().split('\n').first.trim();
          return ToolchainProbeResult(
            language: language,
            availableLocally: true,
            resolvedBinary: bin,
            versionText: out.isNotEmpty ? out : '已就绪',
            diagnosticNote: '本机真实环境就绪 ($bin)',
          );
        }
      } catch (_) {}
    }
    return ToolchainProbeResult(
      language: language,
      availableLocally: false,
      resolvedBinary: '',
      versionText: '',
      diagnosticNote: missingHint,
    );
  }
}
