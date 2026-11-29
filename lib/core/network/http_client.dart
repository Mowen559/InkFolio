import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'hiker_virtual_protocol_resolver.dart';

/// 移动端网络请求中枢 (统一管理 Header, CookieJar, Timeout, 证书穿透)
class AppHttpClient {
  static final AppHttpClient instance = AppHttpClient._init();
  late final Dio dio;
  late final Dio directDio = _createDirectDio();
  final CookieJar cookieJar = CookieJar();

  static const String defaultUa =
      'Mozilla/5.0 (Linux; Android 12; Pixel 6 Pro) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  static const String defaultDesktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  static String get platformDefaultUa =>
      (Platform.isWindows || Platform.isMacOS || Platform.isLinux) ? defaultDesktopUa : defaultUa;

  /// 将海阔规则 UA 别名（mobile / pc / system / auto / MOBILE_UA / PC_UA）归一化为真实浏览器 User-Agent，
  /// 避免将字面量 "mobile" / "pc" 发送给源站触发 nginx / WAF 404/403 拦截。
  static String resolveUserAgent(String? rawUa, {bool preferDesktopFallback = false}) {
    final fallback = preferDesktopFallback ? defaultDesktopUa : platformDefaultUa;
    final trimmed = rawUa?.trim() ?? '';
    if (trimmed.isEmpty) return fallback;
    switch (trimmed.toLowerCase()) {
      case 'mobile':
      case 'mobile_ua':
      case 'phone':
      case 'android':
        return defaultUa;
      case 'pc':
      case 'pc_ua':
      case 'desktop':
      case 'windows':
        return defaultDesktopUa;
      case 'system':
      case 'auto':
      case 'default':
        return fallback;
      default:
        return trimmed;
    }
  }

  AppHttpClient._init() {
    dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(milliseconds: 10000),
        receiveTimeout: const Duration(milliseconds: 15000),
        headers: {
          'User-Agent': defaultUa,
          'Accept': '*/*',
        },
      ),
    );

    // 忽略 SSL 证书自签或过期问题 (影视与海阔生态抓取必备)
    if (dio.httpClientAdapter is IOHttpClientAdapter) {
      (dio.httpClientAdapter as IOHttpClientAdapter).createHttpClient = () {
        final client = HttpClient();
        client.badCertificateCallback = (cert, host, port) => true;
        return client;
      };
    }

    dio.interceptors.add(CookieManager(cookieJar));
  }

  Dio _createDirectDio() {
    final direct = Dio(
      BaseOptions(
        connectTimeout: const Duration(milliseconds: 6000),
        receiveTimeout: const Duration(milliseconds: 10000),
        headers: {
          'User-Agent': platformDefaultUa,
          'Accept': '*/*',
        },
      ),
    );
    if (direct.httpClientAdapter is IOHttpClientAdapter) {
      (direct.httpClientAdapter as IOHttpClientAdapter).createHttpClient = () {
        final client = HttpClient();
        client.findProxy = (uri) => 'DIRECT';
        client.badCertificateCallback = (cert, host, port) => true;
        return client;
      };
    }
    return direct;
  }

  /// 解析海阔视界增强 URL: url;method;charset;{Header1@Val1&&Header2@Val2}
  static ({String url, String method, Map<String, String> headers}) parseHikerUrl(String rawUrl) {
    var u = rawUrl.trim();
    if (u.contains('#')) {
      u = u.split('#')[0].trim();
    }
    final semicolonIdx = u.indexOf(';');
    if (semicolonIdx == -1) {
      return (url: u, method: 'GET', headers: <String, String>{});
    }

    final pureUrl = u.substring(0, semicolonIdx).trim();
    final paramsPart = u.substring(semicolonIdx + 1).trim();

    String method = 'GET';
    final parsedHeaders = <String, String>{};

    final headerMatch = RegExp(r'\{([^}]+)\}').firstMatch(paramsPart);
    if (headerMatch != null) {
      final headerContent = headerMatch.group(1)!;
      final headerPairs = headerContent.split('&&');
      for (final pair in headerPairs) {
        final atIdx = pair.indexOf('@');
        if (atIdx != -1) {
          final k = pair.substring(0, atIdx).trim();
          final v = pair.substring(atIdx + 1).trim();
          if (k.isNotEmpty && v.isNotEmpty) {
            parsedHeaders[k] = v;
          }
        }
      }
    }

    final requestDirective = paramsPart.split(';').first.trim().toLowerCase();
    if (requestDirective == 'post') {
      method = 'POST';
    }

    return (url: pureUrl, method: method, headers: parsedHeaders);
  }

  /// 执行通用 GET/POST 文本抓取 (海阔 fetch / request 底层支撑，支持 silent 静默降级与 GitHub 镜像智能容错)
  Future<String> fetchText(
    String url, {
    String method = 'GET',
    Map<String, dynamic>? headers,
    dynamic data,
    int? timeoutMs,
    bool silent = false,
    bool direct = false,
  }) async {
    // 提纯海阔增强 URL 参数 (剥离 ;get;utf-8;{...} 并自动提纯 Headers 与 Method)
    final parsedHiker = parseHikerUrl(url);
    String requestUrl = parsedHiker.url;
    if (HikerVirtualProtocolResolver.isVirtualProtocol(requestUrl)) {
      final vRes = await HikerVirtualProtocolResolver.resolve(requestUrl);
      if (vRes.handled) return vRes.body;
    }
    String effectiveMethod = method != 'GET' ? method : parsedHiker.method;
    final effectiveHeaders = Map<String, dynamic>.from(headers ?? {});
    parsedHiker.headers.forEach((k, v) {
      if (!effectiveHeaders.keys.any((key) => key.toLowerCase() == k.toLowerCase())) {
        effectiveHeaders[k] = v;
      }
    });

    final isGithub = requestUrl.contains('raw.githubusercontent.com') ||
        requestUrl.contains('github.com') ||
        requestUrl.contains('gist.githubusercontent.com');

    final urlsToTry = <String>[requestUrl];
    if (isGithub && method.toUpperCase() == 'GET') {
      String rawTargetUrl = requestUrl;
      for (final prefix in [
        'https://ghproxy.net/',
        'https://mirror.ghproxy.com/',
        'https://gh-proxy.com/',
        'https://ghproxy.cn/',
      ]) {
        if (rawTargetUrl.startsWith(prefix)) {
          rawTargetUrl = rawTargetUrl.substring(prefix.length);
          break;
        }
      }
      urlsToTry.insert(0, 'https://ghproxy.net/$rawTargetUrl');
      urlsToTry.add('https://mirror.ghproxy.com/$rawTargetUrl');
      urlsToTry.add('https://gh-proxy.com/$rawTargetUrl');
    }

    final uaKey = effectiveHeaders.keys.firstWhere(
      (key) => key.toLowerCase() == 'user-agent',
      orElse: () => '',
    );
    if (uaKey.isEmpty) {
      effectiveHeaders['User-Agent'] = platformDefaultUa;
    } else {
      effectiveHeaders[uaKey] = resolveUserAgent(effectiveHeaders[uaKey]?.toString());
    }
    effectiveHeaders.putIfAbsent('Accept', () => 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8');
    effectiveHeaders.putIfAbsent('Accept-Language', () => 'zh-CN,zh;q=0.9,en;q=0.8');

    for (final targetUrl in urlsToTry) {
      try {
        final options = Options(
          method: effectiveMethod.toUpperCase(),
          responseType: ResponseType.plain,
          headers: effectiveHeaders,
          connectTimeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
          sendTimeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
          receiveTimeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
          validateStatus: (status) => status != null && status > 0,
        );

        final clients = direct ? [directDio] : (isGithub ? [dio, directDio] : [directDio, dio]);
        DioException? lastDioError;
        for (int ci = 0; ci < clients.length; ci++) {
          try {
            final response = await clients[ci].request<String>(
              targetUrl,
              data: data,
              options: options,
            );
            final body = response.data ?? '';
            final isHtmlError = targetUrl.contains('.js') &&
                (body.trimLeft().startsWith('<!DOCTYPE') ||
                 body.trimLeft().startsWith('<html') ||
                 body.contains('<title>404: Not Found</title>') ||
                 body.contains('403 Forbidden'));
            if (body.trim().isNotEmpty && !isHtmlError) {
              return body;
            }
            break;
          } on DioException catch (e) {
            final respData = e.response?.data?.toString();
            if (respData != null && respData.isNotEmpty) {
              return respData;
            }
            lastDioError = e;
            // 仅在网络/TLS 握手/代理异常且无响应时尝试直连兜底
            if (e.response != null || ci == clients.length - 1) {
              rethrow;
            }
          }
        }
        if (lastDioError != null) throw lastDioError;
      } on DioException catch (e) {
        final respData = e.response?.data?.toString();
        if (respData != null && respData.isNotEmpty) {
          return respData;
        }
        if (!silent && targetUrl == urlsToTry.last) {
          debugPrint('[AppHttpClient] fetchText 异常 ($url): $e');
        }
      } catch (e) {
        if (!silent && targetUrl == urlsToTry.last) {
          debugPrint('[AppHttpClient] fetchText 异常 ($url): $e');
        }
      }
    }
    return '';
  }
}
