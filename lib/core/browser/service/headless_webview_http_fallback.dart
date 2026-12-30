import 'dart:convert';
import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../network/http_client.dart';
import '../../network/hybrid_cookie_bridge.dart';

/// 系统 WebView 返回空壳 DOM 时的一次性 HTTP 回退抓取辅助器（带 SSRF/OOM 防护与 Set-Cookie 合并）
class HeadlessWebviewHttpFallback {
  HeadlessWebviewHttpFallback._();

  static const int maxFallbackBytes = 4 * 1024 * 1024;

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

  static bool isDisallowedPrivateOrLoopbackHost(String rawHost) {
    final host = rawHost.trim().toLowerCase().replaceAll('[', '').replaceAll(']', '');
    if (host.isEmpty) return true;
    if (host == 'localhost' || host.endsWith('.localhost') || host.endsWith('.local')) return true;
    final ip = InternetAddress.tryParse(host);
    if (ip == null) return false;
    if (ip.isLoopback || ip.isLinkLocal || ip.isMulticast) return true;
    if (ip.type == InternetAddressType.IPv4) {
      final b = ip.rawAddress;
      if (b[0] == 0 || b[0] == 10 || b[0] == 127) return true;
      if (b[0] == 169 && b[1] == 254) return true;
      if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true;
      if (b[0] == 192 && b[1] == 168) return true;
    } else if (ip.type == InternetAddressType.IPv6) {
      final b = ip.rawAddress;
      if ((b[0] & 0xfe) == 0xfc) return true; // fc00::/7 ULA
    }
    return false;
  }

  static Future<({String html, String url, String cookie})?> fetch(
    String url,
    Map<String, String> headers, {
    required String fallbackUa,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https') || isDisallowedPrivateOrLoopbackHost(uri.host)) {
      return null;
    }
    final effectiveHeaders = <String, String>{...headers};
    if (!effectiveHeaders.keys.any((k) => k.toLowerCase() == 'user-agent')) {
      effectiveHeaders['User-Agent'] = fallbackUa;
    }
    final cookieKey = effectiveHeaders.keys.firstWhere((k) => k.toLowerCase() == 'cookie', orElse: () => 'Cookie');
    final savedCookie = HybridCookieBridge.instance.getMergedCookieForHost(uri.host);
    if (savedCookie.isNotEmpty) {
      effectiveHeaders[cookieKey] = HybridCookieBridge.mergeCookies(effectiveHeaders[cookieKey] ?? '', savedCookie);
    }
    try {
      final response = await AppHttpClient.instance.dio
          .get<List<int>>(
            url,
            options: Options(
              headers: effectiveHeaders,
              responseType: ResponseType.bytes,
              followRedirects: true,
              validateStatus: (s) => s != null && s >= 200 && s < 400,
            ),
          )
          .timeout(const Duration(seconds: 18));
      if (isDisallowedPrivateOrLoopbackHost(response.realUri.host)) return null;
      final bytes = response.data;
      if (bytes == null || bytes.isEmpty || bytes.length > maxFallbackBytes) return null;
      final body = utf8.decode(bytes, allowMalformed: true);
      if (body.trim().isEmpty) return null;
      final setCookies = response.headers['set-cookie'] ?? const <String>[];
      final setCookieHeader = setCookies.map((e) => e.split(';').first.trim()).where((e) => e.isNotEmpty).join('; ');
      final mergedCookie = setCookieHeader.isNotEmpty
          ? HybridCookieBridge.mergeCookies(effectiveHeaders[cookieKey] ?? '', setCookieHeader)
          : (effectiveHeaders[cookieKey] ?? '');
      debugPrint('[HikerBrowserService] WebView 空页面，已回退 HTTP fetch: $url -> len=${body.length}');
      return (html: body, url: response.realUri.toString(), cookie: mergedCookie);
    } catch (error) {
      debugPrint('[HikerBrowserService] WebView 空页面回退 HTTP 失败: $error');
      return null;
    }
  }
}
