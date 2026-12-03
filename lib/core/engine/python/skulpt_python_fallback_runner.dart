import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';
import '../hiker_http_executor.dart';
import '../js_engine/js_engine_runtime_factory.dart';
import 'tvbox_spider_adapter.dart';

/// Skulpt 纯 JS Python 兜底执行器
///
/// 专职在 iOS App Store 受限沙箱或缺少原生嵌入式 Python 运行时时，
/// 懒加载 Skulpt 解释器执行纯 Python 爬虫脚本，并将 `requests` 桥接至宿主 HTTP 通道。
class SkulptPythonFallbackRunner {
  SkulptPythonFallbackRunner._();

  static final RegExp _unsupportedNativeExtRe = RegExp(
    r'''(?:^|\n)\s*(?:import|from)\s+(lxml|Crypto|Cryptodome|pycryptodome|ctypes|subprocess|sqlite3|socket|multiprocessing)\b''',
  );

  static String? _cachedBundle;

  @visibleForTesting
  static Future<String> Function(String assetPath)? debugAssetLoaderOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(Map<String, dynamic> req)? debugHttpHandlerOverride;

  /// 检测脚本是否包含 Skulpt 不支持的原生 C 扩展依赖
  static String? detectUnsupportedExtension(String source) {
    final m = _unsupportedNativeExtRe.firstMatch(source);
    return m?.group(1);
  }

  static Future<String> _loadAsset(String assetPath) async {
    if (debugAssetLoaderOverride != null) {
      return debugAssetLoaderOverride!(assetPath);
    }
    return rootBundle.loadString(assetPath);
  }

  static Future<String> _ensureSkulptBundle() async {
    if (_cachedBundle != null) return _cachedBundle!;
    final core = await _loadAsset('assets/shims/skulpt/skulpt.min.js');
    final stdlib = await _loadAsset('assets/shims/skulpt/skulpt-stdlib.js');
    final shims = await _loadAsset('assets/shims/skulpt/spider_shims.js');
    _cachedBundle = '$core\n;$stdlib\n;$shims';
    return _cachedBundle!;
  }

  /// 通过 Skulpt 运行指定 `.py` 爬虫文件或源码
  static Future<dynamic> invoke(
    Map<String, dynamic> payload, {
    String? sourceOverride,
  }) async {
    final method = payload['method']?.toString() ?? 'homeContent';
    final pyPath = payload['pyPath']?.toString() ?? '';
    final extend = payload['extend']?.toString() ?? '';
    final params = payload['params'] is List ? payload['params'] as List : const <dynamic>[];

    String source = sourceOverride ?? '';
    if (source.isEmpty && pyPath.isNotEmpty) {
      final file = File(pyPath);
      if (await file.exists()) {
        source = await file.readAsString();
      }
    }
    if (source.trim().isEmpty) {
      return TvBoxSpiderAdapter.createErrorFallback(
        method: method,
        errorMessage: 'Python 脚本文件不存在或内容为空',
      );
    }

    final unsupported = detectUnsupportedExtension(source);
    if (unsupported != null) {
      return TvBoxSpiderAdapter.createErrorFallback(
        method: method,
        errorMessage: '当前处于轻量纯 JS Python 兜底模式，不支持原生 C 扩展模块: $unsupported',
      );
    }

    JavascriptRuntime? runtime;
    try {
      final bundle = await _ensureSkulptBundle();
      runtime = (Platform.isWindows || Platform.isLinux)
          ? (QuickJsRuntime2(stackSize: 1024 * 1024)..enableHandlePromises())
          : JsEngineRuntimeFactory.createSafeJsRuntime();
      final doneCompleter = Completer<String>();
      var reqSeq = 0;

      runtime.onMessage('skulptHttpAsync', (dynamic args) {
        final raw = args is List && args.isNotEmpty ? args.first : args;
        final msg = raw is String ? jsonDecode(raw) as Map<String, dynamic> : Map<String, dynamic>.from(raw as Map);
        final reqId = msg['id']?.toString() ?? '';
        final req = msg['req'] is String
            ? jsonDecode(msg['req'] as String) as Map<String, dynamic>
            : Map<String, dynamic>.from(msg['req'] as Map);

        Future<String> execHttp() async {
          if (debugHttpHandlerOverride != null) {
            return jsonEncode(await debugHttpHandlerOverride!(req));
          }
          final url = req['url']?.toString() ?? '';
          final reqMethod = req['method']?.toString() ?? 'GET';
          final opts = req['options'] is Map ? Map<String, dynamic>.from(req['options'] as Map) : <String, dynamic>{};
          final headers = opts['headers'] is Map ? Map<String, dynamic>.from(opts['headers'] as Map) : <String, dynamic>{};
          return HikerHttpExecutor.instance.executeFetch(
            rawUrl: url,
            method: reqMethod,
            headers: headers,
            body: opts['data'] ?? (opts['json'] != null ? jsonEncode(opts['json']) : null),
            withStatusCode: true,
          );
        }

        execHttp().then((replyJson) {
          if (!doneCompleter.isCompleted) {
            runtime?.evaluate('globalThis.__skulptResolveHttp(${jsonEncode(reqId)}, ${jsonEncode(replyJson)});');
          }
        }).catchError((Object e) {
          if (!doneCompleter.isCompleted) {
            final fallback = jsonEncode({'statusCode': 0, 'body': '', 'headers': {}, 'error': e.toString()});
            runtime?.evaluate('globalThis.__skulptResolveHttp(${jsonEncode(reqId)}, ${jsonEncode(fallback)});');
          }
        });
        return (++reqSeq).toString();
      });

      runtime.onMessage('skulptDone', (dynamic args) {
        final raw = args is List && args.isNotEmpty ? args.first : args;
        if (!doneCompleter.isCompleted) {
          doneCompleter.complete(raw?.toString() ?? '{}');
        }
        return 'ok';
      });

      final bootstrap = '''
$bundle
globalThis.__skulptPendingHttp = new Map();
globalThis.__skulptReqId = 0;
globalThis.__skulptResolveHttp = function(id, replyJson) {
  var cb = globalThis.__skulptPendingHttp.get(id);
  if (cb) {
    globalThis.__skulptPendingHttp.delete(id);
    cb(replyJson);
  }
};
globalThis.__skulptHostHttpAsync = function(reqJson) {
  return new Promise(function(resolve) {
    var id = String(++globalThis.__skulptReqId);
    globalThis.__skulptPendingHttp.set(id, resolve);
    sendMessage('skulptHttpAsync', JSON.stringify([{ id: id, req: reqJson }]));
  });
};
''';
      final bootRes = runtime.evaluate(bootstrap);
      if (bootRes.isError) {
        return TvBoxSpiderAdapter.createErrorFallback(
          method: method,
          errorMessage: 'Skulpt 初始化失败: ${bootRes.stringResult}',
        );
      }
      final callJs = '''
__skulptRunSpider(${jsonEncode(source)}, ${jsonEncode(method)}, ${jsonEncode(jsonEncode(params))}, ${jsonEncode(extend)})
  .then(function(res) { sendMessage('skulptDone', JSON.stringify([JSON.stringify({ ok: true, data: res })])); })
  .catch(function(err) { sendMessage('skulptDone', JSON.stringify([JSON.stringify({ ok: false, error: String(err && err.message || err) })])); });
''';
      runtime.evaluate(callJs);
      final pump = Timer.periodic(const Duration(milliseconds: 5), (_) {
        try {
          runtime?.executePendingJob();
        } catch (_) {}
      });
      String rawReply;
      try {
        rawReply = await doneCompleter.future.timeout(const Duration(seconds: 15));
      } finally {
        pump.cancel();
      }
      final envelope = jsonDecode(rawReply) as Map<String, dynamic>;
      if (envelope['ok'] != true) {
        return TvBoxSpiderAdapter.createErrorFallback(
          method: method,
          errorMessage: 'Skulpt 执行失败: ${envelope['error']}',
        );
      }
      final decoded = jsonDecode(envelope['data']?.toString() ?? '{}');
      return _normalizeMethodResult(method, decoded);
    } catch (e) {
      return TvBoxSpiderAdapter.createErrorFallback(
        method: method,
        errorMessage: 'Skulpt 兜底执行异常: $e',
      );
    } finally {
      runtime?.dispose();
    }
  }

  static dynamic _normalizeMethodResult(String method, dynamic decoded) {
    switch (method) {
      case TvBoxSpiderAdapter.methodHomeContent:
        return TvBoxSpiderAdapter.normalizeHomeContent(decoded);
      case TvBoxSpiderAdapter.methodCategoryContent:
        return TvBoxSpiderAdapter.normalizeCategoryContent(decoded);
      case TvBoxSpiderAdapter.methodDetailContent:
        return TvBoxSpiderAdapter.normalizeDetailContent(decoded);
      case TvBoxSpiderAdapter.methodSearchContent:
        return TvBoxSpiderAdapter.normalizeSearchContent(decoded);
      case TvBoxSpiderAdapter.methodPlayerContent:
        return TvBoxSpiderAdapter.normalizePlayerContent(decoded);
      default:
        return decoded;
    }
  }
}
