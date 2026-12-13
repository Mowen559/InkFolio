import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import 'netdisk_account_store.dart';
import 'netdisk_share_resolver.dart';
import 'neutral_worker_runtime_bridge.dart';

/// 跨平台纯中立 JS 模块求值沙箱（Android/PC 使用 QuickJS，iOS/macOS 使用 JavaScriptCore）
/// 仅执行 DSL 传入的脚本与方法名，零内置任何第三方站点或协议逻辑。
class NeutralJsEvalBridge {
  NeutralJsEvalBridge._();

  static JavascriptRuntime? _runtime;

  static JavascriptRuntime _ensureRuntime(Dio dio) {
    if (_runtime != null) return _runtime!;
    final rt = getJavascriptRuntime();
    rt.onMessage('httpReq', (dynamic args) async {
      final req = args is Map ? args : (args is String ? jsonDecode(args) : const {});
      final url = '${req['url'] ?? ''}'.trim();
      if (url.isEmpty) return jsonEncode({'content': '', 'headers': {}});
      final method = '${req['method'] ?? 'GET'}'.toUpperCase();
      final headers = req['headers'] is Map ? Map<String, dynamic>.from(req['headers'] as Map) : <String, dynamic>{};
      final resp = await dio.request<String>(
        url,
        data: req['data'],
        options: Options(
          method: method,
          headers: headers,
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
        ),
      );
      return jsonEncode({
        'content': resp.data ?? '',
        'code': resp.statusCode ?? 200,
        'headers': resp.headers.map,
      });
    });

    rt.evaluate('''
      var globalThis = typeof globalThis !== 'undefined' ? globalThis : this;
      var __dcJsModules = {};
      var __dcJsModuleExts = {};
      function req(url, opt) {
        return sendMessage('httpReq', JSON.stringify(Object.assign({ url: url }, opt || {})));
      }
    ''');
    _runtime = rt;
    return rt;
  }

  static Future<dynamic> execute(Map<String, dynamic> step, Dio dio) async {
    final action = '${step['action'] ?? 'invoke'}'.trim();
    if (action == 'checkSupport') {
      return {
        'supported': true,
        'platform': kIsWeb ? 'web' : Platform.operatingSystem,
        'engine': (!kIsWeb && (Platform.isIOS || Platform.isMacOS)) ? 'JavaScriptCore' : 'QuickJS',
      };
    }
    if (action == 'dispose') {
      dispose();
      return const {'disposed': true};
    }
    final sourceId = '${step['sourceId'] ?? ''}'.trim();
    final codeOrUrl = '${step['code'] ?? step['url'] ?? step['path'] ?? ''}'.trim();
    final initMethod = '${step['initMethod'] ?? 'init'}'.trim();
    final method = '${step['method'] ?? ''}'.trim();
    final rawExt = '${step['ext'] ?? ''}'.trim();
    final args = step['args'] is List ? step['args'] as List : const [];
    final playTarget = '${step['url'] ?? (args.length > 1 ? args[1] : '')}'.trim();
    final detected = playTarget.isEmpty ? null : NetdiskShareResolver.detectProvider(playTarget);
    final baseHint = [
      step['sourceTitle'],
      step['title'],
      sourceId,
      playTarget,
      detected,
    ].where((v) => v != null && '$v'.trim().isNotEmpty).join(' ');
    final ext = await NetdiskAccountStore.buildMergedTvboxExtend(rawExt, providerHint: baseHint);
    final exportExpr = '${step['exportExpr'] ?? ''}'.trim();
    if (codeOrUrl.isEmpty || method.isEmpty) return const <String, dynamic>{};

    final code = await _loadCode(dio, codeOrUrl);
    if (code.trim().isEmpty) return const <String, dynamic>{};
    final rt = _ensureRuntime(dio);
    final modKey = jsonEncode(sourceId.isNotEmpty ? sourceId : '${codeOrUrl.hashCode}');
    final safeCode = jsonEncode(code);
    final safeInit = jsonEncode(initMethod);
    final safeMethod = jsonEncode(method);
    final safeArgs = jsonEncode(args);
    final resolveExpr = exportExpr.isNotEmpty
        ? exportExpr
        : '(module.exports && module.exports.default ? module.exports.default : module.exports)';

    Future<dynamic> invokeWithExt(String effectiveExt) async {
      final safeExt = jsonEncode(effectiveExt);
      final res = await rt.evaluateAsync('''
        (async function() {
          if (!__dcJsModules[$modKey]) {
            var exports = {};
            var module = { exports: exports };
            var fn = new Function('module', 'exports', 'req', $safeCode + '\\nreturn ' + $resolveExpr + ';');
            var inst = fn(module, exports, req);
            if (inst && $safeInit && typeof inst[$safeInit] === 'function') {
              await inst[$safeInit]($safeExt);
            }
            __dcJsModules[$modKey] = inst || globalThis;
            __dcJsModuleExts[$modKey] = $safeExt;
          } else if (__dcJsModuleExts[$modKey] !== $safeExt) {
            var existing = __dcJsModules[$modKey];
            if (existing && $safeInit && typeof existing[$safeInit] === 'function') {
              await existing[$safeInit]($safeExt);
            }
            __dcJsModuleExts[$modKey] = $safeExt;
          }
          var target = __dcJsModules[$modKey];
          var m = target && target[$safeMethod];
          if (typeof m !== 'function') return null;
          var out = await m.apply(target, $safeArgs);
          return typeof out === 'string' ? out : JSON.stringify(out === undefined ? null : out);
        })()
      ''');
      final raw = res.stringResult.trim();
      if (raw.isEmpty || raw == 'null' || raw == 'undefined') return null;
      try {
        return jsonDecode(raw);
      } catch (_) {
        return raw;
      }
    }

    final firstResult = await invokeWithExt(ext);
    final authProvider = NetdiskAccountStore.providerFromAuthDiagnostic(
      NeutralWorkerRuntimeBridge.diagnosticText(firstResult),
    );
    if (authProvider == null) return firstResult;
    final retryExt = await NetdiskAccountStore.buildMergedTvboxExtend(
      rawExt,
      providerHint: '$baseHint $authProvider'.trim(),
    );
    if (retryExt == ext) return firstResult;
    return invokeWithExt(retryExt);
  }

  static Future<String> _loadCode(Dio dio, String codeOrUrl) async {
    if (codeOrUrl.startsWith('http://') || codeOrUrl.startsWith('https://')) {
      final resp = await dio.get<String>(
        codeOrUrl,
        options: Options(responseType: ResponseType.plain, validateStatus: (_) => true),
      );
      return resp.data ?? '';
    }
    if (!kIsWeb) {
      final f = File(codeOrUrl);
      if (await f.exists()) return f.readAsString();
    }
    return codeOrUrl;
  }

  static void dispose() {
    _runtime?.dispose();
    _runtime = null;
  }
}
