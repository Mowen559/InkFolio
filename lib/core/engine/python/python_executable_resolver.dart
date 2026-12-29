import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../../player/local_media_proxy_router.dart';
import '../../toolkits/runtime_env_macos_resolver.dart';
import '../../workbench/code_environment_config.dart';

/// 桌面端 Python 可执行文件探索、依赖评分选型与安全环境变量构造器
class PythonExecutableResolver {
  PythonExecutableResolver._();

  static const String _probeExpr =
      'import json,importlib.util,sys;'
      'mods=["requests","urllib3","bs4","lxml","pyquery","Crypto","Cryptodome","aiohttp"];'
      'print(json.dumps({"exe":sys.executable,"score":sum(1 for m in mods if importlib.util.find_spec(m) is not None)}))';

  static List<String>? _cachedCandidates;
  static String? _customPythonPath;

  static void setCustomPythonPath(String? path) {
    final next = path?.trim() ?? '';
    if (_customPythonPath != next) {
      _customPythonPath = next;
      _cachedCandidates = null;
    }
  }

  @visibleForTesting
  static void resetCacheForTest() {
    _cachedCandidates = null;
    _customPythonPath = null;
  }

  /// 若未显式配置代理环境变量，则复用宿主捕获的系统代理注入（并保留回环地址直连）
  @visibleForTesting
  static void applySystemProxyToEnv(
    Map<String, String> env, {
    required String? proxyDirective,
  }) {
    final hasExplicit = const ['HTTP_PROXY', 'HTTPS_PROXY', 'http_proxy', 'https_proxy']
        .any((k) => (env[k] ?? '').trim().isNotEmpty);
    if (hasExplicit) return;
    final raw = (proxyDirective ?? '').trim();
    if (raw.isEmpty || raw.toUpperCase() == 'DIRECT') return;
    final candidate = raw.toUpperCase().startsWith('PROXY ') ? raw.substring(6).trim() : raw;
    if (candidate.isEmpty) return;
    final proxyUrl = candidate.contains('://') ? candidate : 'http://$candidate';
    env['HTTP_PROXY'] = proxyUrl;
    env['HTTPS_PROXY'] = proxyUrl;
    env['http_proxy'] = proxyUrl;
    env['https_proxy'] = proxyUrl;
    if ((env['NO_PROXY'] ?? env['no_proxy'] ?? '').trim().isEmpty) {
      env['NO_PROXY'] = 'localhost,127.0.0.1,::1';
      env['no_proxy'] = 'localhost,127.0.0.1,::1';
    }
  }

  /// 生成移除历史 PYTHONHOME/PYTHONPATH 干扰、强制 UTF-8 输出并继承系统代理的干净进程环境
  static Map<String, String> cleanProcessEnv() {
    final env = Map<String, String>.from(Platform.environment);
    env.remove('PYTHONPATH');
    env.remove('PYTHONHOME');
    env['PYTHONUTF8'] = '1';
    env['PYTHONIOENCODING'] = 'utf-8';
    try {
      final directive = LocalMediaProxyRouter.instance
          .resolveProxyDirective(Uri.parse('https://example.com/'));
      applySystemProxyToEnv(env, proxyDirective: directive);
    } catch (_) {}
    return env;
  }

  /// 仅当命令非绝对路径且依赖 shell PATH 解析时才启用外壳
  static bool shouldRunInShell(String bin) =>
      Platform.isWindows && !p.isAbsolute(bin) && !bin.contains(Platform.pathSeparator) && !bin.contains('/');

  @visibleForTesting
  static List<String> parseWhereOrPyOutput(String raw, {required bool isWindows}) {
    final out = <String>[];
    for (final rawLine in raw.split(RegExp(r'\r?\n'))) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;
      // 兼容 `py -0p` 输出，如 `-V:3.14 * C:\Users\...\python.exe` 或 `-3.12-64 D:\...\python.exe`
      if (isWindows && line.startsWith('-')) {
        final match = RegExp(r'[A-Za-z]:\\.+?\.exe', caseSensitive: false).firstMatch(line);
        if (match == null) continue;
        line = match.group(0)!;
      }
      if (line.toLowerCase().contains('windowsapps\\python.exe') ||
          line.toLowerCase().contains('windowsapps\\python3.exe')) {
        // 优先保留真实解释器路径，仅将 WindowsApps 别名作为末尾后备
        out.add(line);
        continue;
      }
      out.insert(0, line);
    }
    return out;
  }

  static Future<List<String>> resolveOrderedCandidates({String? runtimeDir}) async {
    try {
      final cfg = await CodeEnvironmentConfig.load();
      setCustomPythonPath(cfg.pythonPath);
    } catch (_) {}
    if (_cachedCandidates != null && _cachedCandidates!.isNotEmpty) {
      return _cachedCandidates!;
    }
    final raw = await _collectRawCandidates(runtimeDir: runtimeDir);
    final ranked = await _rankCandidatesAsync(raw);
    _cachedCandidates = _prependCustom(ranked.isNotEmpty ? ranked : const ['python3', 'python', 'py']);
    return _cachedCandidates!;
  }

  static List<String> resolveOrderedCandidatesSync({String? runtimeDir}) {
    if (_cachedCandidates != null && _cachedCandidates!.isNotEmpty) {
      return _cachedCandidates!;
    }
    final raw = _collectRawCandidatesSync(runtimeDir: runtimeDir);
    final ranked = _rankCandidatesSync(raw);
    _cachedCandidates = _prependCustom(ranked.isNotEmpty ? ranked : const ['python3', 'python', 'py']);
    return _cachedCandidates!;
  }

  static List<String> _prependCustom(List<String> list) {
    final custom = _customPythonPath?.trim() ?? '';
    if (custom.isEmpty) return list;
    return [custom, ...list.where((e) => e != custom)];
  }

  static Future<List<String>> _collectRawCandidates({String? runtimeDir}) async {
    final raw = <String>[
      if ((_customPythonPath?.trim() ?? '').isNotEmpty) _customPythonPath!.trim(),
      ..._bundledCandidates(runtimeDir: runtimeDir),
    ];
    if (Platform.isWindows) {
      for (final cmd in const [
        ('py', ['-0p']),
        ('where', ['python3']),
        ('where', ['python']),
      ]) {
        try {
          final res = await Process.run(cmd.$1, cmd.$2, runInShell: false);
          if (res.exitCode == 0) {
            raw.addAll(parseWhereOrPyOutput(res.stdout.toString(), isWindows: true));
          }
        } catch (_) {}
      }
    } else {
      try {
        final res = await Process.run('which', ['-a', 'python3', 'python'], runInShell: false);
        if (res.exitCode == 0) {
          raw.addAll(parseWhereOrPyOutput(res.stdout.toString(), isWindows: false));
        }
      } catch (_) {}
    }
    if (Platform.isMacOS) {
      raw.addAll(RuntimeEnvMacosResolver.collectPythonCandidates());
    }
    raw.addAll(const ['python3', 'python', 'py']);
    return _dedupeRaw(raw);
  }

  static List<String> _collectRawCandidatesSync({String? runtimeDir}) {
    final raw = <String>[
      if ((_customPythonPath?.trim() ?? '').isNotEmpty) _customPythonPath!.trim(),
      ..._bundledCandidates(runtimeDir: runtimeDir),
    ];
    if (Platform.isWindows) {
      for (final cmd in const [
        ('py', ['-0p']),
        ('where', ['python3']),
        ('where', ['python']),
      ]) {
        try {
          final res = Process.runSync(cmd.$1, cmd.$2, runInShell: false);
          if (res.exitCode == 0) {
            raw.addAll(parseWhereOrPyOutput(res.stdout.toString(), isWindows: true));
          }
        } catch (_) {}
      }
    } else {
      try {
        final res = Process.runSync('which', ['-a', 'python3', 'python'], runInShell: false);
        if (res.exitCode == 0) {
          raw.addAll(parseWhereOrPyOutput(res.stdout.toString(), isWindows: false));
        }
      } catch (_) {}
    }
    if (Platform.isMacOS) {
      raw.addAll(RuntimeEnvMacosResolver.collectPythonCandidates());
    }
    raw.addAll(const ['python3', 'python', 'py']);
    return _dedupeRaw(raw);
  }

  static List<String> _bundledCandidates({String? runtimeDir}) {
    final out = <String>[];
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final rel = Platform.isWindows ? p.join('python', 'python.exe') : p.join('python', 'bin', 'python3');
    for (final base in [exeDir, if (runtimeDir != null && runtimeDir.trim().isNotEmpty) runtimeDir.trim()]) {
      final cand = p.join(base, rel);
      if (File(cand).existsSync()) out.add(cand);
    }
    return out;
  }

  static List<String> _dedupeRaw(List<String> input) {
    final seen = <String>{};
    final out = <String>[];
    for (final c in input) {
      final t = c.trim();
      if (t.isEmpty) continue;
      if (p.isAbsolute(t) && !File(t).existsSync()) continue;
      final key = Platform.isWindows ? t.toLowerCase() : t;
      if (seen.add(key)) out.add(t);
    }
    return out;
  }

  static Future<List<String>> _rankCandidatesAsync(List<String> candidates) async {
    final scored = <({String exe, int score, int order})>[];
    final seenExe = <String>{};
    final env = cleanProcessEnv();
    for (var i = 0; i < candidates.length; i++) {
      final bin = candidates[i];
      try {
        final res = await Process.run(
          bin,
          ['-c', _probeExpr],
          runInShell: shouldRunInShell(bin),
          environment: env,
        ).timeout(const Duration(seconds: 3));
        _collectScored(res, bin, i, scored, seenExe);
      } catch (_) {}
    }
    return _sortScored(scored);
  }

  static List<String> _rankCandidatesSync(List<String> candidates) {
    final scored = <({String exe, int score, int order})>[];
    final seenExe = <String>{};
    final env = cleanProcessEnv();
    for (var i = 0; i < candidates.length; i++) {
      final bin = candidates[i];
      try {
        final res = Process.runSync(
          bin,
          ['-c', _probeExpr],
          runInShell: shouldRunInShell(bin),
          environment: env,
        );
        _collectScored(res, bin, i, scored, seenExe);
      } catch (_) {}
    }
    return _sortScored(scored);
  }

  static void _collectScored(
    ProcessResult res,
    String bin,
    int order,
    List<({String exe, int score, int order})> scored,
    Set<String> seenExe,
  ) {
    if (res.exitCode != 0) return;
    final parsed = _parseProbeOutput(res.stdout.toString(), fallbackBin: bin);
    if (parsed == null) return;
    final key = Platform.isWindows ? parsed.exe.toLowerCase() : parsed.exe;
    if (seenExe.add(key)) {
      scored.add((exe: parsed.exe, score: parsed.score, order: order));
    }
  }

  static List<String> _sortScored(List<({String exe, int score, int order})> scored) {
    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      return byScore != 0 ? byScore : a.order.compareTo(b.order);
    });
    return scored.map((e) => e.exe).toList();
  }

  static ({String exe, int score})? _parseProbeOutput(String stdout, {required String fallbackBin}) {
    for (final line in stdout.split(RegExp(r'\r?\n')).reversed) {
      final t = line.trim();
      if (!t.startsWith('{')) continue;
      try {
        final map = jsonDecode(t);
        if (map is! Map) continue;
        final exe = '${map['exe'] ?? ''}'.trim();
        final resolved = exe.isNotEmpty && File(exe).existsSync() ? exe : fallbackBin;
        final score = int.tryParse('${map['score'] ?? 0}') ?? 0;
        return (exe: resolved, score: score);
      } catch (_) {}
    }
    return null;
  }
}
