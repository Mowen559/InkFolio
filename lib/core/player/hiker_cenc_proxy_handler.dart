import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import 'local_media_proxy_redirect_helper.dart';
import 'mp4_cenc_decryptor.dart';

/// 处理海阔 `startProxyServer` 规则生成的 CENC AES-CTR 加密视频流与本地缓存弹幕请求
class HikerCencProxyHandler {
  HikerCencProxyHandler._();

  static final Map<String, Uint8List> _decryptedCache = {};
  static final List<String> _cacheOrder = [];
  static final Map<String, Future<Uint8List?>> _inflight = {};
  static int _totalCacheBytes = 0;
  static const int _maxCachedItems = 2;
  static const int _maxPayloadBytes = 64 * 1024 * 1024;
  static const int _maxCacheTotalBytes = 64 * 1024 * 1024;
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

  static String _buildCacheKey(String rg, String quality, String targetUrl, String keyHex) =>
      md5.convert(utf8.encode('$rg|$quality|$targetUrl|$keyHex')).toString();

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

    final cacheKey = _buildCacheKey(rg, quality, targetUrl, keyHex);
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
    if (targetUrl.isEmpty || keyHex.length != 32) return;

    final cacheKey = _buildCacheKey(rg, quality, targetUrl, keyHex);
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
    HttpClientRequest? req;
    try {
      final uri = Uri.tryParse(targetUrl);
      if (uri == null || !uri.hasScheme) return null;
      req = await client.getUrl(uri);
      req.headers.set(
        HttpHeaders.userAgentHeader,
        'Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36',
      );
      final resp = await req.close().timeout(const Duration(seconds: 25));
      if (resp.statusCode >= 400 ||
          (resp.contentLength > 0 && resp.contentLength > _maxPayloadBytes)) {
        await resp.drain<void>().catchError((_) {});
        return null;
      }
      final rawBytes = await LocalMediaProxyRedirectHelper.readBoundedStream(
        resp,
        maxBytes: _maxPayloadBytes,
        timeout: const Duration(seconds: 30),
      );
      final plain = await Isolate.run(() => Mp4CencDecryptor.decryptInPlace(rawBytes, keyHex));
      _putCache(cacheKey, plain);
      return plain;
    } catch (e) {
      try {
        req?.abort();
      } catch (_) {}
      debugPrint('[HikerCencProxy] 拉取/解密失败: $e');
      return null;
    }
  }

  static void _putCache(String key, Uint8List bytes) {
    if (bytes.length > _maxCacheTotalBytes) return;
    final old = _decryptedCache.remove(key);
    if (old != null) {
      _totalCacheBytes -= old.length;
      _cacheOrder.remove(key);
    }
    while ((_cacheOrder.length >= _maxCachedItems ||
            _totalCacheBytes + bytes.length > _maxCacheTotalBytes) &&
        _cacheOrder.isNotEmpty) {
      final oldest = _cacheOrder.removeAt(0);
      final removed = _decryptedCache.remove(oldest);
      if (removed != null) _totalCacheBytes -= removed.length;
    }
    _decryptedCache[key] = bytes;
    _cacheOrder.add(key);
    _totalCacheBytes += bytes.length;
  }

  static Future<void> _writeRangeResponse(HttpRequest request, Uint8List bytes) async {
    final total = bytes.length;
    request.response.headers.set('Access-Control-Allow-Origin', '*');
    request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    request.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');

    final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
    if (rangeHeader != null && rangeHeader.trim().toLowerCase().startsWith('bytes=')) {
      if (total <= 0) {
        request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        request.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */0');
        await request.response.close();
        return;
      }
      final spec = rangeHeader.trim().substring(6).split(',').first.trim();
      final parts = spec.split('-');
      int? start;
      int? end;
      if (parts.length == 2 && parts[0].trim().isEmpty) {
        final suffix = int.tryParse(parts[1].trim());
        if (suffix != null && suffix > 0) {
          start = math.max(0, total - suffix);
          end = total - 1;
        }
      } else if (parts.isNotEmpty) {
        final parsedStart = int.tryParse(parts[0].trim());
        final endRaw = (parts.length > 1 && parts[1].trim().isNotEmpty)
            ? int.tryParse(parts[1].trim())
            : null;
        if (parsedStart != null && (endRaw == null || endRaw >= parsedStart)) {
          start = parsedStart;
          end = (endRaw ?? (total - 1)).clamp(0, total - 1);
        }
      }

      if (start == null || end == null || start < 0 || start >= total || start > end) {
        request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        request.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes */$total');
        await request.response.close();
        return;
      }

      final len = end - start + 1;
      request.response.statusCode = HttpStatus.partialContent;
      request.response.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
      request.response.contentLength = len;
      await _writeChunked(request.response, Uint8List.sublistView(bytes, start, end + 1));
      try {
        await request.response.close();
      } catch (_) {}
      return;
    }

    request.response.statusCode = HttpStatus.ok;
    request.response.contentLength = total;
    await _writeChunked(request.response, bytes);
    try {
      await request.response.close();
    } catch (_) {}
  }

  static Future<void> _writeChunked(HttpResponse response, Uint8List data) async {
    const int sliceBytes = 256 * 1024;
    var closed = false;
    unawaited(response.done.then((_) => closed = true, onError: (_) => closed = true));
    response.bufferOutput = false;
    try {
      for (var offset = 0; offset < data.length && !closed; offset += sliceBytes) {
        final end = (offset + sliceBytes) <= data.length ? (offset + sliceBytes) : data.length;
        response.add(Uint8List.sublistView(data, offset, end));
        await response.flush();
      }
    } catch (_) {}
  }
}
