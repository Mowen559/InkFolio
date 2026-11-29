import 'dart:convert';
import 'dart:io';
import '../engine/python/python_daemon_client.dart';

/// 本地 `/spider-proxy` HTTP 路由处理器（对接桌面端 Python `localProxy` 转发与 HLS 重定向）
class LocalSpiderProxyHandler {
  LocalSpiderProxyHandler._();

  static Future<bool> tryHandle(HttpRequest request) async {
    if (request.uri.path != '/spider-proxy') return false;
    final params = Map<String, String>.from(request.uri.queryParameters);
    for (final headerName in const ['range', 'referer', 'user-agent', 'origin', 'cookie']) {
      final hv = request.headers.value(headerName);
      if (hv != null && hv.isNotEmpty) {
        params.putIfAbsent(headerName, () => hv);
      }
    }

    final result = await PythonDaemonClient.instance.proxy(params);
    if (result == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return true;
    }

    final status = int.tryParse('${result['status'] ?? 200}') ?? 200;
    final mime = '${result['mime'] ?? 'application/octet-stream'}';
    final rawBodyB64 = '${result['body'] ?? ''}';
    final bytes = rawBodyB64.isNotEmpty ? base64Decode(rawBodyB64) : const <int>[];

    Map<String, dynamic> headers = const {};
    final rawHeaders = result['headers'];
    if (rawHeaders is String && rawHeaders.trim().isNotEmpty) {
      try {
        final d = jsonDecode(rawHeaders);
        if (d is Map) headers = Map<String, dynamic>.from(d);
      } catch (_) {}
    } else if (rawHeaders is Map) {
      headers = Map<String, dynamic>.from(rawHeaders);
    }

    request.response.statusCode = status;
    request.response.headers.set('Access-Control-Allow-Origin', '*');
    request.response.headers.set('Access-Control-Allow-Headers', '*');
    if (mime.isNotEmpty) {
      request.response.headers.set(HttpHeaders.contentTypeHeader, mime);
    }
    headers.forEach((k, v) {
      if (v != null && k.toLowerCase() != 'content-length') {
        request.response.headers.set(k, '$v');
      }
    });
    if (bytes.isNotEmpty) {
      request.response.headers.set(HttpHeaders.contentLengthHeader, bytes.length.toString());
      request.response.add(bytes);
    }
    await request.response.close();
    return true;
  }
}
