import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';
import 'package:path/path.dart' as p;
import '../catvod/catvod_ios_jsc_polyfills.dart';
import '../hiker_http_executor.dart';
import '../js_engine/js_engine_runtime_factory.dart';
import '../python/tvbox_spider_adapter.dart';
import '../sandbox/hiker_dom_bridge.dart';
import 'drpy_shim_script.dart';
import 'drpy_storage_helper.dart';

typedef DrpySyncHttpFn = String Function(Map<String, dynamic> req);
typedef DrpyAsyncHttpFn = Future<Map<String, dynamic>> Function(Map<String, dynamic> req);

class _DrpySession {
  _DrpySession({required this.sourceId, required this.sourceHash, required this.runtime});

  final String sourceId;
  final String sourceHash;
  final JavascriptRuntime runtime;
  final Map<String, Completer<Map<String, dynamic>>> pendingCalls = {};
  Timer? pump;
  int activeJobs = 0;
  int callSeq = 0;
  bool disposed = false;

  void retainPump() {
    activeJobs++;
    pump ??= Timer.periodic(const Duration(milliseconds: 5), (_) {
      if (!disposed) {
        try {
          runtime.executePendingJob();
        } catch (_) {}
      }
    });
  }

  void releasePump() {
    activeJobs = (activeJobs - 1).clamp(0, 9999);
    if (activeJobs == 0) {
      pump?.cancel();
      pump = null;
    }
  }

  void dispose() {
    disposed = true;
    pump?.cancel();
    pump = null;
    final err = {'ok': false, 'error': 'drpy 会话已释放'};
    for (final c in pendingCalls.values) {
      if (!c.isCompleted) c.complete(err);
    }
    pendingCalls.clear();
    try {
      runtime.dispose();
    } catch (_) {}
  }
}

/// 全端统一 `drpy2` / FongMi JS 源本地运行时（Android / PC / iOS 全部复用自有底座）
///
/// - Android / PC：`QuickJsRuntime2`
/// - iOS：`JavaScriptCore`（`flutter_js` 同步 C FFI 回调）
/// - DOM / 选择器：统一复用原生 Dart `HikerDomBridge`（含 XPath）
/// - 加密与 WASM：复用 `CryptoJS` 与按需 `polywasm`（含 `BigInt64Array` 守卫）
class DrpyLocalRunner {
  DrpyLocalRunner._();
  static final DrpyLocalRunner instance = DrpyLocalRunner._();

  final Map<String, _DrpySession> _sessions = {};
  final HikerDomBridge _domBridge = HikerDomBridge();
  String? _cachedCryptoJs;
  String? _cachedPolywasmJs;

  @visibleForTesting
  DrpySyncHttpFn? debugSyncHttpOverride;
  @visibleForTesting
  DrpyAsyncHttpFn? debugAsyncHttpOverride;
  @visibleForTesting
  int debugLoadCount = 0;

  bool get isSupportedPlatform => !kIsWeb;

  bool isLoaded(String sourceId) {
    final s = _sessions[sourceId];
    return s != null && !s.disposed;
  }

  Future<Map<String, dynamic>> loadSource({
    required String sourceId,
    String filePath = '',
    String? sourceCodeOverride,
    dynamic initExt = '',
    String proxyBaseUrl = 'http://127.0.0.1:9978/proxy?do=js',
    DrpySyncHttpFn? syncHttpHandler,
    DrpyAsyncHttpFn? asyncHttpHandler,
    int timeoutMs = 15000,
  }) async {
    if (!isSupportedPlatform) {
      return const {'ok': false, 'supported': false, 'error': 'Web 平台不支持本地 drpy2 沙箱'};
    }
    String code = sourceCodeOverride ?? '';
    if (code.isEmpty && filePath.trim().isNotEmpty) {
      final f = File(filePath.trim());
      if (!await f.exists()) return {'ok': false, 'error': 'JS 源文件不存在: $filePath'};
      code = await f.readAsString();
    }
    if (code.trim().isEmpty) return const {'ok': false, 'error': 'JS 源码为空'};

    final codeHash = md5.convert(utf8.encode('$code\n::ext::${jsonEncode(initExt)}')).toString();
    final existing = _sessions[sourceId];
    if (existing != null && !existing.disposed && existing.sourceHash == codeHash) {
      return {
        'ok': true,
        'reused': true,
        'sourceId': sourceId,
        'engine': Platform.isIOS ? 'JavaScriptCore' : 'QuickJS',
      };
    }

    await unloadSource(sourceId);
    final runtime = (Platform.isWindows || Platform.isLinux)
        ? (QuickJsRuntime2(stackSize: 2 * 1024 * 1024)..enableHandlePromises())
        : JsEngineRuntimeFactory.createSafeJsRuntime();
    final session = _DrpySession(sourceId: sourceId, sourceHash: codeHash, runtime: runtime);
    debugLoadCount++;

    try {
      _domBridge.registerChannels(runtime);
      _bindChannels(session, syncHttpHandler: syncHttpHandler, asyncHttpHandler: asyncHttpHandler);

      final cryptoJs = await _loadAssetCached('assets/shims/crypto-js.js', isPolywasm: false);
      if (cryptoJs.isNotEmpty) runtime.evaluate(cryptoJs);

      if (CatVodIosJscPolyfills.needsWebAssemblyPolyfill([code])) {
        final hasNativeWasm = runtime.evaluate("typeof globalThis.WebAssembly !== 'undefined'").stringResult == 'true';
        final hasBigInt64 = runtime.evaluate("typeof globalThis.BigInt64Array === 'function'").stringResult == 'true';
        if (!hasNativeWasm && hasBigInt64) {
          final pw = await _loadAssetCached('assets/shims/polywasm/polywasm.js', isPolywasm: true);
          if (pw.isNotEmpty) runtime.evaluate(pw);
        }
      }

      final bootJs = DrpyShimScript.buildBootstrapScript(
        sourceId: sourceId,
        sourceCode: code,
        proxyBaseUrl: proxyBaseUrl,
        initExt: initExt,
      );
      final evalRes = runtime.evaluate(bootJs);
      if (evalRes.isError) {
        session.dispose();
        return {'ok': false, 'error': evalRes.stringResult};
      }

      final bootDone = Completer<Map<String, dynamic>>();
      session.pendingCalls['__boot__'] = bootDone;
      session.retainPump();
      try {
        runtime.evaluate('''
globalThis.__drpyBootPromise
  .then(function () { sendMessage('__drpy_call_done', JSON.stringify([{ callId: '__boot__', ok: true, result: 'ok', error: '' }])); })
  .catch(function (e) { sendMessage('__drpy_call_done', JSON.stringify([{ callId: '__boot__', ok: false, result: '', error: String((e && e.message) || e) }])); });
''');
        final res = await bootDone.future.timeout(Duration(milliseconds: timeoutMs));
        if (res['ok'] != true) {
          session.dispose();
          return {'ok': false, 'error': '${res['error'] ?? 'drpy2 初始化失败'}'};
        }
      } finally {
        session.pendingCalls.remove('__boot__');
        session.releasePump();
      }

      _sessions[sourceId] = session;
      return {'ok': true, 'sourceId': sourceId, 'engine': Platform.isIOS ? 'JavaScriptCore' : 'QuickJS'};
    } catch (e) {
      session.dispose();
      return {'ok': false, 'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> callMethod({
    required String sourceId,
    required String method,
    List<dynamic> args = const <dynamic>[],
    bool normalize = true,
    int timeoutMs = 20000,
  }) async {
    final session = _sessions[sourceId];
    if (session == null || session.disposed) {
      return {'ok': false, 'error': 'drpy2 会话尚未加载: $sourceId'};
    }
    final callId = 'c${++session.callSeq}';
    final completer = Completer<Map<String, dynamic>>();
    session.pendingCalls[callId] = completer;
    session.retainPump();
    try {
      final js = 'globalThis.__drpyCall(${jsonEncode(callId)}, ${jsonEncode(method)}, ${jsonEncode(jsonEncode(args))});';
      final evalRes = session.runtime.evaluate(js);
      if (evalRes.isError) return {'ok': false, 'error': evalRes.stringResult};
      final raw = await completer.future.timeout(Duration(milliseconds: timeoutMs));
      if (raw['ok'] != true) return {'ok': false, 'error': '${raw['error'] ?? '调用失败'}'};
      final text = '${raw['result'] ?? ''}';
      if (!normalize) return {'ok': true, 'result': text};
      return {'ok': true, 'data': _normalize(method, text), 'raw': text};
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    } finally {
      session.pendingCalls.remove(callId);
      session.releasePump();
    }
  }

  Future<void> unloadSource(String sourceId) async => _sessions.remove(sourceId)?.dispose();

  Future<void> dispose() async {
    final all = _sessions.values.toList();
    _sessions.clear();
    for (final s in all) {
      s.dispose();
    }
  }

  dynamic _normalize(String method, String rawText) {
    return switch (method) {
      'home' => TvBoxSpiderAdapter.normalizeHomeContent(rawText),
      'category' => TvBoxSpiderAdapter.normalizeCategoryContent(rawText),
      'detail' => TvBoxSpiderAdapter.normalizeDetailContent(rawText),
      'search' => TvBoxSpiderAdapter.normalizeSearchContent(rawText),
      'player' => TvBoxSpiderAdapter.normalizePlayerContent(rawText),
      _ => rawText,
    };
  }

  void _bindChannels(_DrpySession session, {DrpySyncHttpFn? syncHttpHandler, DrpyAsyncHttpFn? asyncHttpHandler}) {
    final rt = session.runtime;
    rt.onMessage('__drpy_local_get', (dynamic a) {
      final l = _decodeList(a);
      return DrpyStorageHelper.get('${l[0]}', '${l[1]}', '${l[2]}');
    });
    rt.onMessage('__drpy_local_set', (dynamic a) {
      final l = _decodeList(a);
      return DrpyStorageHelper.set('${l[0]}', '${l[1]}', '${l[2]}', '${l[3]}');
    });
    rt.onMessage('__drpy_local_del', (dynamic a) {
      final l = _decodeList(a);
      return DrpyStorageHelper.delete('${l[0]}', '${l[1]}', '${l[2]}');
    });
    rt.onMessage('__drpy_req_sync', (dynamic a) {
      final req = Map<String, dynamic>.from(_decodeList(a).first as Map);
      final fn = syncHttpHandler ?? debugSyncHttpOverride;
      if (fn != null) return fn(req);
      return jsonEncode({'code': 0, 'status': 0, 'headers': {}, 'content': '', 'error': '未配置同步 HTTP 桥，请在异步规则中使用 reqAsync 或通过 IsolateSyncRpcBridge 启动'});
    });
    rt.onMessage('__drpy_req_async', (dynamic a) {
      final req = Map<String, dynamic>.from(_decodeList(a).first as Map);
      final id = '${req['id'] ?? ''}';
      final fn = asyncHttpHandler ?? debugAsyncHttpOverride ?? _defaultAsyncFetch;
      fn(req).then((reply) {
        if (!session.disposed) {
          rt.evaluate('globalThis.__drpyResolveHttp(${jsonEncode(id)}, ${jsonEncode(jsonEncode(reply))});');
        }
      }).catchError((Object e) {
        if (!session.disposed) {
          final err = jsonEncode({'code': 0, 'status': 0, 'headers': {}, 'content': '', 'error': e.toString()});
          rt.evaluate('globalThis.__drpyResolveHttp(${jsonEncode(id)}, ${jsonEncode(err)});');
        }
      });
      return 'ok';
    });
    rt.onMessage('__drpy_call_done', (dynamic a) {
      final map = Map<String, dynamic>.from(_decodeList(a).first as Map);
      final c = session.pendingCalls.remove('${map['callId'] ?? ''}');
      if (c != null && !c.isCompleted) c.complete(map);
      return 'ok';
    });
  }

  List<dynamic> _decodeList(dynamic args) {
    if (args is List) {
      if (args.length == 1 && args.first is String) {
        final s = (args.first as String).trim();
        if (s.startsWith('[') || s.startsWith('{')) {
          try {
            final d = jsonDecode(s);
            return d is List ? d : [d];
          } catch (_) {}
        }
      }
      return args;
    }
    if (args is String) {
      final s = args.trim();
      if (s.startsWith('[') || s.startsWith('{')) {
        try {
          final d = jsonDecode(s);
          return d is List ? d : [d];
        } catch (_) {}
      }
    }
    return [args];
  }

  Future<Map<String, dynamic>> _defaultAsyncFetch(Map<String, dynamic> req) async {
    final url = '${req['url'] ?? ''}'.trim();
    final method = '${req['method'] ?? 'GET'}'.toUpperCase();
    final headers = req['headers'] is Map ? Map<String, dynamic>.from(req['headers'] as Map) : const <String, dynamic>{};
    final timeoutMs = int.tryParse('${req['timeout'] ?? 15000}') ?? 15000;
    final bufferMode = int.tryParse('${req['buffer'] ?? 0}') ?? 0;

    if (bufferMode == 1 || bufferMode == 2) {
      final dio = Dio(BaseOptions(connectTimeout: Duration(milliseconds: timeoutMs), receiveTimeout: Duration(milliseconds: timeoutMs), validateStatus: (_) => true));
      try {
        final resp = await dio.request<List<int>>(url, data: req['body'], options: Options(method: method, headers: headers, responseType: ResponseType.bytes));
        final outH = <String, String>{};
        resp.headers.forEach((k, v) { if (v.isNotEmpty) outH[k.toLowerCase()] = v.join(', '); });
        return {'code': resp.statusCode ?? 0, 'status': resp.statusCode ?? 0, 'headers': outH, 'content': base64Encode(resp.data ?? const <int>[])};
      } finally { dio.close(force: true); }
    }

    final raw = await HikerHttpExecutor.instance.executeFetch(rawUrl: url, method: method, headers: headers, body: req['body'], timeoutMs: timeoutMs, withStatusCode: true);
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final status = decoded['statusCode'] ?? decoded['status'] ?? 0;
    return {'code': status, 'status': status, 'headers': decoded['headers'] ?? const {}, 'content': decoded['body'] ?? ''};
  }

  Future<String> _loadAssetCached(String assetPath, {required bool isPolywasm}) async {
    final cached = isPolywasm ? _cachedPolywasmJs : _cachedCryptoJs;
    if (cached != null) return cached;
    String text = '';
    try { text = await rootBundle.loadString(assetPath); } catch (_) {
      final f = File(p.joinAll(assetPath.split('/')));
      if (await f.exists()) text = await f.readAsString();
    }
    if (isPolywasm) {
      _cachedPolywasmJs = text;
    } else {
      _cachedCryptoJs = text;
    }
    return text;
  }
}
