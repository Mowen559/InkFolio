import 'dart:async';
import 'dart:io';
import '../router/parser/hiker_action_models.dart';
import '../toolkits/netdisk_account_store.dart';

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
    Duration requestTimeout = const Duration(seconds: 25),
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

  /// 带背压控制的流转发：当下游暂停消费时暂停上游读取，下游关闭时立刻取消上游连接
  static Future<void> pipeWithBackpressure(
    HttpClientResponse remoteRes,
    HttpRequest clientReq,
  ) async {
    final res = clientReq.response;
    res.bufferOutput = false;
    res.statusCode = remoteRes.statusCode;

    remoteRes.headers.forEach((name, values) {
      final lower = name.toLowerCase();
      if (lower != 'transfer-encoding' && lower != 'content-encoding' && lower != 'connection') {
        for (final v in values) {
          res.headers.add(name, v);
        }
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
    sub = remoteRes.listen(
      (chunk) {
        if (aborted) return;
        res.add(chunk);
        if (!flushing && chunk.length >= 32768) {
          flushing = true;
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
}
