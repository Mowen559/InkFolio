import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:serious_python/serious_python.dart';
import '../bridge/engine_filesystem_bridge.dart';
import 'python_runtime_loader.dart';
import 'tvbox_spider_adapter.dart';

/// 跨平台 Python 爬虫调度器与执行引擎
///
/// 遵循极简单一职责原则，管理端侧 Python 解释器生命周期，
/// 提供本地服务优先探测、嵌入式运行时调度与 10 秒超时熔断防护。
class HikerPythonRunner {
  HikerPythonRunner._();

  static const Duration executionTimeout = Duration(seconds: 10);
  static const Duration probeHttpTimeout = Duration(milliseconds: 1500);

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
  static String _resolveEffectivePyPath(String rawPyPath) {
    final trimmed = rawPyPath.trim();
    if (trimmed.isEmpty) return '';
    final direct = EngineFileSystemBridge.resolveReadableHikerFile(trimmed);
    if (direct != null && direct.existsSync()) return direct.path;

    final decoded = _safeDecodeUri(trimmed);
    if (decoded != trimmed) {
      final resolvedDecoded = EngineFileSystemBridge.resolveReadableHikerFile(decoded);
      if (resolvedDecoded != null && resolvedDecoded.existsSync()) {
        return resolvedDecoded.path;
      }
      return direct?.path ?? resolvedDecoded?.path ?? decoded;
    }
    return direct?.path ?? trimmed;
  }

  /// 同步调度接口（专供非 Isolate 环境或 QuickJS 阻塞式 Native 桥接）
  static dynamic dispatchSync(Map<String, dynamic> payload) {
    final action = payload['action']?.toString() ?? 'invoke';
    if (action == 'load' || action == 'init') {
      return {'code': '200', 'message': 'success'};
    }
    final method = payload['method']?.toString() ?? 'homeContent';
    String? runnerError;
    try {
      if (!kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
        final runtimeDir = PythonRuntimeLoader.getCachedRuntimeDirectory();
        if (runtimeDir != null) {
          final entryPy = File(p.join(runtimeDir.path, 'pyspider_entry.py'));
          if (entryPy.existsSync()) {
            final effectivePath = _resolveEffectivePyPath(payload['pyPath']?.toString() ?? '');
            final runPayload = Map<String, dynamic>.from(payload);
            runPayload['pyPath'] = effectivePath;

            final tempFile = File(p.join(runtimeDir.path, 'tmp_rpc_${DateTime.now().microsecondsSinceEpoch}.json'));
            final resFile = File('${tempFile.path}.res.json');
            try {
              tempFile.writeAsStringSync(jsonEncode(runPayload));
              final candidates = ['python', 'python3', 'py'];
              for (final bin in candidates) {
                try {
                  final result = Process.runSync(
                    bin,
                    [entryPy.path, tempFile.path],
                    workingDirectory: runtimeDir.path,
                    runInShell: Platform.isWindows,
                    environment: {
                      'PYTHONPATH': '',
                      'PYTHONHOME': '',
                    },
                  );
                  String? jsonText;
                  if (resFile.existsSync()) {
                    jsonText = resFile.readAsStringSync().trim();
                  } else if (result.exitCode == 0) {
                    jsonText = result.stdout.toString().trim();
                  }
                  if (jsonText != null && jsonText.isNotEmpty) {
                    final map = jsonDecode(jsonText);
                    if (map is Map) {
                      if (map['code'] == '200' || map['code'] == 200) {
                        return map['data'];
                      }
                      return TvBoxSpiderAdapter.createErrorFallback(
                        method: method,
                        errorMessage: map['message']?.toString() ?? 'Python 爬虫执行失败',
                      );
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
  }) async {
    final action = payload['action']?.toString() ?? 'invoke';
    if (action == 'load' || action == 'init') {
      return {'code': '200', 'message': 'success'};
    }
    final method = payload['method']?.toString() ?? 'homeContent';

    try {
      // 1. 优先尝试本地 HTTP 引擎 (如 PC 18000 端口或自定义引擎)
      final httpResult = await _tryDispatchHttp(payload, engineUrl: engineUrl);
      if (httpResult != null) return httpResult;

      // 2. 本地 HTTP 未响应时，触发端侧嵌入式 Python 解释器调度 (带 10s 熔断)
      return await _dispatchEmbedded(payload).timeout(
        executionTimeout,
        onTimeout: () => TvBoxSpiderAdapter.createErrorFallback(
          method: method,
          errorMessage: 'Python 爬虫执行超时 (10s 熔断保护)',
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

    try {
      final client = HttpClient()..connectionTimeout = probeHttpTimeout;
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
    }
    return null;
  }

  /// 调度端侧嵌入式 Python 运行时
  static Future<dynamic> _dispatchEmbedded(Map<String, dynamic> payload) async {
    final runtimePath = await PythonRuntimeLoader.getRuntimePath();
    final entryPy = File(p.join(runtimePath, 'pyspider_entry.py'));
    if (!await entryPy.exists()) {
      return TvBoxSpiderAdapter.createErrorFallback(
        method: payload['method']?.toString() ?? '',
        errorMessage: 'Python 运行时环境未就绪',
      );
    }

    // 转换虚拟路径为绝对路径（优先保留物理存在的含 % 路径）
    final effectivePath = _resolveEffectivePyPath(payload['pyPath']?.toString() ?? '');
    final runPayload = Map<String, dynamic>.from(payload);
    runPayload['pyPath'] = effectivePath;

    final jsonArg = jsonEncode(runPayload);

    // 桌面端 (Windows / macOS / Linux) 采用独立子进程硬隔离，严禁调用 SeriousPython 动态库，彻底杜绝 CPython 内部断言弹窗与闪退
    if (!kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux)) {
      final method = payload['method']?.toString() ?? 'homeContent';
      return await _runViaCliProcess(entryPy.path, jsonArg, runtimePath, method: method);
    }

    // 移动端 (Android/iOS) 走嵌入式 SeriousPython 运行时
    return await _runViaSeriousPython(entryPy.path, jsonArg, runtimePath);
  }

  /// 桌面端子进程安全执行 (彻底实现进程级内存隔离与 Visual C++ 断言崩溃屏障)
  static Future<dynamic> _runViaCliProcess(
    String scriptPath,
    String jsonArg,
    String workingDir, {
    required String method,
  }) async {
    final tempFile = File(p.join(workingDir, 'tmp_cli_${DateTime.now().microsecondsSinceEpoch}.json'));
    final resFile = File('${tempFile.path}.res.json');
    String? lastError;
    try {
      await tempFile.writeAsString(jsonArg, flush: true);
      final candidates = ['python', 'python3', 'py'];
      for (final bin in candidates) {
        try {
          final result = await Process.run(
            bin,
            [scriptPath, tempFile.path],
            workingDirectory: workingDir,
            runInShell: Platform.isWindows,
            environment: {
              'PYTHONPATH': '',
              'PYTHONHOME': '',
            },
          );
          if (await resFile.exists()) {
            final content = (await resFile.readAsString()).trim();
            final map = jsonDecode(content);
            if (map is Map) {
              if (map['code'] == '200' || map['code'] == 200) {
                return map['data'];
              } else {
                return TvBoxSpiderAdapter.createErrorFallback(
                  method: method,
                  errorMessage: map['message']?.toString() ?? 'Python 爬虫执行失败',
                );
              }
            }
          }
          if (result.exitCode == 0) {
            final output = result.stdout.toString().trim();
            final map = jsonDecode(output);
            if (map is Map) {
              if (map['code'] == '200' || map['code'] == 200) {
                return map['data'];
              } else {
                return TvBoxSpiderAdapter.createErrorFallback(
                  method: method,
                  errorMessage: map['message']?.toString() ?? 'Python 爬虫执行失败',
                );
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

  /// 全平台 (含 iOS/Android) 嵌入式 SeriousPython 执行
  static Future<dynamic> _runViaSeriousPython(
    String scriptPath,
    String jsonArg,
    String workingDir,
  ) async {
    final tempFile = File(p.join(workingDir, 'tmp_sp_${DateTime.now().microsecondsSinceEpoch}.json'));
    final resFile = File('${tempFile.path}.res.json');
    try {
      await tempFile.writeAsString(jsonArg, flush: true);
      final normalizedScript = scriptPath.replaceAll(r'\', '/');
      final normalizedArg = tempFile.path.replaceAll(r'\', '/');
      final bootstrapPy = 'import sys; sys.argv = ["$normalizedScript", "$normalizedArg"]; globals()["__file__"] = "$normalizedScript"; exec(open("$normalizedScript", encoding="utf-8").read(), globals())';
      try {
        await SeriousPython.runProgram(
          scriptPath,
          script: bootstrapPy,
          sync: true,
        );
      } catch (e) {
        debugPrint('[HikerPythonRunner] SeriousPython.runProgram call note: $e');
      }

      if (await resFile.exists()) {
        final content = (await resFile.readAsString()).trim();
        final map = jsonDecode(content);
        if (map is Map && (map['code'] == '200' || map['code'] == 200)) {
          return map['data'];
        }
      }
    } catch (e) {
      debugPrint('[HikerPythonRunner] SeriousPython 执行失败: $e');
    } finally {
      try { if (await tempFile.exists()) await tempFile.delete(); } catch (_) {}
      try { if (await resFile.exists()) await resFile.delete(); } catch (_) {}
    }
    return TvBoxSpiderAdapter.createErrorFallback(
      method: '',
      errorMessage: '嵌入式 Python 解释器未能生成结果',
    );
  }
}
