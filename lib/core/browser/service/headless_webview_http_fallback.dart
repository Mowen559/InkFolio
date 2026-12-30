import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../network/http_client.dart';
import '../../network/hybrid_cookie_bridge.dart';

/// 系统 WebView 返回空壳 DOM 时的一次性 HTTP 回退抓取辅助器
class HeadlessWebviewHttpFallback {
  HeadlessWebviewHttpFallback._();

  static bool isEffectivelyEmptyHtml(String? html) {
    final compact = (html ?? '').replaceAll(RegExp(r'\s+'), '').toLowerCase();
    if (compact.isEmpty) return true;
    const shells = <String>{
      '<html><head></head><body></body></html>',
      '<html><body></body></html>',
      '<html></html>',
      '<head></head><body></body>',
    };
    if (shells.contains(compact)) return true;
    return compact.length <= 64 && compact.startsWith('<html') && compact.contains('<body></body>');
  }

  static Future<({String html, String url, String cookie})?> fetch(
    String url,
    Map<String, String> headers, {
    required String fallbackUa,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || uri.host.isEmpty) {
      return null;
    }
    final effectiveHeaders = <String, String>{...headers};
    if (!effectiveHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      effectiveHeaders['User-Agent'] = fallbackUa;
    }
    if (!effectiveHeaders.keys.any((k) => k.toLowerCase() == 'cookie')) {
      final savedCookie = HybridCookieBridge.instance.getMergedCookieForHost(uri.host);
      if (savedCookie.isNotEmpty) effectiveHeaders['Cookie'] = savedCookie;
    }
    try {
      final response = await AppHttpClient.instance.directDio
          .get<String>(
            url,
            options: Options(
              headers: effectiveHeaders,
              responseType: ResponseType.plain,
              followRedirects: true,
              validateStatus: (s) => s != null && s >= 200 && s < 400,
            ),
          )
          .timeout(const Duration(seconds: 18));
      final body = response.data ?? '';
      if (body.trim().isEmpty) return null;
      final cookie = effectiveHeaders.entries
          .firstWhere((e) => e.key.toLowerCase() == 'cookie', orElse: () => const MapEntry('Cookie', ''))
          .value;
      debugPrint('[HikerBrowserService] WebView 空页面，已回退 HTTP fetch: $url -> len=${body.length}');
      return (html: body, url: response.realUri.toString(), cookie: cookie);
    } catch (error) {
      debugPrint('[HikerBrowserService] WebView 空页面回退 HTTP 失败: $error');
      return null;
    }
  }
}
