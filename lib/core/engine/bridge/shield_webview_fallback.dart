import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../../browser/service/headless_webview_fetcher.dart';
import 'engine_network_bridge.dart';

/// 反爬 404 / Cloudflare / Nginx 拦截页的静默无头 WebView 自动兜底助手
class ShieldWebViewFallback {
  ShieldWebViewFallback._();

  static const Duration _failureCooldown = Duration(seconds: 5);
  static const int _maxStealthErrorBodyBytes = 48 * 1024;
  static final Map<String, DateTime> _failedHostsAt = <String, DateTime>{};
  static final Set<String> _inFlightHosts = <String>{};

  static final RegExp _skipStaticAssetRegex = RegExp(
    r'\.(?:js|mjs|css|png|jpe?g|gif|webp|svg|ico|woff2?|ttf|otf|m3u8|mp4|ts|mkv|mp3|aac|flac|zip|apk)(?:$|[?#])',
    caseSensitive: false,
  );

  /// 注入页面内的稳态等待探针：待真实正文加载完毕且退出 404/CF 盾页后立即放行读取 DOM
  static const String domReadyCheckJs = r'''
    (function() {
      var rs = document.readyState || 'loading';
      if (rs === 'loading') return false;
      var t = (document.title || '').toLowerCase();
      var b = document.body ? (document.body.innerText || '').toLowerCase() : '';
      var html = document.documentElement ? document.documentElement.outerHTML : '';
      var interactiveShield = !!(
        document.querySelector('#challenge-running, #cf-challenge-running, .cf-turnstile, iframe[src*="challenges.cloudflare.com"]') ||
        t.indexOf('just a moment') !== -1 ||
        b.indexOf('checking your browser') !== -1 ||
        b.indexOf('verify you are human') !== -1
      );
      if (interactiveShield) return false;
      var stealthError = (
        t.indexOf('404 not found') !== -1 ||
        t.indexOf('403 forbidden') !== -1 ||
        b.indexOf('404 not found') !== -1 ||
        b.indexOf('403 forbidden') !== -1
      ) && (b.indexOf('nginx') !== -1 || html.toLowerCase().indexOf('cloudflare') !== -1);
      if (stealthError) return false;
      return html.length > 512 || b.trim().length > 80;
    })()
  ''';

  @visibleForTesting
  static void resetStateForTest() {
    _failedHostsAt.clear();
    _inFlightHosts.clear();
  }

  static bool _hasStrongInteractiveChallenge(String body) {
    final lower = body.toLowerCase();
    return lower.contains('cf-turnstile') ||
        lower.contains('challenges.cloudflare.com') ||
        lower.contains('cf-challenge-running') ||
        lower.contains('challenge-running') ||
        lower.contains('<title>just a moment') ||
        lower.contains('checking your browser before accessing') ||
        lower.contains('verify you are human');
  }

  /// 检查响应是否命中交互式盾或伪装 `404`/`403`/`503` CDN 拦截页
  static bool isShieldOrStealthErrorPage(String rawResponse) {
    final extracted = _extractInspectPayload(rawResponse);
    final body = extracted.body;
    if (body.trim().isEmpty) return false;

    // 2xx/3xx 正常文档避免因引用 challenge-platform 脚本误判，但仍保留强交互人机验证页识别
    final status = extracted.statusCode;
    if (status != null && status >= 200 && status < 400) {
      return _hasStrongInteractiveChallenge(body);
    }

    if (EngineNetworkBridge.isCaptchaOrWafResponse(body)) {
      return true;
    }

    if (body.length > _maxStealthErrorBodyBytes) return false;

    final lower = body.toLowerCase();
    final code = extracted.statusCode;
    final looksLikeHttpBlock = code == 403 ||
        code == 404 ||
        code == 503 ||
        lower.contains('404 not found') ||
        lower.contains('404 - not found') ||
        lower.contains('page not found') ||
        lower.contains('<title>404') ||
        lower.contains('<h1>404') ||
        lower.contains('403 forbidden') ||
        lower.contains('<title>403') ||
        lower.contains('<h1>403') ||
        lower.contains('503 service unavailable');
    if (!looksLikeHttpBlock) return false;

    return lower.contains('cloudflareinsights') ||
        lower.contains('cf-ray') ||
        lower.contains('/cdn-cgi/') ||
        lower.contains('cloudflare') ||
        lower.contains('nginx') ||
        lower.contains('ddos-guard') ||
        lower.contains('safeline') ||
        lower.contains('雷池') ||
        lower.contains('长亭') ||
        lower.contains('宝塔') ||
        lower.contains('btwaf');
  }

  /// 综合判定当前请求与响应是否允许触发静默无头 WebView 兜底
  static bool shouldAttemptWebViewFallback({
    required String url,
    String? method,
    required String rawResponse,
    bool onlyHeaders = false,
    bool toHex = false,
  }) {
    if (onlyHeaders || toHex) return false;
    final normMethod = (method ?? '').trim().toUpperCase();
    if (normMethod.isNotEmpty && normMethod != 'GET') return false;

    final uri = Uri.tryParse(url.trim());
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return false;
    }
    if (_skipStaticAssetRegex.hasMatch(uri.path)) return false;

    final extracted = _extractInspectPayload(rawResponse);
    final status = extracted.statusCode;
    // 明确 2xx/3xx 响应（如正常 HTML 页面）不走 WebView 兜底，避免把正常页面里的 CF 脚本引用误判为盾页
    if (status != null && status >= 200 && status < 400) return false;
    return isShieldOrStealthErrorPage(rawResponse);
  }

  /// 为主 Isolate 预取路径构建默认的异步无头 WebView 兜底执行器
  static Future<String> Function(String url, Map<String, dynamic> options)?
      defaultAsyncFallback({
    bool Function()? isCancelled,
    String? fallbackUa,
  }) {
    if (!(Platform.isAndroid || Platform.isIOS || Platform.isMacOS || Platform.isWindows)) {
      return null;
    }
    return (url, options) async {
      final cancelCompleter = Completer<void>();
      if (isCancelled?.call() ?? false) cancelCompleter.complete();
      final res = await HeadlessWebViewFetcher.fetchCodeByWebView(
        url,
        {
          ...options,
          'blockStaticAssets': true,
          'blockAdTrackers': true,
          'checkTime': options['checkTime'] ?? 350,
          'checkJs': options['checkJs'] ?? domReadyCheckJs,
        },
        cancelled: cancelCompleter.future,
        fallbackUa: fallbackUa,
      );
      return res.html;
    };
  }

  /// 同步通道（`__native_fetch_sync`）反爬 404/Cloudflare 无头 WebView 自动兜底
  static String tryResolveSync({
    required String url,
    String? method,
    Map<String, dynamic>? requestHeaders,
    required String rawResponse,
    required bool onlyHeaders,
    required bool toHex,
    required bool withHeaders,
    required bool withStatusCode,
    String? fallbackUa,
    bool Function()? isCancelled,
    String Function(String url, Map<String, dynamic> options)? webViewFetch,
  }) {
    if (webViewFetch == null || (isCancelled?.call() ?? false)) {
      return rawResponse;
    }
    if (!shouldAttemptWebViewFallback(
      url: url,
      method: method,
      rawResponse: rawResponse,
      onlyHeaders: onlyHeaders,
      toHex: toHex,
    )) {
      return rawResponse;
    }
    final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
    if (!_enterHostGuard(host)) return rawResponse;

    try {
      final wvHtml = webViewFetch(url, {
        if (requestHeaders != null && requestHeaders.isNotEmpty) 'headers': requestHeaders,
        if (fallbackUa != null && fallbackUa.isNotEmpty) 'ua': fallbackUa,
        'blockStaticAssets': true,
        'blockAdTrackers': true,
        'timeout': 20000,
        'checkTime': 350,
        'checkJs': domReadyCheckJs,
      });
      if (wvHtml.trim().isNotEmpty && !isShieldOrStealthErrorPage(wvHtml)) {
        _failedHostsAt.remove(host);
        if (withHeaders || withStatusCode) {
          return jsonEncode({
            'statusCode': 200,
            'code': 200,
            'headers': <String, dynamic>{},
            'body': wvHtml,
            'url': url,
          });
        }
        return wvHtml;
      }
      _markHostFailure(host);
    } catch (e) {
      _markHostFailure(host);
      debugPrint('[ShieldWebViewFallback] 同步兜底异常 ($url): $e');
    } finally {
      _inFlightHosts.remove(host);
    }
    return rawResponse;
  }

  /// 沙箱预取通道仅做纯 HTML 预取，不再触发无头 WebView 兜底。
  /// 预取只是性能优化；真正的规则 fetch/getResCode 需要过盾时再走按需兜底，
  /// 避免每次进入规则页都因基础 URL 403 额外启动 WebView 产生整页广告/图片流量。
  static Future<String> tryResolvePrefetch({
    required String url,
    Map<String, String>? requestHeaders,
    required String rawHtml,
    Duration timeout = const Duration(seconds: 22),
    Future<String> Function(String url, Map<String, dynamic> options)? webViewFallback,
  }) async {
    return rawHtml;
  }

  static bool _enterHostGuard(String host) {
    if (host.isEmpty) return false;
    if (_inFlightHosts.contains(host)) return false;
    final failedAt = _failedHostsAt[host];
    if (failedAt != null && DateTime.now().difference(failedAt) < _failureCooldown) {
      return false;
    }
    _inFlightHosts.add(host);
    return true;
  }

  static void _markHostFailure(String host) {
    if (host.isEmpty) return;
    if (_failedHostsAt.length >= 64) {
      _failedHostsAt.remove(_failedHostsAt.keys.first);
    }
    _failedHostsAt[host] = DateTime.now();
  }

  static ({int? statusCode, String body}) _extractInspectPayload(String raw) {
    final trimmed = raw.trimLeft();
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final body = decoded['body']?.toString();
          final rawCode = decoded['statusCode'] ?? decoded['code'];
          final code = rawCode is num ? rawCode.toInt() : int.tryParse(rawCode?.toString() ?? '');
          if (body != null) return (statusCode: code, body: body);
        }
      } catch (_) {}
    }
    return (statusCode: null, body: raw);
  }
}
