import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../util/app_log_sink.dart';
import 'png_hls_stream_proxy.dart';

/// PNG 伪装 HLS 解包器（核心解析、188 字节 TS 对齐与全量落盘兜底）。
///
/// 回环 HTTP 边解边播代理已拆至 [PngHlsStreamProxy]。
class PngHlsUnwrapper {
  PngHlsUnwrapper._();

  static const int _maxSegments = 800;
  static const int _maxBytes = 512 * 1024 * 1024;
  static const Duration _perRequestTimeout = Duration(seconds: 25);

  /// 分片并发下载路数（顺序仍按清单下标落盘）
  static const int segmentConcurrency = 8;

  static final Map<String, String> _cache = <String, String>{};
  static final Uint8List _pngSignature = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
  static bool _sinkReadyLogged = false;

  static void _log(String message) => AppLogSink.fire('[PngHls]', message);

  /// 自检日志目录可写状态（仅执行一次）。
  static Future<void> logSinkReady() async {
    if (_sinkReadyLogged) return;
    _sinkReadyLogged = true;
    final dir = await AppLogSink.ensureDir();
    _log('sink ready dir=${dir ?? '(null)'}');
  }

  /// 记录当前 mediaUrl 是否命中伪装 HLS / 本地清单分支。
  static void logBranchCheck(String mediaUrl) {
    final shown = mediaUrl.split('#').first;
    _log('check url=$shown disguised=${looksLikeDisguisedHls(mediaUrl)} localPlaylist=${isLocalPlaylistPath(mediaUrl)}');
  }

  /// 统一预处理：剥离 `#isVideo` 后缀，命中伪装 HLS 时优先边解边播回环代理，失败兜底全量落盘 TS。
  static Future<({String url, Map<String, String> headers})> resolveMediaIfDisguised(
    String mediaUrl,
    Map<String, String> headers,
  ) async {
    final cleaned = mediaUrl.replaceFirst(RegExp(r'#isVideo(?:=true)?#$'), '');
    logBranchCheck(cleaned);
    if (!looksLikeDisguisedHls(cleaned) && !isLocalPlaylistPath(cleaned)) {
      return (url: cleaned, headers: headers);
    }
    final streaming = await rewriteToStreamingPlaylist(sourceUrl: cleaned, headers: headers);
    if (streaming != null) {
      debugPrint('[PlayerPage] PNG 伪装 HLS 边解边播清单: $cleaned → $streaming');
      return (url: streaming, headers: const <String, String>{});
    }
    final localized = isLocalPlaylistPath(cleaned)
        ? await localizeLocalPlaylist(playlistPath: cleaned, headers: headers)
        : await localizeToTs(url: cleaned, headers: headers);
    if (localized != null) {
      debugPrint('[PlayerPage] PNG 伪装 HLS 已解包: $cleaned → $localized');
      return (url: localized, headers: const <String, String>{});
    }
    return (url: cleaned, headers: headers);
  }

  /// 边解边播入口：通过 [PngHlsStreamProxy] 下发回环 HTTP 清单 URL。
  static Future<String?> rewriteToStreamingPlaylist({
    required String sourceUrl,
    required Map<String, String> headers,
  }) async {
    final rawSource = sourceUrl.replaceFirst(RegExp(r'#isVideo(?:=true)?#$'), '').split('#').first.trim();
    if (rawSource.isEmpty) return null;

    String? playlistText;
    String baseUrl = rawSource;
    if (isLocalPlaylistPath(rawSource)) {
      final filePath = rawSource.startsWith('file://') ? rawSource.substring(7) : rawSource;
      final file = File(filePath);
      if (!file.existsSync()) return null;
      playlistText = await file.readAsString();
      if (!playlistReferencesDisguisedSegments(playlistText)) return null;
    } else if (looksLikeDisguisedHls(rawSource)) {
      var probeUrl = rawSource;
      for (var depth = 0; depth < 2; depth++) {
        final bytes = await fetchBytes(probeUrl, headers);
        if (bytes == null) return null;
        final payload = extractPayload(bytes);
        if (payload == null || !_looksLikePlaylist(payload)) return null;
        final text = utf8.decode(payload, allowMalformed: true);
        final variant = _firstVariantUri(text);
        if (variant != null) {
          final resolvedVariant = Uri.tryParse(probeUrl)?.resolve(variant).toString() ?? variant;
          probeUrl = resolvedVariant;
          baseUrl = resolvedVariant;
          continue;
        }
        playlistText = text;
        baseUrl = probeUrl;
        break;
      }
      if (playlistText == null) return null;
    } else {
      return null;
    }

    final segments = _parseSegmentUrls(playlistText, baseUrl: baseUrl);
    if (segments.isEmpty) return null;
    final limited = segments.length > _maxSegments ? segments.sublist(0, _maxSegments) : segments;
    final token = _cacheKey('stream:$rawSource');
    final playlistUrl = await PngHlsStreamProxy.registerSession(
      token: token,
      playlistText: playlistText,
      segments: limited,
      headers: headers,
    );
    if (playlistUrl == null) return null;
    final tag = isLocalPlaylistPath(rawSource) ? 'local' : 'remote';
    _log('stream playlist tag=$tag segments=${limited.length} url=$playlistUrl');
    return playlistUrl;
  }

  /// 纯函数：按分片出现顺序把清单里的分片行替换成代理 URL，其余标签原样保留。
  static String rewritePlaylistLines({
    required String playlistText,
    required List<String> segmentReplacementUrls,
  }) {
    final out = StringBuffer();
    var i = 0;
    for (final raw in const LineSplitter().convert(playlistText)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) {
        out.writeln(line);
        continue;
      }
      if (i < segmentReplacementUrls.length) {
        out.writeln(segmentReplacementUrls[i++]);
      } else {
        out.writeln(line);
      }
    }
    return out.toString();
  }

  static String? _firstVariantUri(String playlist) {
    var expectVariant = false;
    for (final raw in const LineSplitter().convert(playlist)) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXT-X-STREAM-INF')) {
        expectVariant = true;
        continue;
      }
      if (line.startsWith('#')) continue;
      if (expectVariant) return line;
    }
    return null;
  }

  static bool isLocalPlaylistPath(String? src) {
    final s = (src ?? '').trim();
    if (s.isEmpty) return false;
    final core = s.replaceFirst(RegExp(r'#isVideo=true#$'), '').split('#').first;
    final path = core.toLowerCase().split(RegExp(r'[?#]')).first;
    return path.endsWith('.m3u8') &&
        (s.startsWith('file://') || (!s.contains('://') && path.startsWith('/')));
  }

  static bool playlistReferencesDisguisedSegments(String playlist) {
    for (final raw in const LineSplitter().convert(playlist)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final path = line.toLowerCase().split(RegExp(r'[?#]')).first;
      if (path.endsWith('.png') || path.endsWith('.jpg') || path.endsWith('.jpeg') || path.endsWith('.webp')) {
        return true;
      }
    }
    return false;
  }

  /// 把「规则已解出的本地 m3u8」里的伪装分片全量解包成单个本地 TS。
  static Future<String?> localizeLocalPlaylist({
    required String playlistPath,
    required Map<String, String> headers,
  }) async {
    final raw = playlistPath.replaceFirst(RegExp(r'#isVideo=true#$'), '').split('#').first;
    final filePath = raw.startsWith('file://') ? raw.substring(7) : raw;
    final key = _cacheKey('local:$filePath');
    final cached = _cache[key];
    if (cached != null && File(cached).existsSync()) return cached;
    final file = File(filePath);
    if (!file.existsSync()) return null;
    final text = await file.readAsString();
    if (!playlistReferencesDisguisedSegments(text)) return null;
    return _assembleFromPlaylist(text, baseUrl: playlistPath, headers: headers, cacheKey: key);
  }

  static bool looksLikeDisguisedHls(String? url) {
    final lower = (url ?? '').trim().toLowerCase();
    if (lower.isEmpty) return false;
    final path = lower.split(RegExp(r'[?#;]')).first;
    if (path.endsWith('.m3u8')) return false;
    return path.endsWith('.png') || path.endsWith('.jpg') || path.endsWith('.jpeg') || path.endsWith('.webp');
  }

  /// 从 PNG 容器取出真实载荷（roUd 块 / 以 #EXTM3U、0x47 开头的块）。
  static Uint8List? extractPayload(Uint8List bytes) {
    if (bytes.length < 16) return null;
    for (var i = 0; i < _pngSignature.length; i++) {
      if (bytes[i] != _pngSignature[i]) return null;
    }
    var offset = _pngSignature.length;
    while (offset + 8 <= bytes.length) {
      final length = (bytes[offset] << 24) | (bytes[offset + 1] << 16) | (bytes[offset + 2] << 8) | bytes[offset + 3];
      if (length < 0) return null;
      final typeStart = offset + 4;
      final dataStart = offset + 8;
      final dataEnd = dataStart + length;
      if (dataStart > bytes.length) return null;
      final safeEnd = dataEnd > bytes.length ? bytes.length : dataEnd;
      final type = String.fromCharCodes(bytes.sublist(typeStart, typeStart + 4));
      final chunk = Uint8List.sublistView(bytes, dataStart, safeEnd);
      if ((type == 'roUd' || type == 'roud' || type == 'ROUD') && chunk.isNotEmpty) return chunk;
      if (chunk.length > 3) {
        if (chunk[0] == 0x23 && chunk[1] == 0x45 && chunk[2] == 0x58 && chunk[3] == 0x54) return chunk;
        if (chunk[0] == 0x47) return chunk;
      }
      offset = dataEnd + 4;
      if (length == 0) break;
    }
    return null;
  }

  /// 将 roUd 载荷对齐成合法 188 字节 TS 包边界。
  static Uint8List normalizeTsPayload(Uint8List payload) {
    if (payload.isEmpty || payload[0] == 0x23) return payload;
    for (var i = 0; i < 4 && i < payload.length; i++) {
      if (payload[i] == 0x47 && (payload.length - i) % 188 == 0) {
        return Uint8List.sublistView(payload, i);
      }
    }
    return payload;
  }

  static bool _looksLikePlaylist(Uint8List payload) {
    if (payload.length < 7) return false;
    final head = ascii.decode(payload.sublist(0, payload.length < 64 ? payload.length : 64), allowInvalid: true);
    return head.contains('#EXTM3U');
  }

  static HttpClient? _sharedClient;
  static HttpClient get _sharedHttpClient => _sharedClient ??= (HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 20)
    ..maxConnectionsPerHost = segmentConcurrency);

  /// 复用连接下载字节数据（供本类与 [PngHlsStreamProxy] 共用）。
  static Future<Uint8List?> fetchBytes(String url, Map<String, String> headers) async {
    final client = _sharedHttpClient;
    try {
      final uri = Uri.tryParse(url);
      if (uri == null || !uri.hasScheme) return null;
      final req = await client.getUrl(uri).timeout(_perRequestTimeout);
      headers.forEach((k, v) => req.headers.set(k, v));
      if (req.headers.value(HttpHeaders.userAgentHeader) == null) {
        req.headers.set(HttpHeaders.userAgentHeader, 'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36');
      }
      final resp = await req.close().timeout(_perRequestTimeout);
      if (resp.statusCode >= 400) {
        await resp.drain<void>().catchError((_) {});
        return null;
      }
      final builder = BytesBuilder(copy: false);
      await for (final chunk in resp.timeout(_perRequestTimeout)) {
        builder.add(chunk);
        if (builder.length > _maxBytes) break;
      }
      return builder.takeBytes();
    } catch (e) {
      debugPrint('[PngHlsUnwrapper] fetch 失败: $e');
      return null;
    }
  }

  /// 全量解包兜底：把 PNG 伪装 HLS 落地成本地 `.ts` 文件。
  static Future<String?> localizeToTs({
    required String url,
    required Map<String, String> headers,
  }) async {
    final key = _cacheKey(url);
    final cached = _cache[key];
    if (cached != null && File(cached).existsSync()) return cached;
    final first = await fetchBytes(url, headers);
    if (first == null) return null;
    final firstPayload = extractPayload(first);
    if (firstPayload == null) {
      _log('no roUd payload url=$url');
      return null;
    }
    final segmentUrls = _looksLikePlaylist(firstPayload)
        ? _parseSegmentUrls(utf8.decode(firstPayload, allowMalformed: true), baseUrl: url)
        : <String>[url];
    if (segmentUrls.isEmpty) return null;
    final dir = await getTemporaryDirectory();
    final target = File('${dir.path}${Platform.pathSeparator}rou_$key.ts');
    return _assembleSegments(
      segments: segmentUrls,
      headers: headers,
      target: target,
      label: 'inline',
      cacheKeyIn: key,
      prefetchedFirst: segmentUrls.length == 1 ? first : null,
    );
  }

  static Future<String?> _assembleFromPlaylist(
    String playlistText, {
    required String baseUrl,
    required Map<String, String> headers,
    required String cacheKey,
  }) async {
    final segments = _parseSegmentUrls(playlistText, baseUrl: baseUrl);
    if (segments.isEmpty) return null;
    final dir = await getTemporaryDirectory();
    final target = File('${dir.path}${Platform.pathSeparator}rou_$cacheKey.ts');
    return _assembleSegments(segments: segments, headers: headers, target: target, label: 'local playlist', cacheKeyIn: cacheKey);
  }

  static Future<String?> _assembleSegments({
    required List<String> segments,
    required Map<String, String> headers,
    required File target,
    required String label,
    required String cacheKeyIn,
    Uint8List? prefetchedFirst,
    Future<Uint8List?> Function(String url, Map<String, String> headers)? fetcher,
  }) async {
    final fetch = fetcher ?? fetchBytes;
    final total = segments.length > _maxSegments ? _maxSegments : segments.length;
    if (total <= 0) return null;
    final payloads = List<Uint8List?>.filled(total, null);
    var failedAt = -1;
    var nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        if (failedAt >= 0) return;
        final i = nextIndex++;
        if (i >= total) return;
        Uint8List? bytes;
        if (i == 0 && prefetchedFirst != null) {
          bytes = prefetchedFirst;
        } else {
          bytes = await fetch(segments[i], headers);
          bytes ??= await fetch(segments[i], headers);
        }
        if (bytes == null) {
          if (failedAt < 0) failedAt = i;
          return;
        }
        payloads[i] = normalizeTsPayload(extractPayload(bytes) ?? bytes);
      }
    }

    await Future.wait([for (var w = 0; w < segmentConcurrency && w < total; w++) worker()]);
    if (failedAt >= 0) {
      _log('$label seg fail idx=$failedAt/$total');
      try {
        if (target.existsSync()) target.deleteSync();
      } catch (_) {}
      return null;
    }

    final sink = target.openWrite();
    var written = 0;
    try {
      for (var i = 0; i < total; i++) {
        final payload = payloads[i]!;
        sink.add(payload);
        written += payload.length;
        if ((i + 1) % 10 == 0 || i + 1 == total) _log('$label progress ${i + 1}/$total bytes=$written');
        if (written > _maxBytes) break;
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (written == 0) return null;
    _cache[cacheKeyIn] = target.path;
    _log('$label done segments=$total bytes=$written path=${target.path}');
    return target.path;
  }

  @visibleForTesting
  static Future<String?> assembleSegmentsForTest({
    required List<String> segments,
    required Map<String, String> headers,
    required File target,
    required Future<Uint8List?> Function(String url, Map<String, String> headers) fetcher,
  }) =>
      _assembleSegments(segments: segments, headers: headers, target: target, label: 'test', cacheKeyIn: 'test-assemble', fetcher: fetcher);

  static List<String> _parseSegmentUrls(String playlist, {required String baseUrl}) {
    final base = Uri.tryParse(baseUrl);
    final lines = const LineSplitter().convert(playlist);
    String? variantUri;
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) {
        if (line.toUpperCase().startsWith('#EXT-X-STREAM-INF')) variantUri = '__variant__';
        continue;
      }
      if (variantUri == '__variant__') {
        variantUri = line;
        break;
      }
    }
    if (variantUri != null && variantUri != '__variant__' && base != null) {
      return <String>[base.resolve(variantUri).toString()];
    }
    return [
      for (final raw in lines)
        if (raw.trim().isNotEmpty && !raw.trim().startsWith('#'))
          base != null ? base.resolve(raw.trim()).toString() : raw.trim(),
    ];
  }

  static String _cacheKey(String url) => md5.convert(utf8.encode(url)).toString().substring(0, 16);

  static void clearCache() => _cache.clear();

  static bool isStreamProxyPlaylistUrl(String? url) {
    final s = (url ?? '').trim();
    final uri = s.isEmpty ? null : Uri.tryParse(s);
    if (uri == null) return false;
    final host = uri.host.toLowerCase();
    return (host == '127.0.0.1' || host == 'localhost') && uri.path.endsWith('/index.m3u8');
  }

  static void logEvent(String message) => _log(message);
}
