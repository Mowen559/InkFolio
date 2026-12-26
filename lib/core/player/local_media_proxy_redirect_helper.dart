import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../router/parser/hiker_action_models.dart';
import '../toolkits/netdisk_account_store.dart';
import 'm3u8_cleaner_service.dart';
import 'player_stall_watchdog.dart';
import 'streaming/hls_ad_probe_helper.dart';

/// 本地流媒体代理上游重定向随行头守卫与背压转发助手
///
/// 解决 Dart 原生 `HttpClient(followRedirects: true)` 在跨域 302 跳转时剥离 `Cookie`
/// 并重置 `User-Agent` 为 `Dart/x.x` 导致网盘 CDN 边节点鉴权失败（403/412）或限速卡死的问题。
class LocalMediaProxyRedirectHelper {
  LocalMediaProxyRedirectHelper._();

  static const String defaultBrowserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  /// 判定跳转前后两个域名是否属于同一个主域名或同一个网盘加速体系，决定是否续传 Cookie/鉴权头
  static bool shouldCarrySensitiveHeaders(Uri fromUri, Uri toUri) {
    final fromHost = fromUri.host.trim().toLowerCase();
    final toHost = toUri.host.trim().toLowerCase();
    if (fromHost.isEmpty || toHost.isEmpty) return false;
    if (fromHost == toHost) return true;
    final fromProvider = NetdiskAccountStore.matchProviderByHost(fromHost, includeStreamDomains: true);
    final toProvider = NetdiskAccountStore.matchProviderByHost(toHost, includeStreamDomains: true);
    if (fromProvider != null && fromProvider == toProvider) return true;
    final fromParts = fromHost.split('.');
    final toParts = toHost.split('.');
    if (fromParts.length >= 2 && toParts.length >= 2) {
      final fromRoot = '${fromParts[fromParts.length - 2]}.${fromParts.last}';
      final toRoot = '${toParts[toParts.length - 2]}.${toParts.last}';
      if (fromRoot == toRoot) return true;
    }
    return false;
  }

  /// 手动跟踪最多 6 跳 301/302/303/307/308 重定向并保留合法 User-Agent/Referer/Cookie/Range
  static Future<({HttpClientResponse response, List<Uri> visitedUris})> openWithManualRedirects({
    required HttpClient client,
    required Uri initialUri,
    required Map<String, String> requestHeaders,
    String? rangeHeader,
    int maxHops = 6,
    Duration requestTimeout = const Duration(seconds: 12),
  }) async {
    var currentUri = initialUri;
    final visited = <Uri>[currentUri];
    var carrySensitive = true;

    for (var hop = 0; hop <= maxHops; hop++) {
      final remoteReq = await client.getUrl(currentUri);
      remoteReq.followRedirects = false;
      final headerSnapshot = Map<String, String>.from(requestHeaders);
      headerSnapshot.forEach((k, v) {
        final lower = k.toLowerCase();
        if (!carrySensitive && (lower == 'cookie' || lower == 'authorization')) return;
        final safeVal = sanitizeHikerHeaderValue(v);
        if (safeVal.isNotEmpty && isSafeHttpHeaderValue(safeVal)) {
          try {
            remoteReq.headers.set(k, safeVal);
          } catch (_) {}
        }
      });
      if (!headerSnapshot.keys.any((k) => k.toLowerCase() == 'user-agent')) {
        remoteReq.headers.set(HttpHeaders.userAgentHeader, defaultBrowserUa);
      }
      if (rangeHeader != null && rangeHeader.isNotEmpty) {
        remoteReq.headers.set(HttpHeaders.rangeHeader, rangeHeader);
      }

      final res = await remoteReq.close().timeout(requestTimeout);
      final isRedirect = res.statusCode == HttpStatus.movedPermanently ||
          res.statusCode == HttpStatus.found ||
          res.statusCode == HttpStatus.movedTemporarily ||
          res.statusCode == HttpStatus.seeOther ||
          res.statusCode == HttpStatus.temporaryRedirect ||
          res.statusCode == HttpStatus.permanentRedirect;
      final loc = res.headers.value(HttpHeaders.locationHeader);
      if (!isRedirect || loc == null || loc.trim().isEmpty || hop == maxHops) {
        return (response: res, visitedUris: visited);
      }

      unawaited(res.drain<void>().catchError((_) {}));
      final nextUri = currentUri.resolve(loc.trim());
      carrySensitive = carrySensitive && shouldCarrySensitiveHeaders(currentUri, nextUri);
      currentUri = nextUri;
      visited.add(currentUri);
    }
    throw StateError('Exceeded redirect limit');
  }

  /// 判断上游响应头是否可安全转发给下游 HttpServer response。
  ///
  /// Dart 会拒绝含控制字符（含 C1）或非 ASCII 的头值：上游中文文件名若以 UTF-8 字节
  /// 被按 Latin-1 解码为 "æ¬¢è¿..."，原样 add 会抛 FormatException 导致整个分片代理失败。
  static bool isSafeForwardResponseHeader(String name, String value) {
    const skipped = <String>{
      'transfer-encoding', 'content-encoding', 'connection', 'keep-alive',
      'proxy-authenticate', 'proxy-authorization', 'te', 'trailer', 'upgrade',
      'content-disposition', 'set-cookie',
    };
    if (skipped.contains(name.toLowerCase())) return false;
    if (value.isEmpty) return false;
    for (final code in value.codeUnits) {
      if (code == 0x09) continue;
      if (code < 0x20 || code > 0x7E) return false;
    }
    return true;
  }

  /// 带背压控制的流转发：当下游暂停消费时暂停上游读取，下游关闭时立刻取消上游连接
  static Future<void> pipeWithBackpressure(
    HttpClientResponse remoteRes,
    HttpRequest clientReq,
  ) async {
    final res = clientReq.response;
    res.bufferOutput = false;
    res.statusCode = remoteRes.statusCode;

    remoteRes.headers.forEach((name, values) {
      for (final v in values) {
        if (!isSafeForwardResponseHeader(name, v)) continue;
        try {
          res.headers.add(name, v);
        } catch (_) {}
      }
    });
    res.headers.set('Access-Control-Allow-Origin', '*');
    res.headers.set('Access-Control-Allow-Headers', '*');

    final done = Completer<void>();
    var aborted = false;
    late final StreamSubscription<List<int>> sub;

    void abort() {
      if (aborted) return;
      aborted = true;
      unawaited(sub.cancel().catchError((_) {}));
      if (!done.isCompleted) done.complete();
    }

    var flushing = false;
    var unflushedBytes = 0;
    const int flushWatermarkBytes = 512 * 1024;
    sub = remoteRes.listen(
      (chunk) {
        if (aborted) return;
        res.add(chunk);
        unflushedBytes += chunk.length;
        if (!flushing && unflushedBytes >= flushWatermarkBytes) {
          flushing = true;
          unflushedBytes = 0;
          sub.pause();
          res.flush().then((_) {
            flushing = false;
            if (!aborted) sub.resume();
          }, onError: (_) => abort());
        }
      },
      onError: (_) => abort(),
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    unawaited(res.done.then((_) => abort(), onError: (_) => abort()));
    await done.future;
    try {
      await res.close();
    } catch (_) {}
  }

  /// 有界内存流读取：一旦字节数超出 [maxBytes] 或超过 [timeout] 立即取消上游订阅，严防伪装大流导致 OOM
  static Future<Uint8List> readBoundedStream(
    Stream<List<int>> stream, {
    required int maxBytes,
    Duration timeout = const Duration(seconds: 15),
  }) async {
    final builder = BytesBuilder(copy: false);
    final done = Completer<Uint8List>();
    late final StreamSubscription<List<int>> sub;
    sub = stream.listen(
      (chunk) {
        if (done.isCompleted) return;
        if (builder.length + chunk.length > maxBytes) {
          unawaited(sub.cancel().catchError((_) {}));
          done.completeError(StateError('Stream exceeded max limit: $maxBytes bytes'));
          return;
        }
        builder.add(chunk);
      },
      onError: (Object e, StackTrace st) {
        if (!done.isCompleted) done.completeError(e, st);
      },
      onDone: () {
        if (!done.isCompleted) done.complete(builder.takeBytes());
      },
      cancelOnError: true,
    );
    try {
      return await done.future.timeout(timeout);
    } on TimeoutException {
      unawaited(sub.cancel().catchError((_) {}));
      rethrow;
    }
  }

  /// 有界首部读取：读满 [maxBytes] 后立即取消上游并**正常返回**（不抛错），兼容忽略 Range 直接返回 200 的 CDN
  static Future<Uint8List> readFirstBytes(
    Stream<List<int>> stream, {
    required int maxBytes,
    Duration timeout = const Duration(milliseconds: 1400),
  }) async {
    final builder = BytesBuilder(copy: false);
    final done = Completer<Uint8List>();
    late final StreamSubscription<List<int>> sub;
    sub = stream.listen(
      (chunk) {
        if (done.isCompleted) return;
        final remain = maxBytes - builder.length;
        if (remain <= 0) {
          unawaited(sub.cancel().catchError((_) {}));
          done.complete(builder.takeBytes());
          return;
        }
        if (chunk.length >= remain) {
          builder.add(Uint8List.sublistView(Uint8List.fromList(chunk), 0, remain));
          unawaited(sub.cancel().catchError((_) {}));
          done.complete(builder.takeBytes());
          return;
        }
        builder.add(chunk);
      },
      onError: (Object e, StackTrace st) {
        if (!done.isCompleted) {
          final partial = builder.takeBytes();
          if (partial.length >= 188) {
            done.complete(partial);
          } else {
            done.completeError(e, st);
          }
        }
      },
      onDone: () {
        if (!done.isCompleted) done.complete(builder.takeBytes());
      },
      cancelOnError: true,
    );
    try {
      return await done.future.timeout(timeout);
    } on TimeoutException {
      unawaited(sub.cancel().catchError((_) {}));
      final partial = builder.takeBytes();
      if (partial.length >= 188) return partial;
      rethrow;
    }
  }

  /// 探测 TS 分片前部字节（自动跟随 3xx 重定向 + Range 优先 + 200 整片优雅截断不抛错）
  static Future<Uint8List?> fetchSegmentHead({
    required HttpClient client,
    required Uri uri,
    Map<String, String> headers = const {},
    Duration timeout = const Duration(milliseconds: 1400),
    int maxBytes = 8192,
  }) async {
    try {
      final cleanHeaders = Map<String, String>.from(headers)
        ..removeWhere((k, _) => k.toLowerCase() == 'range' || k.toLowerCase() == 'host');
      final res = await openWithManualRedirects(
        client: client,
        initialUri: uri,
        requestHeaders: cleanHeaders,
        rangeHeader: 'bytes=0-4095',
        maxHops: 4,
        requestTimeout: timeout,
      );
      final resp = res.response;
      if (resp.statusCode != HttpStatus.ok && resp.statusCode != HttpStatus.partialContent) {
        unawaited(resp.drain<void>().catchError((_) {}));
        return null;
      }
      return await readFirstBytes(resp, maxBytes: maxBytes, timeout: timeout);
    } catch (_) {
      return null;
    }
  }

  /// 动态重写 M3U8 并直接写入本地代理 HTTP 响应
  static Future<void> writeRewrittenM3u8Response({
    required HttpRequest request,
    required String rawBody,
    required String baseUrl,
    required int fallbackPort,
    String? rawHeaders,
    SegmentHeadFetcher? probeSegmentHead,
  }) async {
    final cleanAds = request.uri.queryParameters['no_clean'] != '1' &&
        request.uri.queryParameters['clean_ads'] != '0';
    var effectiveBody = rawBody;
    final isMaster = rawBody.contains('#EXT-X-STREAM-INF');
    final isLiveWithSeq = rawBody.contains('#EXTM3U') &&
        !isMaster &&
        !rawBody.contains('#EXT-X-ENDLIST') &&
        rawBody.contains('#EXT-X-MEDIA-SEQUENCE');
    if (cleanAds && !isMaster && !isLiveWithSeq && rawBody.contains('#EXTM3U')) {
      effectiveBody = await HlsAdProbeHelper.cleanWithImplicitAdProbe(
        baseUrl,
        rawBody,
        fetchHead: probeSegmentHead,
      );
    }
    final rewritten = rewriteM3u8(
      m3u8Content: effectiveBody,
      baseUrl: baseUrl,
      proxyHost: request.headers.host ?? '127.0.0.1:$fallbackPort',
      fallbackPort: fallbackPort,
      headersJson: rawHeaders,
      cleanAds: false,
      propagateNoClean: !cleanAds,
    );
    final rewrittenBytes = utf8.encode(rewritten);
    request.response.statusCode = HttpStatus.ok;
    request.response.headers.set(HttpHeaders.contentTypeHeader, 'application/vnd.apple.mpegurl; charset=utf-8');
    request.response.headers.set(HttpHeaders.contentLengthHeader, rewrittenBytes.length.toString());
    request.response.headers.set(HttpHeaders.acceptRangesHeader, 'none');
    request.response.headers.set('Access-Control-Allow-Origin', '*');
    request.response.headers.set('Access-Control-Allow-Headers', '*');
    request.response.add(rewrittenBytes);
    await request.response.close();
  }

  /// 动态重写 M3U8 内容中的所有分片与密钥 URI（默认执行中插广告清洗与断层修复）
  static String rewriteM3u8({
    required String m3u8Content,
    required String baseUrl,
    required String proxyHost,
    required int fallbackPort,
    String? headersJson,
    bool cleanAds = true,
    bool? propagateNoClean,
  }) {
    final isLivePlaylist = m3u8Content.contains('#EXTM3U') &&
        !m3u8Content.contains('#EXT-X-STREAM-INF') &&
        !m3u8Content.contains('#EXT-X-ENDLIST');
    if (isLivePlaylist) PlayerStallWatchdog.markConfirmedLiveUrl(baseUrl);
    final skipLiveCleaning = isLivePlaylist && m3u8Content.contains('#EXT-X-MEDIA-SEQUENCE');
    final cleanedContent = (cleanAds && !skipLiveCleaning && m3u8Content.contains('#EXTM3U') && !m3u8Content.contains('#EXT-X-STREAM-INF'))
        ? M3u8CleanerService.instance.fixM3u8(baseUrl, m3u8Content)
        : m3u8Content;
    final baseUri = Uri.tryParse(baseUrl);
    final lines = cleanedContent.split('\n');
    final sb = StringBuffer();
    final noCleanFlag = propagateNoClean ?? !cleanAds;

    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].trim();
      if (line.isEmpty) {
        sb.write('\n');
        continue;
      }
      if (line.startsWith('#EXT-X-KEY') || line.startsWith('#EXT-X-MAP') || line.startsWith('#EXT-X-MEDIA')) {
        final uriMatch = RegExp(r'URI="([^"]+)"').firstMatch(line);
        if (uriMatch != null) {
          final rawKeyUri = uriMatch.group(1)!;
          try {
            final resolvedKeyUri = (baseUri != null ? baseUri.resolve(rawKeyUri) : Uri.parse(rawKeyUri)).toString();
            final proxyKeyUri = buildSegmentProxyUrl(
              proxyHost,
              fallbackPort,
              resolvedKeyUri,
              headersJson,
              noClean: noCleanFlag && line.startsWith('#EXT-X-MEDIA'),
            );
            line = line.replaceFirst('URI="$rawKeyUri"', 'URI="$proxyKeyUri"');
          } catch (_) {}
        }
        sb.writeln(line);
      } else if (!line.startsWith('#')) {
        try {
          final resolvedTsUri = (baseUri != null ? baseUri.resolve(line) : Uri.parse(line)).toString();
          final isSubPlaylist = i > 0 && lines[i - 1].trim().startsWith('#EXT-X-STREAM-INF');
          sb.writeln(buildSegmentProxyUrl(
            proxyHost,
            fallbackPort,
            resolvedTsUri,
            headersJson,
            noClean: noCleanFlag && (isSubPlaylist || resolvedTsUri.toLowerCase().contains('.m3u8')),
          ));
        } catch (_) {
          // 单行畸形 URI 跳过，避免整份 M3U8 重写崩溃
        }
      } else {
        sb.writeln(line);
      }
    }
    return sb.toString();
  }

  /// 构建分片本地代理 URL
  static String buildSegmentProxyUrl(
    String proxyHost,
    int fallbackPort,
    String segmentUrl,
    String? headersJson, {
    bool noClean = false,
  }) {
    final params = <String, String>{'url': segmentUrl};
    if (headersJson != null && headersJson.isNotEmpty) {
      params['headers'] = headersJson;
    }
    if (noClean) {
      params['no_clean'] = '1';
    }
    return Uri(
      scheme: 'http',
      host: proxyHost.contains(':') ? proxyHost.split(':')[0] : proxyHost,
      port: proxyHost.contains(':') ? int.tryParse(proxyHost.split(':')[1]) ?? fallbackPort : fallbackPort,
      path: '/proxy',
      queryParameters: params,
    ).toString();
  }
}
