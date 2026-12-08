import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../bridge/engine_filesystem_bridge.dart';
import 'mobile_persistent_python.dart';
import 'python_daemon_client.dart';
import 'python_executable_resolver.dart';
import 'python_runtime_loader.dart';
import 'skulpt_python_fallback_runner.dart';
import 'tvbox_spider_adapter.dart';

/// 跨平台 Python 爬虫调度器与执行引擎
///
/// 遵循极简单一职责原则，管理端侧 Python 解释器生命周期，
/// 提供本地服务优先探测、嵌入式运行时调度与超时熔断防护。
class HikerPythonRunner {
  HikerPythonRunner._();

  static const Duration executionTimeout = Duration(seconds: 15);
  static const Duration batchExecutionTimeout = Duration(seconds: 22);
  static const Duration probeHttpTimeout = Duration(milliseconds: 1500);
  static Future<void> _seriousPythonQueue = Future<void>.value();

  @visibleForTesting
  static Duration? debugSeriousPythonQueueTimeoutOverride;

  @visibleForTesting
  static Future<dynamic> runViaSeriousPythonForTest(
    String scriptPath,
    String jsonArg,
    String workingDir, {
    String action = 'invoke',
    String method = '',
  }) =>
      _runViaSeriousPython(
        scriptPath,
        jsonArg,
        workingDir,
        action: action,
        method: method,
      );

  static String _safeDecodeUri(String raw) {
    if (raw.isEmpty) return raw;
    try {
      return Uri.decodeFull(raw);
    } catch (_) {
      try {
        return Uri.decodeComponent(raw);
      } catch (_) {
        return raw;
      }
    }
  }

  /// 优先按物理路径存在性解析 Python 脚本，避免提前无条件解码破坏含字面 `%` 的文件名
  static String _resolveEffectivePyPath(String rawPyPath, {String? ruleFilesDirectory}) {
    final trimmed = rawPyPath.trim();
    if (trimmed.isEmpty) return '';
    final direct = EngineFileSystemBridge.resolveReadableHikerFile(
      trimmed,
      ruleFilesDirectory: ruleFilesDirectory,
    );
    if (direct != null && direct.existsSync()) return direct.path;

    final decoded = _safeDecodeUri(trimmed);
    if (decoded != trimmed) {
      final resolvedDecoded = EngineFileSystemBridge.resolveReadableHikerFile(
        decoded,
        ruleFilesDirectory: ruleFilesDirectory,
      );
      if (resolvedDecoded != null && resolvedDecoded.existsSync()) {
        return resolvedDecoded.path;
      }
      return direct?.path ?? resolvedDecoded?.path ?? decoded;
    }
    return direct?.path ?? trimmed;
  }

  static Map<String, dynamic> _preparePayload(
    Map<String, dynamic> payload, {
    String? ruleFilesDirectory,
  }) {
    final effectiveRoot =
        ruleFilesDirectory ?? EngineFileSystemBridge.persistentRootDirectory;
    final out = Map<String, dynamic>.from(payload);
    if (out.containsKey('pyPath') || (out['action'] ?? 'invoke') == 'invoke' || out['action'] == 'probe' || out['action'] == 'inspect') {
      out['pyPath'] = _resolveEffectivePyPath(
        out['pyPath']?.toString() ?? '',
        ruleFilesDirectory: effectiveRoot,
      );
    }
    if (out['tasks'] is List) {
      final resolvedTasks = <Map<String, dynamic>>[];
      for (final item in out['tasks'] as List) {
        if (item is Map) {
          final task = Map<String, dynamic>.from(item);
          final rawTaskPath = (task['path'] ?? task['pyPath'] ?? '').toString();
          if (rawTaskPath.isNotEmpty) {
            task['path'] = _resolveEffectivePyPath(
              rawTaskPath,
              ruleFilesDirectory: effectiveRoot,
            );
          }
          resolvedTasks.add(task);
        }
      }
      out['tasks'] = resolvedTasks;
    }
    if (!out.containsKey('extraLibPaths')) {
      out['extraLibPaths'] = PythonRuntimeLoader.discoverExtraLibDirs(filesDir: effectiveRoot);
    }
    return out;
  }

  static dynamic _decodeRpcJsonText(String jsonText, String action, String method) {
    final map = jsonDecode(jsonText);
    if (map is! Map) return null;
    if (map['code'] == '200' || map['code'] == 200) {
      return map['data'];
    }
    final errMsg = map['message']?.toString() ?? 'Python 爬虫执行失败';
    if (action == 'probe') {
      return {'ok': false, 'note': errMsg, 'ms': 0};
    }
    if (action == 'stat' || action == 'inspect' || action == 'batch') {
      return {'__err': errMsg};
    }
    return TvBoxSpiderAdapter.createErrorFallback(
      method: method,
      errorMessage: errMsg,
    );
  }

  /// 同步调度接口（专供非 Isolate 环境或 QuickJS 阻塞式 Native 桥接）
  static dynamic dispatchSync(
    Map<String, dynamic> payload, {
    String? ruleFilesDirectory,
  }) {
    final action = payload['action']?.toString() ?? 'invoke';
    if (action == 'load' || action == 'init') {
      return {'code': '200', 'message': 'success'};
    }
    final method = payload['method']?.toString() ?? 'homeContent';
    String? runnerError;
    try {
      if (!kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
        final effectiveRoot =
            ruleFilesDirectory ?? EngineFileSystemBridge.persistentRootDirectory;
        final runtimeDir = PythonRuntimeLoader.getOrInitRuntimeDirectorySync(
          baseFilesDir: effectiveRoot,
        );
        if (runtimeDir != null) {
          final entryPy = File(p.join(runtimeDir.path, 'pyspider_entry.py'));
          if (entryPy.existsSync()) {
            final runPayload = _preparePayload(
              payload,
              ruleFilesDirectory: effectiveRoot,
            );
            final tempFile = File(p.join(runtimeDir.path, 'tmp_rpc_${DateTime.now().microsecondsSinceEpoch}.json'));
            final resFile = File('${tempFile.path}.res.json');
            try {
              tempFile.writeAsStringSync(jsonEncode(runPayload));
              final candidates = PythonExecutableResolver.resolveOrderedCandidatesSync(runtimeDir: runtimeDir.path);
              final env = PythonExecutableResolver.cleanProcessEnv();
              for (final bin in candidates) {
                try {
                  final result = Process.runSync(
                    bin,
                    [entryPy.path, tempFile.path],
                    workingDirectory: runtimeDir.path,
                    runInShell: PythonExecutableResolver.shouldRunInShell(bin),
                    environment: env,
                  );
                  String? jsonText;
                  if (resFile.existsSync()) {
                    jsonText = resFile.readAsStringSync().trim();
                  } else if (result.exitCode == 0) {
                    final lines = result.stdout.toString().trim().split(RegExp(r'\r?\n'));
                    if (lines.isNotEmpty) jsonText = lines.last.trim();
                  }
                  if (jsonText != null && jsonText.isNotEmpty) {
                    final decoded = _decodeRpcJsonText(jsonText, action, method);
                    if (decoded != null || jsonText.contains('"data"')) {
                      return decoded;
                    }
                  }
                  runnerError = result.stderr.toString().trim();
                  debugPrint('[HikerPythonRunner] dispatchSync Process.runSync error: $runnerError');
                } catch (e) {
                  runnerError = e.toString();
                }
              }
            } finally {
              try { if (tempFile.existsSync()) tempFile.deleteSync(); } catch (_) {}
              try { if (resFile.existsSync()) resFile.deleteSync(); } catch (_) {}
            }
          }
        }
      }
    } catch (e) {
      debugPrint('[HikerPythonRunner] dispatchSync 异常: $e');
      runnerError = e.toString();
    }
    if (action == 'probe') {
      return {
        'ok': false,
        'note': (runnerError != null && runnerError.isNotEmpty) ? runnerError : '同步调度未命中就绪运行时',
        'ms': 0,
      };
    }
    return TvBoxSpiderAdapter.createErrorFallback(
      method: method,
      errorMessage: (runnerError != null && runnerError.isNotEmpty)
          ? runnerError
          : '同步调度未命中就绪运行时',
    );
  }

  /// 统一调度 RPC 爬虫请求入口
  static Future<dynamic> dispatch(
    Map<String, dynamic> payload, {
    String? engineUrl,
    String? ruleFilesDirectory,
  }) async {
    final action = payload['action']?.toString() ?? 'invoke';
    if (action == 'load' || action == 'init') {
      return {'code': '200', 'message': 'success'};
    }
    final method = payload['method']?.toString() ?? 'homeContent';
    final effectiveTimeout = action == 'batch' ? batchExecutionTimeout : executionTimeout;

    try {
      // 1. invoke 优先尝试本地 HTTP 引擎 (如 PC 18000 端口或自定义引擎)
      if (action == 'invoke') {
        final httpResult = await _tryDispatchHttp(payload, engineUrl: engineUrl);
        if (httpResult != null) return httpResult;
      }

      // 2. 本地 HTTP 未响应时，触发端侧嵌入式 Python 解释器调度 (带超时熔断)
      return await _dispatchEmbedded(
        payload,
        ruleFilesDirectory: ruleFilesDirectory,
      ).timeout(
        effectiveTimeout,
        onTimeout: () => TvBoxSpiderAdapter.createErrorFallback(
          method: method,
          errorMessage: 'Python 爬虫执行超时 (${effectiveTimeout.inSeconds}s 熔断保护)',
        ),
      );
    } catch (e) {
      debugPrint('[HikerPythonRunner] 执行异常: $e');
      return TvBoxSpiderAdapter.createErrorFallback(
        method: method,
        errorMessage: e.toString(),
      );
    }
  }

  /// 尝试向本地边缘服务或远程中继发起请求
  static Future<dynamic>? _tryDispatchHttp(
    Map<String, dynamic> payload, {
    String? engineUrl,
  }) async {
    final baseUrl = engineUrl?.trim().isNotEmpty == true
        ? engineUrl!.trim().replaceAll(RegExp(r'/+$'), '')
        : 'http://127.0.0.1:18000';

    HttpClient? client;
    try {
      client = HttpClient()..connectionTimeout = probeHttpTimeout;
      final uri = Uri.parse('$baseUrl/api/v1/pyspider/invoke');
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(payload));

      final response = await request.close().timeout(probeHttpTimeout);
      if (response.statusCode == HttpStatus.ok) {
        final body = await response.transform(utf8.decoder).join();
        final map = jsonDecode(body);
        if (map is Map && (map['code'] == '200' || map['code'] == 200)) {
          return map['data'];
        }
      }
    } catch (_) {
      // 本地服务未开机，静默平滑降级到嵌入式解释器
    } finally {
      client?.close(force: true);
    }
    return null;
  }

  /// 调度端侧嵌入式 Python 运行时
  static Future<dynamic> _dispatchEmbedded(
    Map<String, dynamic> payload, {
    String? ruleFilesDirectory,
  }) async {
    final runPayload = _preparePayload(
      payload,
      ruleFilesDirectory: ruleFilesDirectory,
    );
    final runtimePath = await PythonRuntimeLoader.getRuntimePath();
    final entryPy = File(p.join(runtimePath, 'pyspider_entry.py'));
    if (!await entryPy.exists()) {
      return await SkulptPythonFallbackRunner.invoke(runPayload);
    }
    final jsonArg = jsonEncode(runPayload);
    final action = runPayload['action']?.toString() ?? 'invoke';
    final method = runPayload['method']?.toString() ?? 'homeContent';

    // 桌面端 (Windows / macOS / Linux)：优先复用常驻 Python 守护进程（缓存 _spiders 实例与 localProxy 状态），不可用时自动回退单次进程
    if (!kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      if (action == 'invoke') {
        final daemonRes = await PythonDaemonClient.instance.tryInvoke(
          runPayload,
          ruleFilesDirectory: ruleFilesDirectory,
        );
        if (daemonRes.handled) return daemonRes.data;
      }
      return await _runViaCliProcess(
        entryPy.path,
        jsonArg,
        runtimePath,
        action: action,
        method: method,
      );
    }

    // 移动端 (Android/iOS) 走嵌入式 SeriousPython 运行时；iOS 受限环境失败时自动降级 Skulpt
    try {
      return await _runViaSeriousPython(entryPy.path, jsonArg, runtimePath, action: action, method: method);
    } catch (e) {
      if (Platform.isIOS) {
        debugPrint('[HikerPythonRunner] iOS 原生 Python 受阻，降级至 Skulpt: $e');
        return await SkulptPythonFallbackRunner.invoke(runPayload);
      }
      rethrow;
    }
  }

  /// 桌面端子进程安全执行 (彻底实现进程级内存隔离与 Visual C++ 断言崩溃屏障)
  static Future<dynamic> _runViaCliProcess(
    String scriptPath,
    String jsonArg,
    String workingDir, {
    required String action,
    required String method,
  }) async {
    final tempFile = File(p.join(workingDir, 'tmp_cli_${DateTime.now().microsecondsSinceEpoch}.json'));
    final resFile = File('${tempFile.path}.res.json');
    String? lastError;
    try {
      await tempFile.writeAsString(jsonArg, flush: true);
      final candidates = await PythonExecutableResolver.resolveOrderedCandidates(runtimeDir: workingDir);
      final env = PythonExecutableResolver.cleanProcessEnv();
      for (final bin in candidates) {
        try {
          final result = await Process.run(
            bin,
            [scriptPath, tempFile.path],
            workingDirectory: workingDir,
            runInShell: PythonExecutableResolver.shouldRunInShell(bin),
            environment: env,
          );
          if (await resFile.exists()) {
            final content = (await resFile.readAsString()).trim();
            final decoded = _decodeRpcJsonText(content, action, method);
            if (decoded != null || content.contains('"data"')) {
              return decoded;
            }
          }
          if (result.exitCode == 0) {
            final lines = result.stdout.toString().trim().split(RegExp(r'\r?\n'));
            final output = lines.isNotEmpty ? lines.last.trim() : '';
            if (output.isNotEmpty) {
              final decoded = _decodeRpcJsonText(output, action, method);
              if (decoded != null || output.contains('"data"')) {
                return decoded;
              }
            }
          } else {
            lastError = result.stderr.toString().trim();
            debugPrint('[HikerPythonRunner] CLI $bin failed (${result.exitCode}): $lastError');
          }
        } catch (e) {
          lastError = e.toString();
        }
      }
    } catch (e) {
      lastError = e.toString();
    } finally {
      try { if (await tempFile.exists()) await tempFile.delete(); } catch (_) {}
      try { if (await resFile.exists()) await resFile.delete(); } catch (_) {}
    }
    return TvBoxSpiderAdapter.createErrorFallback(
      method: method,
      errorMessage: (lastError != null && lastError.isNotEmpty)
          ? lastError
          : '本地 Python 引擎未就绪或未返回数据',
    );
  }

  /// 全平台 (含 iOS/Android) 嵌入式 SeriousPython 执行（串行排队防止 CPython 并发重入崩溃，附带队列防饥饿超时）
  static Future<dynamic> _runViaSeriousPython(
    String scriptPath,
    String jsonArg,
    String workingDir, {
    String action = 'invoke',
    String method = '',
  }) {
    final completer = Completer<dynamic>();
    final queueTimeout = debugSeriousPythonQueueTimeoutOverride ??
        ((action == 'batch' ? batchExecutionTimeout : executionTimeout) +
            const Duration(seconds: 2));
    _seriousPythonQueue = _seriousPythonQueue.then((_) async {
      try {
        final res = await _runViaSeriousPythonSerial(
          scriptPath,
          jsonArg,
          workingDir,
          action: action,
          method: method,
        ).timeout(
          queueTimeout,
          onTimeout: () => TvBoxSpiderAdapter.createErrorFallback(
            method: method,
            errorMessage: '嵌入式 Python 解释器队列等待超时 (${queueTimeout.inSeconds}s 强制释放)',
          ),
        );
        if (!completer.isCompleted) completer.complete(res);
      } catch (e) {
        if (!completer.isCompleted) {
          completer.complete(TvBoxSpiderAdapter.createErrorFallback(
            method: method,
            errorMessage: '嵌入式 Python 解释器执行失败: $e',
          ));
        }
      }
    });
    return completer.future;
  }

  static Future<dynamic> _runViaSeriousPythonSerial(
    String scriptPath,
    String jsonArg,
    String workingDir, {
    String action = 'invoke',
    String method = '',
  }) async {
    final tempFile = File(p.join(workingDir, 'tmp_sp_${DateTime.now().microsecondsSinceEpoch}.json'));
    final resFile = File('${tempFile.path}.res.json');
    String? lastError;
    try {
      await tempFile.writeAsString(jsonArg, flush: true);
      final bootstrapPy = MobilePersistentPython.buildBootstrapPy(
        scriptPath,
        tempFile.path,
        workingDir,
      );
      try {
        final rc = await MobilePersistentPython.runScriptWithFallback(
          scriptPath: scriptPath,
          workingDir: workingDir,
          bootstrapPy: bootstrapPy,
        );
        if (rc != 0 && !await resFile.exists()) {
          lastError = 'Python 脚本执行返回非零退出码 ($rc)';
        }
      } catch (e) {
        lastError = e.toString().replaceFirst('Exception: ', '').trim();
        debugPrint('[HikerPythonRunner] SeriousPython.runProgram call note: $e');
      }

      if (await resFile.exists()) {
        final content = (await resFile.readAsString()).trim();
        final decoded = _decodeRpcJsonText(content, action, method);
        if (decoded != null || content.contains('"data"')) {
          return decoded;
        }
      }
    } catch (e) {
      lastError = e.toString().replaceFirst('Exception: ', '').trim();
      debugPrint('[HikerPythonRunner] SeriousPython 执行失败: $e');
    } finally {
      try { if (await tempFile.exists()) await tempFile.delete(); } catch (_) {}
      try { if (await resFile.exists()) await resFile.delete(); } catch (_) {}
    }
    return TvBoxSpiderAdapter.createErrorFallback(
      method: method,
      errorMessage: (lastError != null && lastError.isNotEmpty)
          ? '嵌入式 Python 解释器执行失败: $lastError'
          : '嵌入式 Python 解释器未能生成结果',
    );
  }
}
