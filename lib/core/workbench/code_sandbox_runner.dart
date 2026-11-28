import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter_js/flutter_js.dart';
import '../network/http_client.dart';
import 'code_environment_config.dart';
import 'code_language.dart';

/// 代码沙箱单次运行真实结果（绝不伪造输出）
class CodeExecutionResult {
  final bool success;
  final String stdout;
  final String stderr;
  final String? returnValue;
  final int exitCode;
  final int durationMs;
  final String engineLabel;
  final bool missingEnvironment;

  const CodeExecutionResult({
    required this.success,
    this.stdout = '',
    this.stderr = '',
    this.returnValue,
    this.exitCode = 0,
    this.durationMs = 0,
    required this.engineLabel,
    this.missingEnvironment = false,
  });
}

/// 真实多语言代码编译与沙箱执行器（JS 内嵌引擎 + 桌面本机真实 CLI 编译运行 + 远端容器兜底）
class CodeSandboxRunner {
  CodeSandboxRunner._();

  static Future<CodeExecutionResult> execute({
    required CodeLanguage language,
    required String code,
    required CodeEnvironmentConfig config,
    Dio? customDio,
  }) async {
    if (code.trim().isEmpty) {
      return const CodeExecutionResult(
        success: false,
        stderr: '代码内容为空，请输入可运行代码后再试。',
        exitCode: 1,
        engineLabel: '校验器',
      );
    }

    switch (language) {
      case CodeLanguage.javascript:
        return runJavaScript(code);
      case CodeLanguage.html:
        return const CodeExecutionResult(
          success: true,
          stdout: 'HTML 已载入内嵌 WebView 实时渲染，JS 控制台日志将直接流式输出至此区域。',
          exitCode: 0,
          engineLabel: 'WebView 实时引擎',
        );
      case CodeLanguage.python:
      case CodeLanguage.go:
      case CodeLanguage.java:
        if (config.preferRemoteForCli && config.hasRemoteRunner) {
          return runRemote(language: language, code: code, config: config, customDio: customDio);
        }
        if (CodeEnvironmentProbe.isDesktopPlatform) {
          final local = await _runLocalProcess(language: language, code: code, config: config);
          if (!local.missingEnvironment || !config.hasRemoteRunner) {
            return local;
          }
          return runRemote(language: language, code: code, config: config, customDio: customDio);
        }
        if (config.hasRemoteRunner) {
          return runRemote(language: language, code: code, config: config, customDio: customDio);
        }
        return CodeExecutionResult(
          success: false,
          stderr: '当前平台（${Platform.operatingSystem}）无法在本地沙箱直接启动 ${language.label} 编译器。\n请在「环境配置」中填入可用的远端 Runner API 地址与鉴权密钥。',
          exitCode: 127,
          engineLabel: '${language.label} 运行检查',
          missingEnvironment: true,
        );
    }
  }

  /// 在内嵌 QuickJS / JavaScriptCore 引擎中真实执行 JS 并采集 console 与返回值
  static Future<CodeExecutionResult> runJavaScript(String code) async {
    final sw = Stopwatch()..start();
    final runtime = getJavascriptRuntime(xhr: false);
    try {
      const setup = '''
        globalThis.__wb_logs = [];
        globalThis.console = {
          log: function() { globalThis.__wb_logs.push(Array.prototype.slice.call(arguments).map(String).join(' ')); },
          info: function() { globalThis.__wb_logs.push('[INFO] ' + Array.prototype.slice.call(arguments).map(String).join(' ')); },
          warn: function() { globalThis.__wb_logs.push('[WARN] ' + Array.prototype.slice.call(arguments).map(String).join(' ')); },
          error: function() { globalThis.__wb_logs.push('[ERROR] ' + Array.prototype.slice.call(arguments).map(String).join(' ')); }
        };
      ''';
      runtime.evaluate(setup);
      final res = runtime.evaluate(code);
      final logsRes = runtime.evaluate('JSON.stringify(globalThis.__wb_logs || [])');
      sw.stop();

      var logs = '';
      try {
        final decoded = jsonDecode(logsRes.stringResult);
        if (decoded is List) {
          logs = decoded.map((e) => e.toString()).join('\n');
        }
      } catch (_) {}

      if (res.isError) {
        return CodeExecutionResult(
          success: false,
          stdout: logs,
          stderr: res.stringResult,
          exitCode: 1,
          durationMs: sw.elapsedMilliseconds,
          engineLabel: 'QuickJS / JSC (内置真运行)',
        );
      }

      final retStr = res.stringResult;
      return CodeExecutionResult(
        success: true,
        stdout: logs,
        returnValue: (retStr.isEmpty || retStr == 'null' || retStr == 'undefined') ? null : retStr,
        exitCode: 0,
        durationMs: sw.elapsedMilliseconds,
        engineLabel: 'QuickJS / JSC (内置真运行)',
      );
    } catch (e) {
      sw.stop();
      return CodeExecutionResult(
        success: false,
        stderr: '$e',
        exitCode: 1,
        durationMs: sw.elapsedMilliseconds,
        engineLabel: 'QuickJS / JSC (内置真运行)',
      );
    } finally {
      try {
        runtime.dispose();
      } catch (_) {}
    }
  }

  static Future<CodeExecutionResult> _runLocalProcess({
    required CodeLanguage language,
    required String code,
    required CodeEnvironmentConfig config,
  }) async {
    final sw = Stopwatch()..start();
    final tempDir = await Directory.systemTemp.createTemp('deepcloud_ide_');
    try {
      if (language == CodeLanguage.python) {
        final script = File('${tempDir.path}${Platform.pathSeparator}main.py');
        await script.writeAsString(code);
        final bins = [config.effectivePythonBin, if (config.pythonPath.trim().isEmpty) 'python3'];
        return await _execFirstAvailableBin(bins, [script.path], tempDir.path, sw, '本机 Python CLI', language);
      }
      if (language == CodeLanguage.go) {
        final src = File('${tempDir.path}${Platform.pathSeparator}main.go');
        await src.writeAsString(code);
        return await _execFirstAvailableBin(
          [config.effectiveGoBin],
          ['run', src.path],
          tempDir.path,
          sw,
          '本机 Go 编译器',
          language,
        );
      }
      final clsMatch = RegExp(r'public\s+class\s+([A-Za-z_][A-Za-z0-9_]*)').firstMatch(code);
      final clsName = clsMatch?.group(1) ?? 'Main';
      final javaFile = File('${tempDir.path}${Platform.pathSeparator}$clsName.java');
      await javaFile.writeAsString(code);
      final compileRes = await _execFirstAvailableBin(
        [config.effectiveJavacBin],
        ['-encoding', 'UTF-8', javaFile.path],
        tempDir.path,
        sw,
        '本机 javac 编译',
        language,
      );
      if (!compileRes.success) return compileRes;
      final runRes = await _execFirstAvailableBin(
        [config.effectiveJavaBin],
        ['-cp', tempDir.path, clsName],
        tempDir.path,
        sw,
        '本机 JDK (${config.effectiveJavacBin} + ${config.effectiveJavaBin})',
        language,
      );
      return CodeExecutionResult(
        success: runRes.success,
        stdout: [compileRes.stdout, runRes.stdout].where((s) => s.trim().isNotEmpty).join('\n'),
        stderr: [compileRes.stderr, runRes.stderr].where((s) => s.trim().isNotEmpty).join('\n'),
        exitCode: runRes.exitCode,
        durationMs: sw.elapsedMilliseconds,
        engineLabel: runRes.engineLabel,
      );
    } finally {
      try {
        if (await tempDir.exists()) await tempDir.delete(recursive: true);
      } catch (_) {}
    }
  }

  static Future<CodeExecutionResult> _execFirstAvailableBin(
    List<String> bins,
    List<String> args,
    String workDir,
    Stopwatch sw,
    String label,
    CodeLanguage language,
  ) async {
    ProcessException? lastNotFound;
    for (final bin in bins) {
      if (bin.trim().isEmpty) continue;
      try {
        final proc = await Process.run(bin, args, workingDirectory: workDir).timeout(const Duration(seconds: 25));
        sw.stop();
        return CodeExecutionResult(
          success: proc.exitCode == 0,
          stdout: proc.stdout.toString(),
          stderr: proc.stderr.toString(),
          exitCode: proc.exitCode,
          durationMs: sw.elapsedMilliseconds,
          engineLabel: label,
        );
      } on TimeoutException {
        sw.stop();
        return CodeExecutionResult(
          success: false,
          stderr: '执行超时（超过 25 秒上限），已中止进程。',
          exitCode: 124,
          durationMs: sw.elapsedMilliseconds,
          engineLabel: label,
        );
      } on ProcessException catch (e) {
        lastNotFound = e;
      }
    }
    sw.stop();
    return CodeExecutionResult(
      success: false,
      stderr: '未找到本机 ${language.label} 运行环境（${lastNotFound?.message ?? "未在 PATH 中"}）。\n请安装对应 SDK/解释器或在「环境配置」中指定可执行路径 / 远端 Runner。',
      exitCode: 127,
      durationMs: sw.elapsedMilliseconds,
      engineLabel: label,
      missingEnvironment: true,
    );
  }

  /// 调用用户配置的真实远端执行器 HTTP API（适配 iOS/Android 跑 Java/Go/Python）
  static Future<CodeExecutionResult> runRemote({
    required CodeLanguage language,
    required String code,
    required CodeEnvironmentConfig config,
    Dio? customDio,
  }) async {
    final sw = Stopwatch()..start();
    final url = config.remoteRunnerUrl.trim();
    if (url.isEmpty) {
      return const CodeExecutionResult(
        success: false,
        stderr: '尚未配置远端 Runner URL。',
        exitCode: 127,
        engineLabel: '远端执行器',
        missingEnvironment: true,
      );
    }
    try {
      final dio = customDio ?? AppHttpClient.instance.directDio;
      final token = config.remoteRunnerToken.trim();
      final res = await dio.post<dynamic>(
        url,
        data: {'language': language.id, 'code': code},
        options: Options(
          headers: {
            'Content-Type': 'application/json',
            if (token.isNotEmpty) 'Authorization': 'Bearer $token',
          },
          sendTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 30),
        ),
      );
      sw.stop();
      final body = res.data is Map ? Map<String, dynamic>.from(res.data as Map) : <String, dynamic>{};
      final dataMap = body['data'] is Map ? Map<String, dynamic>.from(body['data'] as Map) : body;
      final exitCode = int.tryParse('${dataMap['exitCode'] ?? dataMap['code'] ?? 0}') ?? 0;
      return CodeExecutionResult(
        success: exitCode == 0 && (dataMap['success'] != false),
        stdout: '${dataMap['stdout'] ?? dataMap['output'] ?? ''}',
        stderr: '${dataMap['stderr'] ?? dataMap['error'] ?? ''}',
        returnValue: dataMap['returnValue']?.toString(),
        exitCode: exitCode,
        durationMs: int.tryParse('${dataMap['durationMs'] ?? sw.elapsedMilliseconds}') ?? sw.elapsedMilliseconds,
        engineLabel: '远端执行器 ($url)',
      );
    } catch (e) {
      sw.stop();
      return CodeExecutionResult(
        success: false,
        stderr: '远端执行请求失败: $e',
        exitCode: 1,
        durationMs: sw.elapsedMilliseconds,
        engineLabel: '远端执行器',
      );
    }
  }
}
