import 'dart:async';
import 'dart:io';
import 'hybrid_cookie_bridge.dart';

/// 面向 Dart `HttpClient` 的安全手动重定向执行器
///
/// 解决 Dart SDK `dart:io` 自动重定向（`followRedirects = true`）在同主机
/// `http -> https` 升级或同根域子域跳转时静默剥离 `Cookie` / `Authorization` 头的问题：
/// - 同主机或同根域跳转（且不发生 `https -> http` 降级）：保留凭据并累积中间跳 `Set-Cookie`；
/// - 跨不同根域或 `https -> http` 降级跳转：自动剥离 `Cookie` / `Authorization` 防止凭据泄露。
class HttpRedirectExecutor {
  HttpRedirectExecutor._();

  static const Set<int> _redirectStatuses = {301, 302, 303, 307, 308};

  static const Set<String> _twoLevelPublicSuffixes = {
    'com.cn', 'net.cn', 'org.cn', 'gov.cn', 'edu.cn',
    'co.uk', 'org.uk', 'ac.uk', 'co.jp', 'ne.jp', 'or.jp',
    'com.hk', 'com.tw', 'com.au', 'co.kr', 'com.sg',
  };

  /// 判断从 [from] 重定向到 [to] 时是否应当保留 `Cookie` / `Authorization` 凭据头
  static bool shouldPreserveCredentials(Uri from, Uri to) {
    final fromScheme = from.scheme.toLowerCase();
    final toScheme = to.scheme.toLowerCase();
    final fromHost = from.host.toLowerCase();
    final toHost = to.host.toLowerCase();
    if (fromHost.isEmpty || toHost.isEmpty) return false;
    final isLoopback = toHost == 'localhost' || toHost == '127.0.0.1' || toHost == '::1';
    if (fromScheme == 'https' && toScheme == 'http' && !isLoopback) {
      return false;
    }
    if (fromHost == toHost) return true;
    final fromRoot = _registrableRootDomain(fromHost);
    final toRoot = _registrableRootDomain(toHost);
    return fromRoot != null && fromRoot == toRoot;
  }

  static String? _registrableRootDomain(String host) {
    if (InternetAddress.tryParse(host) != null) return null;
    final parts = host.split('.').where((p) => p.isNotEmpty).toList();
    if (parts.length < 2) return null;
    final lastTwo = '${parts[parts.length - 2]}.${parts.last}';
    if (_twoLevelPublicSuffixes.contains(lastTwo)) {
      if (parts.length < 3) return null;
      return '${parts[parts.length - 3]}.$lastTwo';
    }
    return lastTwo;
  }

  /// 执行请求并在 [followRedirects] 为 true 时手动跟踪最多 [maxRedirects] 跳重定向
  static Future<({HttpClientResponse response, Uri finalUri, List<String> setCookies})> send({
    required HttpClient client,
    required Uri uri,
    required String method,
    required Map<String, String> headers,
    List<int>? bodyBytes,
    required Duration timeout,
    required bool followRedirects,
    int maxRedirects = 8,
    bool preserveHeaderCase = false,
  }) async {
    var currentUri = uri;
    var currentMethod = method.toUpperCase();
    var currentHeaders = Map<String, String>.from(headers);
    var currentBody = bodyBytes;
    final allSetCookies = <String>[];

    for (var hop = 0; hop <= (followRedirects ? maxRedirects : 0); hop++) {
      final req = await client.openUrl(currentMethod, currentUri).timeout(timeout);
      req.followRedirects = false;
      req.maxRedirects = 0;

      currentHeaders.forEach((k, v) {
        if (k.toLowerCase() == 'accept-encoding') return;
        try {
          req.headers.set(k, v, preserveHeaderCase: preserveHeaderCase);
        } catch (_) {}
      });

      if (currentBody != null && currentBody.isNotEmpty && currentMethod != 'GET' && currentMethod != 'HEAD') {
        req.contentLength = currentBody.length;
        req.add(currentBody);
      }

      final resp = await req.close().timeout(timeout);
      final hopCookies = resp.headers[HttpHeaders.setCookieHeader] ?? const <String>[];
      if (hopCookies.isNotEmpty) {
        allSetCookies.addAll(hopCookies);
      }

      final location = resp.headers.value(HttpHeaders.locationHeader)?.trim() ?? '';
      if (!followRedirects ||
          hop >= maxRedirects ||
          !_redirectStatuses.contains(resp.statusCode) ||
          location.isEmpty) {
        return (response: resp, finalUri: currentUri, setCookies: allSetCookies);
      }

      await resp.drain<void>().timeout(const Duration(seconds: 2)).catchError((_) {});
      final nextUri = currentUri.resolve(location);
      final keepCreds = shouldPreserveCredentials(currentUri, nextUri);

      final nextHeaders = <String, String>{};
      currentHeaders.forEach((k, v) {
        final lower = k.toLowerCase();
        if (!keepCreds && (lower == 'cookie' || lower == 'authorization')) return;
        nextHeaders[k] = v;
      });
      if (keepCreds && hopCookies.isNotEmpty) {
        final existingKey = nextHeaders.keys.where((k) => k.toLowerCase() == 'cookie').firstOrNull;
        final existingCookie = existingKey != null ? (nextHeaders[existingKey] ?? '') : '';
        final merged = HybridCookieBridge.mergeCookies(existingCookie, hopCookies.join('; '));
        if (merged.isNotEmpty) {
          nextHeaders[existingKey ?? 'Cookie'] = merged;
        }
      }

      if (resp.statusCode == 303 || ((resp.statusCode == 301 || resp.statusCode == 302) && currentMethod == 'POST')) {
        currentMethod = 'GET';
        currentBody = null;
        nextHeaders.removeWhere((k, _) => k.toLowerCase() == 'content-type' || k.toLowerCase() == 'content-length');
      }

      currentUri = nextUri;
      currentHeaders = nextHeaders;
    }

    throw StateError('Unreachable redirect loop end');
  }
}
