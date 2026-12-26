import 'dart:io';
import 'dart:math';

/// 临时本地环回 HTML 托管器（供 HeadlessWebViewFetcher 加载 data:text/html 使用）
///
/// 原因：Windows WebView2 的 `NavigateToString` 与 Android `loadDataWithBaseURL("about:blank")`
/// 会将文档置于非安全上下文（`window.isSecureContext === false`，`crypto.subtle === undefined`）
/// 且存在 opaque origin 限制。通过 `http://127.0.0.1:<port>/__ephemeral_html/<token>.html`
/// 加载可确保全平台 WebView 原生处于 Secure Context。
class LocalEphemeralHtmlHandler {
  LocalEphemeralHtmlHandler._();

  static const String routePrefix = '/__ephemeral_html/';
  static final Map<String, ({String html, DateTime expiresAt})> _entries = {};
  static final Random _rand = Random();
  static int _seq = 0;

  static String registerHtml(
    String html, {
    Duration ttl = const Duration(minutes: 2),
  }) {
    _evictExpired();
    while (_entries.length >= 64) {
      _entries.remove(_entries.keys.first);
    }
    _seq = (_seq + 1) & 0x7fffffff;
    final token =
        '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_${_seq.toRadixString(36)}_${_rand.nextInt(0xffff).toRadixString(36)}';
    _entries[token] = (html: html, expiresAt: DateTime.now().add(ttl));
    return token;
  }

  static void unregister(String? token) {
    if (token == null || token.isEmpty) return;
    _entries.remove(token);
  }

  static String buildLocalUrl(int port, String token, {String? rawUrl}) {
    var query = '';
    if (rawUrl != null) {
      final qIdx = rawUrl.indexOf('?');
      if (qIdx != -1) {
        final rawQ = rawUrl.substring(qIdx);
        final hIdx = rawQ.indexOf('#');
        query = hIdx != -1 ? rawQ.substring(0, hIdx) : rawQ;
      }
    }
    return 'http://127.0.0.1:$port$routePrefix$token.html$query';
  }

  /// 将脚本以最高优先级同步内联注入 HTML `<head>` 顶部，规避异步 `UserScript` 竞态
  static String injectHeadScript(String html, String scriptSource) {
    const scriptOpen = '<script>';
    const scriptClose = '</script>';
    final tag = '$scriptOpen$scriptSource$scriptClose';
    final headReg = RegExp(r'<head[^>]*>', caseSensitive: false);
    if (headReg.hasMatch(html)) {
      return html.replaceFirstMapped(headReg, (m) => '${m.group(0)}$tag');
    }
    return '$tag$html';
  }

  static Future<bool> tryHandle(HttpRequest request) async {
    final path = request.uri.path;
    if (!path.startsWith(routePrefix)) return false;

    final rawToken = path.substring(routePrefix.length);
    final token =
        rawToken.endsWith('.html') ? rawToken.substring(0, rawToken.length - 5) : rawToken;
    _evictExpired();
    final entry = _entries[token];
    if (entry == null) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return true;
    }

    request.response.statusCode = HttpStatus.ok;
    request.response.headers.set(
      HttpHeaders.contentTypeHeader,
      'text/html; charset=utf-8',
    );
    request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    request.response.headers.set('Access-Control-Allow-Origin', '*');
    request.response.write(entry.html);
    await request.response.close();
    return true;
  }

  static void _evictExpired() {
    final now = DateTime.now();
    _entries.removeWhere((_, entry) => entry.expiresAt.isBefore(now));
  }
}
