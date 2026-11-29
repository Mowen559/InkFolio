import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../../player/local_media_proxy_service.dart';
import 'pyspider_daemon_source.dart';
import 'python_executable_resolver.dart';
import 'python_runtime_loader.dart';
import 'tvbox_spider_adapter.dart';

/// 桌面端常驻 Python Spider 守护进程客户端（stdin/stdout JSON-Lines 通信，支持 _spiders 实例复用与 /spider-proxy 转发）
class PythonDaemonClient {
  PythonDaemonClient._();
  static final PythonDaemonClient instance = PythonDaemonClient._();

  Process? _proc;
  Completer<Process?>? _starting;
  StreamSubscription<String>? _stdoutSub;
  StreamSubscription<String>? _stderrSub;
  int _nextId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pending = {};
  int? _syncedPort;

  bool get isSupportedPlatform =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  bool get isRunning => _proc != null;

  Future<Process?> _ensureStarted({String? ruleFilesDirectory}) async {
    if (!isSupportedPlatform) return null;
    if (_proc != null) return _proc;
    if (_starting != null) return _starting!.future;

    final startCompleter = Completer<Process?>();
    _starting = startCompleter;
    try {
      final dir = ruleFilesDirectory?.trim().isNotEmpty == true
          ? (PythonRuntimeLoader.getOrInitRuntimeDirectorySync(baseFilesDir: ruleFilesDirectory)?.path ??
              await PythonRuntimeLoader.getRuntimePath())
          : await PythonRuntimeLoader.getRuntimePath();
      final daemonFile = File(p.join(dir, 'pyspider_daemon.py'));
      await daemonFile.writeAsString(PySpiderDaemonSource.source, flush: true);

      final candidates = await PythonExecutableResolver.resolveOrderedCandidates(runtimeDir: dir);
      final env = PythonExecutableResolver.cleanProcessEnv();
      for (final bin in candidates) {
        try {
          final proc = await Process.start(
            bin,
            ['-u', daemonFile.path],
            workingDirectory: dir,
            runInShell: PythonExecutableResolver.shouldRunInShell(bin),
            environment: env,
          );
          _attachProcessStreams(proc);
          final ok = await _sendRpc({'op': 'ping'}, timeout: const Duration(seconds: 4));
          if (ok['ok'] == true) {
            startCompleter.complete(_proc);
            return _proc;
          }
          await dispose();
        } catch (_) {
          await dispose();
        }
      }

      startCompleter.complete(null);
      return null;
    } catch (e) {
      debugPrint('[PythonDaemon] start failed: $e');
      await dispose();
      startCompleter.complete(null);
      return null;
    } finally {
      _starting = null;
    }
  }

  void _attachProcessStreams(Process proc) {
    _proc = proc;
    _stdoutSub = proc.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(_onStdoutLine, onError: (_) => _teardown());
    _stderrSub = proc.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) => debugPrint('[PythonDaemon stderr] $line'));
    unawaited(proc.exitCode.then((_) => _teardown()));
  }

  void _onStdoutLine(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty) return;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is! Map) return;
      final id = int.tryParse('${decoded['id']}');
      if (id == null) return;
      final c = _pending.remove(id);
      if (c != null && !c.isCompleted) {
        c.complete(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
  }

  Future<Map<String, dynamic>> _sendRpc(
    Map<String, dynamic> req, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final proc = _proc;
    if (proc == null) return {'ok': false, 'error': 'daemon not running'};
    final id = _nextId++;
    final payload = <String, dynamic>{...req, 'id': id};
    final comp = Completer<Map<String, dynamic>>();
    _pending[id] = comp;
    try {
      proc.stdin.writeln(jsonEncode(payload));
      return await comp.future.timeout(timeout, onTimeout: () {
        _pending.remove(id);
        return {'ok': false, 'error': 'Python 守护进程响应超时 (${timeout.inSeconds}s)'};
      });
    } catch (e) {
      _pending.remove(id);
      return {'ok': false, 'error': e.toString()};
    }
  }

  /// 通过常驻守护进程执行 Spider 方法（若守护进程不可用返回 `null` 由上层透明回退单次进程）
  Future<({bool handled, dynamic data})> tryInvoke(
    Map<String, dynamic> payload, {
    String? ruleFilesDirectory,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final proc = await _ensureStarted(ruleFilesDirectory: ruleFilesDirectory);
    if (proc == null) return (handled: false, data: null);

    final proxyPort = LocalMediaProxyService.instance.port;
    if (proxyPort > 0 && _syncedPort != proxyPort) {
      _syncedPort = proxyPort;
      unawaited(_sendRpc({'op': 'port', 'port': proxyPort}, timeout: const Duration(seconds: 3)));
    }

    final method = payload['method']?.toString() ?? 'homeContent';
    final resp = await _sendRpc(
      {
        'op': 'call',
        'key': payload['key'] ?? payload['siteKey'] ?? 'default',
        'pyPath': payload['pyPath'] ?? '',
        'extend': payload['extend'] ?? '',
        'method': method,
        'methods': payload['methods'] ?? [method],
        'args': payload['args'] ?? const [],
        'argCandidates': payload['argCandidates'] ?? [payload['args'] ?? const []],
        'extraLibPaths': payload['extraLibPaths'] ?? const [],
      },
      timeout: timeout,
    );

    if (resp['ok'] == true) {
      return (handled: true, data: resp['result']);
    }
    final errMsg = resp['error']?.toString() ?? 'Python 守护进程执行失败';
    if (resp['code'] == 404 || errMsg.contains('File not found') || errMsg.contains('响应超时')) {
      return (
        handled: true,
        data: TvBoxSpiderAdapter.createErrorFallback(method: method, errorMessage: errMsg),
      );
    }
    return (
      handled: true,
      data: TvBoxSpiderAdapter.createErrorFallback(method: method, errorMessage: errMsg),
    );
  }

  /// 调用已缓存 Python Spider 的 `localProxy(params)`
  Future<Map<String, dynamic>?> proxy(Map<String, String> params) async {
    final proc = await _ensureStarted();
    if (proc == null) return null;
    final resp = await _sendRpc({'op': 'proxy', 'params': params}, timeout: const Duration(seconds: 20));
    if (resp['ok'] == true && resp['result'] is Map) {
      return Map<String, dynamic>.from(resp['result'] as Map);
    }
    return null;
  }

  Future<void> release(String key) async {
    if (_proc == null) return;
    await _sendRpc({'op': 'release', 'key': key}, timeout: const Duration(seconds: 3));
  }

  void _teardown() {
    _stdoutSub?.cancel();
    _stderrSub?.cancel();
    _stdoutSub = null;
    _stderrSub = null;
    _proc = null;
    _syncedPort = null;
    for (final c in _pending.values) {
      if (!c.isCompleted) c.complete({'ok': false, 'error': 'daemon exited'});
    }
    _pending.clear();
  }

  Future<void> dispose() async {
    final p = _proc;
    _teardown();
    try {
      p?.kill();
    } catch (_) {}
  }
}
