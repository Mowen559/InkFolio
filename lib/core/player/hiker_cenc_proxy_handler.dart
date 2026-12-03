import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../engine/bridge/engine_filesystem_bridge.dart';
import 'mp4_cenc_decryptor.dart';

/// 处理海阔 `startProxyServer` 规则生成的 CENC AES-CTR 加密视频流与本地缓存弹幕请求
class HikerCencProxyHandler {
  HikerCencProxyHandler._();

  static final Map<String, Uint8List> _decryptedCache = {};
  static final List<String> _cacheOrder = [];
  static final Map<String, Future<Uint8List?>> _inflight = {};
  static const int _maxCachedItems = 3;
  static final HttpClient _prefetchClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..idleTimeout = const Duration(seconds: 30)
    ..badCertificateCallback = (cert, host, port) => true;

  static String decodeUrlParam(String raw) {
    final s = raw.trim();
    if (s.isEmpty) return '';
    if (s.startsWith('http://') || s.startsWith('https://')) return s;
    try {
      var normalized = s.replaceAll('-', '+').replaceAll('_', '/');
      while (normalized.length % 4 != 0) {
        normalized += '=';
      }
      return utf8.decode(base64Decode(normalized));
    } catch (_) {
      return '';
    }
  }

  static Future<void> handleDanmaku(HttpRequest request) async {
    final vid = (request.uri.queryParameters['dm'] ?? '').replaceAll(RegExp(r'[^0-9A-Za-z_]'), '');
    if (vid.isEmpty) {
      request.response.statusCode = HttpStatus.badRequest;
      await request.response.close();
      return;
    }
    final file = EngineFileSystemBridge.resolveReadableHikerFile('hiker://files/_cache/rgdm_$vid.json');
    request.response.headers.set('Access-Control-Allow-Origin', '*');
    request.response.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
    if (file != null && file.existsSync()) {
      request.response.statusCode = HttpStatus.ok;
      request.response.write(file.readAsStringSync());
    } else {
      request.response.statusCode = HttpStatus.ok;
      request.response.write('{"list":[]}');
    }
    await request.response.close();
  }

  static Future<void> handleCencVideo(HttpRequest request, HttpClient upstreamClient) async {
    final qp = request.uri.queryParameters;
    final rg = (qp['rg'] ?? '').replaceAll(RegExp(r'[^0-9A-Za-z_]'), '');
    final quality = qp['p'] ?? '1080p';
    final keyHex = (qp['k'] ?? '').trim();
    final targetUrl = decodeUrlParam(qp['u'] ?? '');

    if (targetUrl.isEmpty || keyHex.length != 32) {
      request.response.statusCode = HttpStatus.badRequest;
      request.response.write('Missing upstream url or valid 32-hex key');
      await request.response.close();
      return;
    }

    final cacheKey = '${rg}_$quality';
    Uint8List? decrypted = _decryptedCache[cacheKey];
    if (decrypted == null) {
      final existingJob = _inflight[cacheKey];
      if (existingJob != null) {
        decrypted = await existingJob;
      } else {
        final job = _fetchAndDecrypt(targetUrl, keyHex, upstreamClient, cacheKey);
        _inflight[cacheKey] = job;
        try {
          decrypted = await job;
        } finally {
          _inflight.remove(cacheKey);
        }
      }
    }

    if (decrypted == null || decrypted.isEmpty) {
      request.response.statusCode = HttpStatus.badGateway;
      await request.response.close();
      return;
    }

    await _writeRangeResponse(request, decrypted);
  }

  /// 后台静默预拉取并解密 CENC 代理流（供下一集预加载 0 等待秒切）
  static Future<void> prefetchProxyUrl(String rawUrl) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || uri.path != '/proxy') return;
    final qp = uri.queryParameters;
    final rg = (qp['rg'] ?? '').replaceAll(RegExp(r'[^0-9A-Za-z_]'), '');
    final quality = qp['p'] ?? '1080p';
    final keyHex = (qp['k'] ?? '').trim();
    final targetUrl = decodeUrlParam(qp['u'] ?? '');
    if (rg.isEmpty || targetUrl.isEmpty || keyHex.length != 32) return;

    final cacheKey = '${rg}_$quality';
    if (_decryptedCache.containsKey(cacheKey) || _inflight.containsKey(cacheKey)) return;

    final job = _fetchAndDecrypt(targetUrl, keyHex, _prefetchClient, cacheKey);
    _inflight[cacheKey] = job;
    try {
      await job;
    } finally {
      _inflight.remove(cacheKey);
    }
  }

  static Future<Uint8List?> _fetchAndDecrypt(
    String targetUrl,
    String keyHex,
    HttpClient client,
    String cacheKey,
  ) async {
    try {
      final uri = Uri.parse(targetUrl);
      final req = await client.getUrl(uri);
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36',
      );
      final resp = await req.close().timeout(const Duration(seconds: 25));
      if (resp.statusCode >= 400) {
        await resp.drain<void>().catchError((_) {});
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(const Duration(seconds: 30))) {
        builder.add(chunk);
      }
      final plain = Mp4CencDecryptor.decryptInPlace(builder.takeBytes(), keyHex);
      _putCache(cacheKey, plain);
      return plain;
    } catch (_) {
      return null;
    }
  }

  static void _putCache(String key, Uint8List bytes) {
    _decryptedCache[key] = bytes;
    _cacheOrder.remove(key);
    _cacheOrder.add(key);
    while (_cacheOrder.length > _maxCachedItems) {
      final oldest = _cacheOrder.removeAt(0);
      _decryptedCache.remove(oldest);
    }
  }

  static Future<void> _writeRangeResponse(HttpRequest request, Uint8List bytes) async {
    final total = bytes.length;
    request.response.headers.set('Access-Control-Allow-Origin', '*');
    request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    request.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');

    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final spec = rangeHeader.substring(6).split(',').first.trim();
      final parts = spec.split('-');
      final start = int.tryParse(parts[0]) ?? 0;
      final endRaw = parts.length > 1 && parts[1].isNotEmpty ? int.tryParse(parts[1]) : null;
      final end = (endRaw ?? (total - 1)).clamp(start, total - 1);
      if (start >= 0 && start < total && start <= end) {
        final len = end - start + 1;
        request.response.statusCode = HttpStatus.partialContent;
        request.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
        request.response.contentLength = len;
        request.response.add(Uint8List.sublistView(bytes, start, end + 1));
        await request.response.close();
        return;
      }
    }

    request.response.statusCode = HttpStatus.ok;
    request.response.contentLength = total;
    request.response.add(bytes);
    await request.response.close();
  }
}
