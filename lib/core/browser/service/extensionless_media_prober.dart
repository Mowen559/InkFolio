import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../headless_media_sniffer.dart';

/// 轻量无后缀媒体流异步探测器（对齐海阔 `DetectUrlUtil.detectVideoComplex`）：
/// 当正则快路径未命中时，对 WebView 捕获的无后缀 HTTP(S) 候选 URL 发起有界 `HEAD` / `Range: bytes=0-511` 探测，
/// 依据响应 `Content-Type` 或文件头魔数（`#EXTM3U` / `ftyp` / `FLV\x01` / EBML）精准识别真实音视频流。
class ExtensionlessMediaProber {
  ExtensionlessMediaProber._();

  static const int maxCandidates = 6;
  static const Duration perRequestTimeout = Duration(milliseconds: 2500);
  static const Duration totalBudget = Duration(milliseconds: 3500);
  static const int maxProbeBytes = 512;

  static final RegExp _nonMediaExtReg = RegExp(
    r'\.(?:html?|css|m?js|json|xml|svg|png|jpe?g|gif|webp|avif|ico|woff2?|ttf|otf|eot|apk|ipa|exe|zip|rar|7z|pdf|txt|map)(?:$|[?#])',
    caseSensitive: false,
  );
  static final RegExp _skipWordReg = RegExp(
    r'(?:captcha|verify|challenge|favicon|telemetry|analytics|beacon|metrics|log\?|/logs?/)',
    caseSensitive: false,
  );
  static final RegExp _weakStreamHintReg = RegExp(
    r'(?:video|stream|play|media|m3u8|hls|vod|movie|episode|playlist|chunk|manifest|getfile)',
    caseSensitive: false,
  );
  static final RegExp _knownMediaExtReg = RegExp(
    r'\.(?:m3u8|mp4|flv|mkv|webm|mpd|mov|m4s)(?:$|[?#&])',
    caseSensitive: false,
  );

  /// 过滤并按弱媒体特征优先级排序无后缀候选 URL
  static List<String> filterCandidates(
    Iterable<String> rawUrls, {
    String? pageUrl,
    int limit = maxCandidates,
  }) {
    final normPage = (pageUrl ?? '').split('#').first.trim();
    final seen = <String>{};
    final hinted = <String>[];
    final others = <String>[];

    for (final raw in rawUrls) {
      final clean = raw.trim();
      if (clean.isEmpty || !seen.add(clean)) continue;
      if (normPage.isNotEmpty && clean.split('#').first.trim() == normPage) {
        continue;
      }
      final uri = Uri.tryParse(clean);
      if (uri == null ||
          uri.host.isEmpty ||
          !const {'http', 'https'}.contains(uri.scheme.toLowerCase())) {
        continue;
      }
      if (HeadlessMediaSniffer.isProbeOrAdUrl(clean)) continue;
      if (_skipWordReg.hasMatch(clean)) continue;
      if (_nonMediaExtReg.hasMatch(uri.path)) continue;
      if (_knownMediaExtReg.hasMatch(uri.path)) continue;
      if (_weakStreamHintReg.hasMatch(clean)) {
        hinted.add(clean);
      } else {
        others.add(clean);
      }
    }
    return [...hinted, ...others].take(limit).toList();
  }

  /// 根据响应 `Content-Type` 与可选前 512 字节判断是否为真实音视频流
  static bool isMediaResponse({
    String? contentType,
    List<int>? headBytes,
  }) {
    final mime = (contentType ?? '').split(';').first.trim().toLowerCase();
    if (mime.isNotEmpty) {
      if (mime.startsWith('text/html') ||
          mime.startsWith('text/css') ||
          mime.contains('javascript') ||
          mime.startsWith('image/') ||
          mime.startsWith('font/')) {
        return false;
      }
      if (mime.startsWith('video/') ||
          mime == 'application/vnd.apple.mpegurl' ||
          mime == 'application/x-mpegurl' ||
          mime == 'audio/mpegurl' ||
          mime == 'audio/x-mpegurl' ||
          mime == 'application/dash+xml' ||
          mime.startsWith('audio/')) {
        return true;
      }
    }
    if (headBytes != null && headBytes.isNotEmpty) {
      return _matchesMediaMagic(headBytes);
    }
    return false;
  }

  static bool _matchesMediaMagic(List<int> bytes) {
    final prefix = utf8
        .decode(bytes.take(16).toList(), allowMalformed: true)
        .trimLeft();
    if (prefix.startsWith('#EXTM3U')) return true;
    // MP4 / MOV / M4V: offset 4..8 == 'ftyp'
    if (bytes.length >= 8 &&
        bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      return true;
    }
    // FLV: 'FLV' + 0x01
    if (bytes.length >= 4 &&
        bytes[0] == 0x46 &&
        bytes[1] == 0x4C &&
        bytes[2] == 0x56 &&
        bytes[3] == 0x01) {
      return true;
    }
    // WebM / MKV EBML header: 1A 45 DF A3
    if (bytes.length >= 4 &&
        bytes[0] == 0x1A &&
        bytes[1] == 0x45 &&
        bytes[2] == 0xDF &&
        bytes[3] == 0xA3) {
      return true;
    }
    return false;
  }

  /// 对无后缀候选列表并发探测，返回首个命中的真实音视频 URL
  static Future<String?> probeCandidates({
    required Iterable<String> candidates,
    required Map<String, String> headers,
    String? pageUrl,
    Future<void>? cancelled,
    Future<bool> Function(String url, Map<String, String> headers)? probeFn,
  }) async {
    final filtered = filterCandidates(candidates, pageUrl: pageUrl);
    if (filtered.isEmpty) return null;

    var done = false;
    final completer = Completer<String?>();
    final budgetTimer = Timer(totalBudget, () {
      if (!completer.isCompleted) {
        done = true;
        completer.complete(null);
      }
    });
    cancelled?.then((_) {
      if (!completer.isCompleted) {
        done = true;
        completer.complete(null);
      }
    });

    final tester = probeFn ?? _defaultProbe;
    var remaining = filtered.length;
    for (final url in filtered) {
      if (done) break;
      unawaited(tester(url, headers).then((matched) {
        if (matched && !completer.isCompleted) {
          done = true;
          completer.complete(url);
          return;
        }
        remaining--;
        if (remaining <= 0 && !completer.isCompleted) {
          completer.complete(null);
        }
      }).catchError((_) {
        remaining--;
        if (remaining <= 0 && !completer.isCompleted) {
          completer.complete(null);
        }
      }));
    }

    try {
      return await completer.future;
    } finally {
      budgetTimer.cancel();
    }
  }

  static Future<bool> _defaultProbe(
    String url,
    Map<String, String> headers,
  ) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    final client = HttpClient()..connectionTimeout = perRequestTimeout;
    try {
      // 1. 先尝试轻量 HEAD
      final headReq = await client.headUrl(uri).timeout(perRequestTimeout);
      _applyHeaders(headReq, headers);
      final headResp = await headReq.close().timeout(perRequestTimeout);
      final headMime = headResp.headers.value(HttpHeaders.contentTypeHeader);
      if (headResp.statusCode >= 200 &&
          headResp.statusCode < 400 &&
          isMediaResponse(contentType: headMime)) {
        return true;
      }
      final shouldTryRange = headResp.statusCode == 403 ||
          headResp.statusCode == 405 ||
          headResp.statusCode == 501 ||
          headMime == null ||
          headMime.isEmpty ||
          headMime.toLowerCase().contains('octet-stream');
      if (!shouldTryRange) return false;

      // 2. 回退 GET + Range: bytes=0-511 检查魔数与 Content-Type
      final getReq = await client.getUrl(uri).timeout(perRequestTimeout);
      _applyHeaders(getReq, headers);
      getReq.headers.set(HttpHeaders.rangeHeader, 'bytes=0-${maxProbeBytes - 1}');
      final getResp = await getReq.close().timeout(perRequestTimeout);
      if (getResp.statusCode < 200 || getResp.statusCode >= 400) return false;
      final getMime = getResp.headers.value(HttpHeaders.contentTypeHeader);
      if (isMediaResponse(contentType: getMime)) return true;
      final bytes = await _readUpTo(getResp, maxProbeBytes);
      return isMediaResponse(contentType: getMime, headBytes: bytes);
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  static void _applyHeaders(HttpClientRequest req, Map<String, String> headers) {
    headers.forEach((key, value) {
      if (key.trim().isNotEmpty && value.trim().isNotEmpty) {
        try {
          req.headers.set(key.trim(), value.trim());
        } catch (_) {}
      }
    });
  }

  static Future<Uint8List> _readUpTo(
    HttpClientResponse resp,
    int limit,
  ) async {
    final builder = BytesBuilder(copy: false);
    final sub = resp.listen(null);
    final completer = Completer<Uint8List>();
    sub.onData((chunk) {
      final remaining = limit - builder.length;
      if (remaining <= 0) {
        sub.cancel();
        if (!completer.isCompleted) completer.complete(builder.takeBytes());
        return;
      }
      builder.add(chunk.length > remaining ? chunk.sublist(0, remaining) : chunk);
      if (builder.length >= limit) {
        sub.cancel();
        if (!completer.isCompleted) completer.complete(builder.takeBytes());
      }
    });
    sub.onDone(() {
      if (!completer.isCompleted) completer.complete(builder.takeBytes());
    });
    sub.onError((_) {
      if (!completer.isCompleted) completer.complete(builder.takeBytes());
    });
    return completer.future.timeout(
      perRequestTimeout,
      onTimeout: () {
        sub.cancel();
        return builder.takeBytes();
      },
    );
  }
}
