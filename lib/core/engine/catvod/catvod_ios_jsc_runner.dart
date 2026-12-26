import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_js/flutter_js.dart';
import 'package:path/path.dart' as p;
import '../hiker_http_executor.dart';
import '../js_engine/js_engine_runtime_factory.dart';
import 'catvod_credential_sync_helper.dart';
import 'catvod_ios_jsc_polyfills.dart';
import 'catvod_ios_jsc_session.dart';
import 'catvod_ios_jsc_shim_script.dart';
import 'catvod_node_host_client.dart';

class CatVodIosLoadResult {
  final int? port;
  final String? error;
  final bool requiresLanRelay;

  const CatVodIosLoadResult({
    this.port,
    this.error,
    this.requiresLanRelay = false,
  });
}

/// iOS JavaScriptCore CatVod 进程内兼容宿主管理器
///
/// 在受 App Store 沙箱限制的 iOS 端复用内置 `JavaScriptCore` 加载纯 JS 猫源目录，
/// 绑定每源独立的 Dart Loopback HTTP 端口以原生承接 `/home`..`/play` 及相对 `/proxy` 转发，
/// 并在检测到不兼容的 Node 原生扩展时精确标记 `requiresLanRelay` 触发局域网协同兜底。
class CatVodIosJscRunner {
  CatVodIosJscRunner._();
  static final CatVodIosJscRunner instance = CatVodIosJscRunner._();

  static const int _maxSingleFileBytes = 2 * 1024 * 1024;
  static const int _maxTotalVfsBytes = 12 * 1024 * 1024;
  static const Set<String> _vfsExts = {'.js', '.json', '.cjs', '.mjs', '.txt'};

  final Map<String, CatVodIosSession> _sessions = {};
  final Map<String, String> _lastCredDigestByDir = {};
  final Map<String, bool> _requiresLanRelayByDir = {};
  final Map<String, Future<CatVodIosLoadResult>> _loadingByDir = {};
  String? _cachedCryptoJs;
  String? _cachedPolywasmJs;
  @visibleForTesting
  int debugPolywasmInjectCount = 0;

  @visibleForTesting
  Future<Map<String, dynamic>> Function(Map<String, dynamic> req)? debugHttpFetcherOverride;
  @visibleForTesting
  Future<String> Function()? debugPolywasmLoaderOverride;

  String? workerBaseUrl(String dirPath) {
    final clean = dirPath.trim();
    if (clean.isEmpty) return null;
    final sess = _sessions[p.normalize(clean)];
    if (sess == null || sess.disposed) return null;
    return 'http://127.0.0.1:${sess.port}';
  }

  bool lastLoadRequiresLanRelay(String dirPath) {
    final clean = dirPath.trim();
    if (clean.isEmpty) return false;
    return _requiresLanRelayByDir[p.normalize(clean)] == true;
  }

  Future<CatVodIosLoadResult> loadSource(
    String sourceId,
    String dirPath, {
    void Function(CatVodHostEvent event)? onHostEvent,
  }) async {
    final cleanDir = dirPath.trim();
    if (cleanDir.isEmpty) return const CatVodIosLoadResult(error: '猫源目录为空');
    final dirKey = p.normalize(cleanDir);
    try {
      final digest = await CatVodCredentialSyncHelper.syncCredentialsToDir(cleanDir);
      final prevDigest = _lastCredDigestByDir[dirKey];
      _lastCredDigestByDir[dirKey] = digest;
      if (prevDigest != null && prevDigest != digest && _sessions.containsKey(dirKey)) {
        await unloadDir(cleanDir);
      }
    } catch (_) {}

    final existing = _sessions[dirKey];
    if (existing != null && !existing.disposed) {
      _requiresLanRelayByDir[dirKey] = false;
      return CatVodIosLoadResult(port: existing.port);
    }

    final inflight = _loadingByDir[dirKey];
    if (inflight != null) return inflight;

    final fut = _startSession(sourceId, cleanDir, dirKey, onHostEvent: onHostEvent);
    _loadingByDir[dirKey] = fut;
    try {
      return await fut;
    } finally {
      _loadingByDir.remove(dirKey);
    }
  }

  Future<CatVodIosLoadResult> _startSession(
    String sourceId,
    String cleanDir,
    String dirKey, {
    void Function(CatVodHostEvent event)? onHostEvent,
  }) async {
    final root = Directory(cleanDir);
    if (!await root.exists()) {
      _requiresLanRelayByDir[dirKey] = false;
      return CatVodIosLoadResult(error: '猫源目录不存在: $cleanDir');
    }
    if (!await File(p.join(cleanDir, 'index.js')).exists()) {
      _requiresLanRelayByDir[dirKey] = false;
      return const CatVodIosLoadResult(error: '猫源目录缺少 index.js');
    }

    final scan = await _collectVfs(root);
    if (scan.unsupportedModule != null) {
      _requiresLanRelayByDir[dirKey] = true;
      return CatVodIosLoadResult(
        error: '该猫源依赖 Node 原生扩展 (${scan.unsupportedModule})，iOS JavaScriptCore 不支持本地直跑',
        requiresLanRelay: true,
      );
    }

    JavascriptRuntime? runtime;
    HttpServer? server;
    try {
      runtime = (Platform.isWindows || Platform.isLinux)
          ? (QuickJsRuntime2(stackSize: 2 * 1024 * 1024)..enableHandlePromises())
          : JsEngineRuntimeFactory.createSafeJsRuntime();

      final session = CatVodIosSession(
        sourceId: sourceId,
        rootDir: cleanDir,
        runtime: runtime,
        httpFetcher: _executeFetch,
        isUnsupportedErrFn: isUnsupportedModuleError,
        formatErrFn: formatJscError,
        onHostEvent: onHostEvent,
      );

      final cryptoJs = await _loadCryptoJsSafely();
      if (cryptoJs.isNotEmpty) {
        final cryptoRes = runtime.evaluate(cryptoJs);
        if (cryptoRes.isError) debugPrint('[CatVodIosJscRunner] CryptoJS 警告: ${cryptoRes.stringResult}');
      }

      if (CatVodIosJscPolyfills.needsWebAssemblyPolyfill(scan.vfs.values)) {
        final hasNativeWasm = runtime.evaluate("typeof globalThis.WebAssembly !== 'undefined'").stringResult == 'true';
        if (!hasNativeWasm) {
          final hasBigInt64 = runtime.evaluate("typeof globalThis.BigInt64Array === 'function'").stringResult == 'true';
          if (!hasBigInt64) {
            debugPrint('[CatVodIosJscRunner] 当前 JS 引擎缺少 BigInt64Array，跳过 polywasm 注入');
          } else {
            final polywasmJs = await _loadPolywasmJsSafely();
            if (polywasmJs.isNotEmpty) {
              final wasmRes = runtime.evaluate(polywasmJs);
              if (wasmRes.isError) {
                debugPrint('[CatVodIosJscRunner] polywasm 警告: ${wasmRes.stringResult}');
              } else {
                debugPolywasmInjectCount++;
              }
            }
          }
        }
      }

      final bootJs = CatVodIosJscShimScript.buildBootstrapScript(
        rootDir: cleanDir,
        vfsFiles: scan.vfs,
        serverConfig: const {},
      );
      final evalRes = runtime.evaluate(bootJs);
      if (evalRes.isError) throw StateError(evalRes.stringResult);

      final bootReply = await session.bootSource();
      if (bootReply['ok'] != true) {
        final err = '${bootReply['error'] ?? 'CatVod iOS 启动失败'}';
        final relay = isUnsupportedModuleError(err);
        _requiresLanRelayByDir[dirKey] = relay;
        await session.dispose();
        return CatVodIosLoadResult(error: formatJscError(err), requiresLanRelay: relay);
      }

      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      session.attachServer(server);
      _sessions[dirKey] = session;
      _requiresLanRelayByDir[dirKey] = false;
      return CatVodIosLoadResult(port: server.port);
    } catch (e) {
      final errStr = e.toString();
      final relay = isUnsupportedModuleError(errStr) || !errStr.contains('缺少 index.js');
      _requiresLanRelayByDir[dirKey] = relay;
      try { await server?.close(force: true); } catch (_) {}
      try { runtime?.dispose(); } catch (_) {}
      return CatVodIosLoadResult(error: formatJscError(errStr), requiresLanRelay: relay);
    }
  }

  static bool isUnsupportedModuleError(String message) =>
      message.contains('__CATVOD_UNSUPPORTED_NODE_MODULE__:');

  static String formatJscError(String raw) {
    const marker = '__CATVOD_UNSUPPORTED_NODE_MODULE__:';
    final idx = raw.indexOf(marker);
    if (idx >= 0) {
      final mod = raw.substring(idx + marker.length).trim().split(RegExp(r'\s+')).first;
      return '该猫源依赖 Node 原生/专属模块 ($mod)，iOS 沙箱环境不支持直跑，请切换局域网协同节点';
    }
    return raw;
  }

  Future<Map<String, dynamic>> _executeFetch(Map<String, dynamic> req) async {
    if (debugHttpFetcherOverride != null) return debugHttpFetcherOverride!(req);
    final url = '${req['url'] ?? ''}'.trim();
    final method = '${req['method'] ?? 'GET'}'.toUpperCase();
    final headers = req['headers'] is Map ? Map<String, dynamic>.from(req['headers'] as Map) : const <String, dynamic>{};
    final body = req['body'];
    final responseType = '${req['responseType'] ?? 'text'}'.toLowerCase();
    final timeoutMs = int.tryParse('${req['timeout'] ?? 15000}') ?? 15000;

    if (responseType == 'arraybuffer' || responseType == 'bytes') {
      final dio = Dio(BaseOptions(
        connectTimeout: Duration(milliseconds: timeoutMs),
        receiveTimeout: Duration(milliseconds: timeoutMs),
        validateStatus: (_) => true,
      ));
      try {
        final resp = await dio.request<List<int>>(
          url,
          data: body,
          options: Options(method: method, headers: headers, responseType: ResponseType.bytes),
        );
        final outHeaders = <String, String>{};
        resp.headers.forEach((k, v) { if (v.isNotEmpty) outHeaders[k.toLowerCase()] = v.join(', '); });
        return {
          'status': resp.statusCode ?? 0,
          'headers': outHeaders,
          'isBinary': true,
          'bodyBase64': base64Encode(resp.data ?? const <int>[]),
        };
      } finally {
        dio.close(force: true);
      }
    }

    final rawReply = await HikerHttpExecutor.instance.executeFetch(
      rawUrl: url,
      method: method,
      headers: headers,
      body: body,
      timeoutMs: timeoutMs,
      withStatusCode: true,
    );
    final decoded = jsonDecode(rawReply) as Map<String, dynamic>;
    final outHeaders = <String, String>{};
    if (decoded['headers'] is Map) {
      (decoded['headers'] as Map).forEach((k, v) => outHeaders['$k'.toLowerCase()] = '$v');
    }
    return {
      'status': decoded['statusCode'] ?? decoded['status'] ?? 0,
      'headers': outHeaders,
      'data': decoded['body'] ?? '',
      'content': decoded['body'] ?? '',
    };
  }

  Future<String> _loadCryptoJsSafely() async {
    if (_cachedCryptoJs != null) return _cachedCryptoJs!;
    try {
      _cachedCryptoJs = await rootBundle.loadString('assets/shims/crypto-js.js');
      return _cachedCryptoJs!;
    } catch (_) {
      final f = File(p.join('assets', 'shims', 'crypto-js.js'));
      if (await f.exists()) {
        _cachedCryptoJs = await f.readAsString();
        return _cachedCryptoJs!;
      }
      return '';
    }
  }

  Future<String> _loadPolywasmJsSafely() async {
    if (debugPolywasmLoaderOverride != null) return debugPolywasmLoaderOverride!();
    if (_cachedPolywasmJs != null) return _cachedPolywasmJs!;
    try {
      _cachedPolywasmJs = await rootBundle.loadString('assets/shims/polywasm/polywasm.js');
      return _cachedPolywasmJs!;
    } catch (_) {
      final f = File(p.join('assets', 'shims', 'polywasm', 'polywasm.js'));
      if (await f.exists()) {
        _cachedPolywasmJs = await f.readAsString();
        return _cachedPolywasmJs!;
      }
      return '';
    }
  }

  Future<({Map<String, String> vfs, String? unsupportedModule})> _collectVfs(Directory root) async {
    final vfs = <String, String>{};
    var totalBytes = 0;
    String? unsupported;

    Future<void> walk(Directory dir, int depth) async {
      if (depth > 6 || unsupported != null) return;
      List<FileSystemEntity> entities;
      try { entities = await dir.list(followLinks: false).toList(); } catch (_) { return; }
      for (final entity in entities) {
        if (unsupported != null) return;
        final name = p.basename(entity.path);
        if (entity is Directory) {
          if (!const {'.git', 'cache', '.dart_tool'}.contains(name)) await walk(entity, depth + 1);
          continue;
        }
        if (entity is! File) continue;
        final ext = p.extension(name).toLowerCase();
        final rel = p.relative(entity.path, from: root.path).replaceAll('\\', '/');
        if (name.toLowerCase().endsWith('.node')) {
          unsupported = rel;
          return;
        }
        if (!_vfsExts.contains(ext) && !rel.startsWith('data/')) continue;
        final len = await entity.length();
        if (len > _maxSingleFileBytes || totalBytes + len > _maxTotalVfsBytes) continue;
        try {
          final text = await entity.readAsString();
          if ((ext == '.js' || ext == '.cjs' || ext == '.mjs') && !rel.startsWith('node_modules/')) {
            unsupported ??= CatVodIosJscShimScript.detectUnsupportedModuleInSource(text);
            if (unsupported != null) return;
          }
          vfs[rel] = text;
          totalBytes += len;
        } catch (_) {}
      }
    }

    await walk(root, 0);
    return (vfs: vfs, unsupportedModule: unsupported);
  }

  Future<void> unloadDir(String dirPath) async {
    final key = p.normalize(dirPath.trim());
    _requiresLanRelayByDir.remove(key);
    final sess = _sessions.remove(key);
    if (sess != null) await sess.dispose();
  }

  Future<void> dispose() async {
    final all = _sessions.values.toList();
    _sessions.clear();
    _lastCredDigestByDir.clear();
    _requiresLanRelayByDir.clear();
    for (final s in all) {
      await s.dispose();
    }
  }
}
