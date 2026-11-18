import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'resilient_dns_resolver.dart';
import 'resilient_http_connector.dart';
import 'response_charset_decoder.dart';

/// 移动端网络请求中枢 (统一管理 Header, CookieJar, Timeout, 证书穿透)
class AppHttpClient {
  static final AppHttpClient instance = AppHttpClient._init();
  late final Dio dio;
  final CookieJar cookieJar = CookieJar();

  static const String defaultUa =
      'Mozilla/5.0 (Linux; Android 12; Pixel 6 Pro) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  static const String defaultDesktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  static String get platformDefaultUa =>
      (Platform.isWindows || Platform.isMacOS || Platform.isLinux) ? defaultDesktopUa : defaultUa;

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

    // 忽略 SSL 证书自签或过期问题，并共享 ResilientDnsResolver 已验证的健康 IP 缓存
    if (dio.httpClientAdapter is IOHttpClientAdapter) {
      (dio.httpClientAdapter as IOHttpClientAdapter).createHttpClient = () {
        final client = HttpClient();
        client.badCertificateCallback = (cert, host, port) => true;
        client.connectionFactory = (uri, proxyHost, proxyPort) {
          if (proxyHost != null && proxyHost.isNotEmpty && proxyPort != null) {
            return Socket.startConnect(proxyHost, proxyPort);
          }
          final healthyIp = ResilientDnsResolver.getPreferredHealthyIp(uri.host);
          if (healthyIp != null) {
            return ResilientHttpConnector.connectToIpWithSni(
              uri: uri,
              targetIp: healthyIp,
            );
          }
          final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
          return Socket.startConnect(uri.host, port).then((task) {
            if (uri.scheme != 'https') return task;
            return ConnectionTask.fromSocket(
              task.socket.then((s) => SecureSocket.secure(s, host: uri.host, onBadCertificate: (_) => true)),
              task.cancel,
            );
          });
        };
        return client;
      };
    }

    dio.interceptors.add(CookieManager(cookieJar));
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
  }) async {
    // 提纯海阔增强 URL 参数 (剥离 ;get;utf-8;{...} 并自动提纯 Headers 与 Method)
    final parsedHiker = parseHikerUrl(url);
    String requestUrl = parsedHiker.url;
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

    if (!effectiveHeaders.keys.any((key) => key.toLowerCase() == 'user-agent')) {
      effectiveHeaders['User-Agent'] = platformDefaultUa;
    }
    effectiveHeaders.putIfAbsent('Accept', () => 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8');
    effectiveHeaders.putIfAbsent('Accept-Language', () => 'zh-CN,zh;q=0.9,en;q=0.8');

    for (final targetUrl in urlsToTry) {
      try {
        final options = Options(
          method: effectiveMethod.toUpperCase(),
          responseType: ResponseType.bytes,
          headers: effectiveHeaders,
          connectTimeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
          sendTimeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
          receiveTimeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
          validateStatus: (status) => status != null && status > 0,
        );

        final response = await dio.request<List<int>>(
          targetUrl,
          data: data,
          options: options,
        );
        final rawBytes = response.data ?? const <int>[];
        final contentType = response.headers.value(Headers.contentTypeHeader);
        final body = ResponseCharsetDecoder.decodeBytes(
          rawBytes,
          contentType: contentType,
        );
        final isHtmlError = targetUrl.contains('.js') &&
            (body.trimLeft().startsWith('<!DOCTYPE') ||
             body.trimLeft().startsWith('<html') ||
             body.contains('<title>404: Not Found</title>') ||
             body.contains('403 Forbidden'));
        if (body.trim().isNotEmpty && !isHtmlError) {
          return body;
        }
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
