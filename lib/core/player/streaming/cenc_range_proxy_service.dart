import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import '../../network/tls_trust_policy.dart';
import 'dart:isolate';
import 'dart:math' as math;
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import '../local_media_proxy_redirect_helper.dart';
import '../mp4_cenc_decryptor.dart';
import 'chunk_lru_cache.dart';
import 'http_range_responder.dart';
import 'mp4_cenc_sample_index.dart';
import 'range_byte_source.dart';
import 'virtual_media_stream.dart';

/// 通用 Range 按需流式 CENC 虚拟媒体流（支持 GB 级视频零全量缓冲拖动解密）
class CencRangeMediaStream extends VirtualMediaStream {
  final RangeByteSource byteSource;
  final Mp4CencPlan plan;
  final Uint8List key;
  final int streamChunkBytes;

  CencRangeMediaStream({
    required this.byteSource,
    required this.plan,
    required this.key,
    this.streamChunkBytes = 256 * 1024,
  });

  @override
  String get contentType => 'video/mp4';

  @override
  int get totalLength => plan.totalLength;

  @override
  Stream<Uint8List> openRange(
    int start,
    int endInclusive, {
    bool Function()? isCancelled,
  }) async* {
    if (totalLength <= 0 || start > endInclusive || start < 0 || start >= totalLength) return;
    final limit = math.min(endInclusive, totalLength - 1);
    var cursor = start;
    while (cursor <= limit) {
      if (isCancelled != null && isCancelled()) break;
      final winEnd = math.min(limit, cursor + streamChunkBytes - 1);
      final raw = await byteSource.readRange(cursor, winEnd);
      if (raw.isEmpty) break;
      final mutable = Uint8List.fromList(raw);
      plan.decryptWindowInPlace(mutable, cursor, key);
      yield mutable;
      cursor += mutable.length;
    }
  }
}

typedef _CachedSession = ({Mp4CencPlan? plan, Uint8List? fullFallbackBytes});

/// 协议无关的通用 CENC 流式解密代理服务
///
/// 职责：
/// - 优先通过 [HttpRangeByteSource] + [Mp4CencPlan] 构建纯元信息索引，按播放器 `Range` 窗口流式解密；
/// - 若上游不支持 HTTP `Range` 且体积 <= `64 MiB`，自动降级为有界内存整片解密兜底；
/// - 通过复合键 (`scope|quality|targetUrl|keyHex`) 严格隔离不同视频与密钥，杜绝串片。
class CencRangeProxyService {
  CencRangeProxyService._();

  static bool get _isMobile =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  static int get maxFallbackPayloadBytes =>
      _isMobile ? 24 * 1024 * 1024 : 64 * 1024 * 1024;
  static int get maxSessionEntries => _isMobile ? 2 : 6;
  static int get sharedBlockCacheMaxBytes =>
      _isMobile ? 8 * 1024 * 1024 : 24 * 1024 * 1024;

  static final ChunkLruCache _sharedBlockCache =
      ChunkLruCache(maxTotalBytes: sharedBlockCacheMaxBytes);
  static final LinkedHashMap<String, _CachedSession> _sessions = LinkedHashMap();
  static final Map<String, Future<_CachedSession?>> _inflight = {};
  static final HttpClient _prefetchClient = HttpClient()
    ..connectionTimeout = const Duration(seconds: 8)
    ..idleTimeout = const Duration(seconds: 30)
    ..badCertificateCallback = (cert, host, port) =>
        TlsTrustPolicy.shouldAllowInsecureHost(host, allowThirdPartyRuleHost: true);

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

  static String buildCacheKey({
    String scope = '',
    String quality = '',
    required String targetUrl,
    required String keyHex,
  }) =>
      md5.convert(utf8.encode('$scope|$quality|$targetUrl|$keyHex')).toString();

  static void clearCache() {
    _sessions.clear();
    _sharedBlockCache.clear();
  }

  /// 通过通用的 [HttpRequest] 入口响应 `/cenc` 或兼容路由上的加密流请求
  static Future<void> handleRequest(HttpRequest request, HttpClient upstreamClient) async {
    final qp = request.uri.queryParameters;
    final scope = (qp['scope'] ?? qp['rg'] ?? '').replaceAll(RegExp(r'[^0-9A-Za-z_]'), '');
    final quality = qp['p'] ?? qp['q'] ?? '1080p';
    final keyHex = (qp['k'] ?? '').trim();
    final targetUrl = decodeUrlParam(qp['u'] ?? '');
    final headers = _parseHeaders(qp['headers']);

    if (targetUrl.isEmpty || keyHex.length != 32) {
      request.response.statusCode = HttpStatus.badRequest;
      request.response.write('Missing upstream url or valid 32-hex key');
      await request.response.close();
      return;
    }

    final cacheKey = buildCacheKey(scope: scope, quality: quality, targetUrl: targetUrl, keyHex: keyHex);
    final session = await _ensureSession(
      cacheKey: cacheKey,
      targetUrl: targetUrl,
      keyHex: keyHex,
      client: upstreamClient,
      headers: headers,
    );

    if (session == null) {
      request.response.statusCode = HttpStatus.badGateway;
      await request.response.close();
      return;
    }

    final stream = _buildVirtualStream(cacheKey, targetUrl, keyHex, session, upstreamClient, headers);
    await HttpRangeResponder.serve(request, stream);
  }

  static Future<void> prefetchUrl(String rawUrl, {HttpClient? client}) async {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null || (uri.path != '/cenc' && uri.path != '/proxy')) return;
    final qp = uri.queryParameters;
    final scope = (qp['scope'] ?? qp['rg'] ?? '').replaceAll(RegExp(r'[^0-9A-Za-z_]'), '');
    final quality = qp['p'] ?? qp['q'] ?? '1080p';
    final keyHex = (qp['k'] ?? '').trim();
    final targetUrl = decodeUrlParam(qp['u'] ?? '');
    if (targetUrl.isEmpty || keyHex.length != 32) return;

    final cacheKey = buildCacheKey(scope: scope, quality: quality, targetUrl: targetUrl, keyHex: keyHex);
    if (_sessions.containsKey(cacheKey) || _inflight.containsKey(cacheKey)) return;

    await _ensureSession(
      cacheKey: cacheKey,
      targetUrl: targetUrl,
      keyHex: keyHex,
      client: client ?? _prefetchClient,
      headers: _parseHeaders(qp['headers']),
    );
  }

  static Future<_CachedSession?> _ensureSession({
    required String cacheKey,
    required String targetUrl,
    required String keyHex,
    required HttpClient client,
    required Map<String, String> headers,
  }) async {
    final hit = _sessions.remove(cacheKey);
    if (hit != null) {
      _sessions[cacheKey] = hit;
      return hit;
    }
    final existing = _inflight[cacheKey];
    if (existing != null) return existing;

    final job = _probeAndBuildSession(cacheKey, targetUrl, keyHex, client, headers);
    _inflight[cacheKey] = job;
    try {
      final res = await job;
      if (res != null) {
        _putSession(cacheKey, res);
      }
      return res;
    } finally {
      _inflight.remove(cacheKey);
    }
  }

  static Future<_CachedSession?> _probeAndBuildSession(
    String cacheKey,
    String targetUrl,
    String keyHex,
    HttpClient client,
    Map<String, String> headers,
  ) async {
    final uri = Uri.tryParse(targetUrl);
    if (uri == null || !uri.hasScheme) return null;
    final reqHeaders = _withDefaultUa(headers);

    try {
      final httpSrc = await HttpRangeByteSource.open(uri: uri, client: client, headers: reqHeaders);
      final cachedSrc = CachedChunkByteSource(
        inner: httpSrc,
        cache: _sharedBlockCache,
        cacheNamespace: 'cenc:$cacheKey',
        chunkSize: 256 * 1024,
      );
      final plan = await Mp4CencPlan.buildFromByteSource(cachedSrc);
      if (plan.totalLength > 0) {
        return (plan: plan, fullFallbackBytes: null);
      }
    } on RangeNotSupportedException catch (e) {
      debugPrint('[CencRangeProxy] 上游不支持 Range，尝试有界内存兜底: $e');
    } catch (e) {
      debugPrint('[CencRangeProxy] Range 索引探测失败，尝试有界内存兜底: $e');
    }

    // 兜底：不支持 Range 的小体积加密 MP4（严格受限于 64 MiB）
    HttpClientRequest? req;
    try {
      req = await client.getUrl(uri);
      reqHeaders.forEach((k, v) => req!.headers.set(k, v));
      final resp = await req.close().timeout(const Duration(seconds: 25));
      if (resp.statusCode >= 400 || (resp.contentLength > 0 && resp.contentLength > maxFallbackPayloadBytes)) {
        await resp.drain<void>().catchError((_) {});
        return null;
      }
      final rawBytes = await LocalMediaProxyRedirectHelper.readBoundedStream(
        resp,
        maxBytes: maxFallbackPayloadBytes,
        timeout: const Duration(seconds: 30),
      );
      final plain = await _decryptInIsolate(rawBytes, keyHex);
      return (plan: null, fullFallbackBytes: plain);
    } catch (e) {
      try {
        req?.abort();
      } catch (_) {}
      debugPrint('[CencRangeProxy] 兜底拉取/解密失败: $e');
      return null;
    }
  }

  static Future<Uint8List> _decryptInIsolate(Uint8List rawBytes, String keyHex) =>
      Isolate.run(() => Mp4CencDecryptor.decryptInPlace(rawBytes, keyHex));

  static VirtualMediaStream _buildVirtualStream(
    String cacheKey,
    String targetUrl,
    String keyHex,
    _CachedSession session,
    HttpClient client,
    Map<String, String> headers,
  ) {
    if (session.fullFallbackBytes != null) {
      return ByteSourceMediaStream(
        source: MemoryRangeByteSource(session.fullFallbackBytes!),
        contentType: 'video/mp4',
      );
    }
    final plan = session.plan!;
    final uri = Uri.parse(targetUrl);
    final httpSrc = HttpRangeByteSource.withKnownLength(
      uri: uri,
      client: client,
      headers: _withDefaultUa(headers),
      totalLength: plan.totalLength,
    );
    final cachedSrc = CachedChunkByteSource(
      inner: httpSrc,
      cache: _sharedBlockCache,
      cacheNamespace: 'cenc:$cacheKey',
      chunkSize: 256 * 1024,
    );
    return CencRangeMediaStream(
      byteSource: cachedSrc,
      plan: plan,
      key: Mp4CencDecryptor.hexToBytes(keyHex),
    );
  }

  static void _putSession(String key, _CachedSession session) {
    _sessions.remove(key);
    _sessions[key] = session;
    while (_sessions.length > maxSessionEntries) {
      final oldest = _sessions.keys.first;
      _sessions.remove(oldest);
      _sharedBlockCache.evictByPrefix('cenc:$oldest#');
    }
  }

  static Map<String, String> _parseHeaders(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
      }
    } catch (_) {}
    return const {};
  }

  static Map<String, String> _withDefaultUa(Map<String, String> input) {
    final out = Map<String, String>.from(input);
    if (!out.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      out['User-Agent'] =
          'Mozilla/5.0 (Linux; Android 12) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36';
    }
    return out;
  }
}
