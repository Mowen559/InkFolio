import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_js/flutter_js.dart';
import 'package:path/path.dart' as p;
import 'catvod_node_host_client.dart';

/// 单个 CatVod 猫源目录在 iOS JavaScriptCore 中的隔离运行会话及本地 `/proxy` 环回端口
class CatVodIosSession {
  CatVodIosSession({
    required this.sourceId,
    required this.rootDir,
    required this.runtime,
    required this.httpFetcher,
    required this.isUnsupportedErrFn,
    required this.formatErrFn,
    this.onHostEvent,
  }) {
    _bindChannels();
  }

  final String sourceId;
  final String rootDir;
  final JavascriptRuntime runtime;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic> req) httpFetcher;
  final bool Function(String message) isUnsupportedErrFn;
  final String Function(String raw) formatErrFn;
  final void Function(CatVodHostEvent event)? onHostEvent;

  HttpServer? _server;
  bool disposed = false;
  int _callSeq = 0;
  int _activeJobs = 0;
  Timer? _pump;
  Completer<Map<String, dynamic>>? _bootCompleter;
  final Map<String, Completer<Map<String, dynamic>>> _pendingRoutes = {};

  int get port => _server?.port ?? 0;

  void attachServer(HttpServer server) {
    _server = server;
    server.listen(_handleHttpRequest, onError: (_) {});
  }

  void _bindChannels() {
    runtime.onMessage('catBootDone', (dynamic args) {
      final map = _decodeMsgMap(args);
      final c = _bootCompleter;
      if (c != null && !c.isCompleted) c.complete(map);
      return 'ok';
    });
    runtime.onMessage('catRouteDone', (dynamic args) {
      final map = _decodeMsgMap(args);
      final c = _pendingRoutes.remove('${map['callId'] ?? ''}');
      if (c != null && !c.isCompleted) c.complete(map);
      return 'ok';
    });
    runtime.onMessage('catHttpAsync', (dynamic args) {
      final msg = _decodeMsgMap(args);
      final id = '${msg['id'] ?? ''}';
      final req = msg['req'] is Map ? Map<String, dynamic>.from(msg['req'] as Map) : <String, dynamic>{};
      httpFetcher(req).then((reply) {
        if (!disposed) {
          runtime.evaluate('globalThis.__catResolveHttp(${jsonEncode(id)}, ${jsonEncode(jsonEncode(reply))});');
        }
      }).catchError((Object e) {
        if (!disposed) {
          final errJson = jsonEncode({'status': 0, 'data': '', 'error': e.toString()});
          runtime.evaluate('globalThis.__catResolveHttp(${jsonEncode(id)}, ${jsonEncode(errJson)});');
        }
      });
      return 'ok';
    });
    runtime.onMessage('catFsWrite', (dynamic args) {
      final msg = _decodeMsgMap(args);
      final relPath = '${msg['path'] ?? ''}'.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
      if (relPath == 'data' || relPath.startsWith('data/')) {
        _writeDataFileSafelySync(relPath, '${msg['content'] ?? ''}');
      }
      return 'ok';
    });
    runtime.onMessage('catHostEvent', (dynamic args) {
      final map = _decodeMsgMap(args);
      final action = '${map['action'] ?? ''}';
      if (action.isNotEmpty) {
        onHostEvent?.call(CatVodHostEvent(sourceId: sourceId, action: action, payload: map));
      }
      return 'ok';
    });
  }

  Map<String, dynamic> _decodeMsgMap(dynamic args) {
    final raw = (args is List && args.isNotEmpty) ? args.first : args;
    return raw is String
        ? Map<String, dynamic>.from(jsonDecode(raw) as Map)
        : Map<String, dynamic>.from(raw as Map);
  }

  void _writeDataFileSafelySync(String relPath, String content) {
    try {
      final rootCanon = p.canonicalize(rootDir);
      final targetCanon = p.canonicalize(p.join(rootCanon, relPath));
      if (!p.isWithin(rootCanon, targetCanon)) return;
      final file = File(targetCanon);
      if (!file.parent.existsSync()) file.parent.createSync(recursive: true);
      file.writeAsStringSync(content, flush: true);
    } catch (_) {}
  }

  void _retainPump() {
    _activeJobs++;
    _pump ??= Timer.periodic(const Duration(milliseconds: 5), (_) {
      if (!disposed) {
        try { runtime.executePendingJob(); } catch (_) {}
      }
    });
  }

  void _releasePump() {
    _activeJobs = (_activeJobs - 1).clamp(0, 9999);
    if (_activeJobs == 0) {
      _pump?.cancel();
      _pump = null;
    }
  }

  Future<Map<String, dynamic>> bootSource() async {
    _bootCompleter = Completer<Map<String, dynamic>>();
    _retainPump();
    try {
      final evalRes = runtime.evaluate('''
globalThis.__catBootSource()
  .then(function(r) { sendMessage('catBootDone', JSON.stringify([{ ok: true, result: r }])); })
  .catch(function(e) { sendMessage('catBootDone', JSON.stringify([{ ok: false, error: String(e && e.message ? e.message : e) }])); });
''');
      if (evalRes.isError) return {'ok': false, 'error': evalRes.stringResult};
      return await _bootCompleter!.future.timeout(const Duration(seconds: 12));
    } finally {
      _bootCompleter = null;
      _releasePump();
    }
  }

  Future<Map<String, dynamic>> invokeRoute(Map<String, dynamic> reqInfo) async {
    if (disposed) return {'ok': false, 'error': 'CatVod iOS 会话已关闭'};
    final callId = '${++_callSeq}';
    final c = Completer<Map<String, dynamic>>();
    _pendingRoutes[callId] = c;
    _retainPump();
    try {
      final evalRes = runtime.evaluate(
        'globalThis.__catInvokeRoute(${jsonEncode(callId)}, ${jsonEncode(jsonEncode(reqInfo))});',
      );
      if (evalRes.isError) {
        _pendingRoutes.remove(callId);
        return {'ok': false, 'error': evalRes.stringResult};
      }
      return await c.future.timeout(const Duration(seconds: 18));
    } catch (e) {
      _pendingRoutes.remove(callId);
      return {'ok': false, 'error': e.toString()};
    } finally {
      _releasePump();
    }
  }

  Future<void> _handleHttpRequest(HttpRequest request) async {
    try {
      final rawBody = await utf8.decoder.bind(request).join();
      final headers = <String, String>{};
      request.headers.forEach((k, v) { if (v.isNotEmpty) headers[k.toLowerCase()] = v.join(', '); });
      final reply = await invokeRoute({
        'method': request.method,
        'url': request.uri.toString(),
        'headers': headers,
        'body': rawBody,
      });
      if (reply['ok'] != true) {
        final err = '${reply['error'] ?? 'CatVod iOS 执行失败'}';
        final relay = isUnsupportedErrFn(err);
        request.response.statusCode = relay ? HttpStatus.notImplemented : HttpStatus.internalServerError;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'__err': formatErrFn(err), if (relay) '__requiresLanRelay': true}));
        await request.response.close();
        return;
      }
      final result = reply['result'] is Map ? Map<String, dynamic>.from(reply['result'] as Map) : const <String, dynamic>{};
      request.response.statusCode = int.tryParse('${result['status'] ?? 200}') ?? 200;
      request.response.headers.set('Access-Control-Allow-Origin', '*');
      final resHeaders = result['headers'] is Map ? result['headers'] as Map : const {};
      resHeaders.forEach((k, v) {
        final lk = '$k'.toLowerCase();
        if (lk != 'content-length' && v != null) request.response.headers.set(lk, '$v');
      });
      final b64 = result['bodyBase64']?.toString();
      if (b64 != null && b64.isNotEmpty) {
        final bytes = base64Decode(b64);
        request.response.headers.contentLength = bytes.length;
        request.response.add(bytes);
      } else {
        request.response.write(result['body']?.toString() ?? '');
      }
      await request.response.close();
    } catch (e) {
      try {
        request.response.statusCode = HttpStatus.internalServerError;
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode({'__err': e.toString()}));
        await request.response.close();
      } catch (_) {}
    }
  }

  Future<void> dispose() async {
    if (disposed) return;
    disposed = true;
    _pump?.cancel();
    _pump = null;
    final boot = _bootCompleter;
    if (boot != null && !boot.isCompleted) boot.complete({'ok': false, 'error': 'Session disposed'});
    for (final c in _pendingRoutes.values) {
      if (!c.isCompleted) c.complete({'ok': false, 'error': 'Session disposed'});
    }
    _pendingRoutes.clear();
    try { await _server?.close(force: true); } catch (_) {}
    _server = null;
    try { runtime.dispose(); } catch (_) {}
  }
}
