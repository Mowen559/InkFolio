import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:native_dio_adapter/native_dio_adapter.dart';
import '../download/download_curl_fallback.dart';
import '../engine/hiker_github_mirror_router.dart';
import '../player/local_media_proxy_router.dart';
import 'hiker_virtual_protocol_resolver.dart';
import 'resilient_http_connector.dart';
import 'response_charset_decoder.dart';

typedef HttpTextFetchResult = ({String body, int? statusCode, String? error});

/// 移动端网络请求中枢 (统一管理 Header, CookieJar, Timeout, 证书穿透)
class AppHttpClient {
  static final AppHttpClient instance = AppHttpClient._init();
  late final Dio dio;
  late final Dio directDio = _createDirectDio();
  late final Dio? nativeDio = _createNativeDio();
  static int? _androidSdkInt;

  /// 记录 Android API 等级，确保低于 API 24（Android 7.0）的设备不触发 Cronet 原生适配器
  static void configureAndroidSdk(int sdkInt) {
    _androidSdkInt = sdkInt;
  }
  final CookieJar cookieJar = CookieJar();

  static const String defaultUa =
      'Mozilla/5.0 (Linux; Android 12; Pixel 6 Pro) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  static const String defaultDesktopUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36';

  static String get platformDefaultUa =>
      (Platform.isWindows || Platform.isMacOS || Platform.isLinux) ? defaultDesktopUa : defaultUa;

  /// 将海阔规则 UA 别名（mobile / pc / system / auto / MOBILE_UA / PC_UA）归一化为真实浏览器 User-Agent，
  /// 避免将字面量 "mobile" / "pc" 发送给源站触发 nginx / WAF 404/403 拦截。
  static String resolveUserAgent(String? rawUa, {bool? preferDesktopFallback}) {
    final fallback = preferDesktopFallback == true
        ? defaultDesktopUa
        : (preferDesktopFallback == false ? defaultUa : platformDefaultUa);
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

    // 忽略 SSL 证书自签或过期问题，并沿用快照后的真实系统代理（避免 libmpv 清空环境代理后失效）
    LocalMediaProxyRouter.instance.captureOriginalSystemProxy();
    if (dio.httpClientAdapter is IOHttpClientAdapter) {
      (dio.httpClientAdapter as IOHttpClientAdapter).createHttpClient = () {
        final client = HttpClient();
        client.findProxy = LocalMediaProxyRouter.instance.resolveProxyDirective;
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

  Dio? _createNativeDio() {
    if (kIsWeb || (!Platform.isAndroid && !Platform.isIOS && !Platform.isMacOS)) {
      return null;
    }
    if (Platform.isAndroid && _androidSdkInt != null && _androidSdkInt! < 24) {
      return null;
    }
    try {
      final client = Dio(
        BaseOptions(
          connectTimeout: const Duration(milliseconds: 10000),
          receiveTimeout: const Duration(milliseconds: 15000),
          headers: {
            'User-Agent': platformDefaultUa,
            'Accept': '*/*',
          },
        ),
      );
      client.httpClientAdapter = NativeAdapter();
      client.interceptors.add(CookieManager(cookieJar));
      return client;
    } catch (_) {
      return null;
    }
  }

  /// 解析海阔视界增强 URL: url;method;charset;{Header1@Val1&&Header2@Val2}
  static ({String url, String method, Map<String, String> headers}) parseHikerUrl(String rawUrl) {
    var u = rawUrl.trim();
    if (u.toLowerCase().startsWith('data:')) {
      return (url: u, method: 'GET', headers: <String, String>{});
    }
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

  /// 执行通用 GET/POST 文本抓取（失败时返回空串，内部复用高可用回退通道）
  Future<String> fetchText(
    String url, {
    String method = 'GET',
    Map<String, dynamic>? headers,
    dynamic data,
    int? timeoutMs,
    bool silent = false,
    bool direct = false,
  }) async {
    final res = await fetchTextDetailed(
      url,
      method: method,
      headers: headers,
      data: data,
      timeoutMs: timeoutMs,
      silent: silent,
      direct: direct,
    );
    return res.body;
  }

  /// 执行通用 GET/POST 文本抓取并返回结构化状态码与诊断错误信息
  Future<HttpTextFetchResult> fetchTextDetailed(
    String url, {
    String method = 'GET',
    Map<String, dynamic>? headers,
    dynamic data,
    int? timeoutMs,
    bool silent = false,
    bool direct = false,
  }) async {
    final parsedHiker = parseHikerUrl(url);
    final requestUrl = parsedHiker.url;
    if (HikerVirtualProtocolResolver.isVirtualProtocol(requestUrl)) {
      final vRes = await HikerVirtualProtocolResolver.resolve(requestUrl);
      if (vRes.handled) return (body: vRes.body, statusCode: 200, error: null);
    }
    final effectiveMethod = method != 'GET' ? method : parsedHiker.method;
    final effectiveHeaders = _buildEffectiveHeaders(headers, parsedHiker.headers);
    final isGithub = _isGithubUrl(requestUrl);
    final urlsToTry = _buildCandidateUrls(requestUrl, effectiveMethod, isGithub);
    final clients = direct
        ? [directDio, if (nativeDio != null) nativeDio!]
        : (isGithub
            ? [dio, directDio, if (nativeDio != null) nativeDio!]
            : [directDio, dio, if (nativeDio != null) nativeDio!]);

    int? lastStatusCode;
    String? lastError;

    for (final targetUrl in urlsToTry) {
      for (int ci = 0; ci < clients.length; ci++) {
        final isFirstOfMany = clients.length > 1 && ci == 0;
        final hopTimeoutMs = (isFirstOfMany && timeoutMs != null && timeoutMs > 6000)
            ? 6000
            : timeoutMs;
        final options = Options(
          method: effectiveMethod.toUpperCase(),
          responseType: ResponseType.plain,
          headers: effectiveHeaders,
          connectTimeout: hopTimeoutMs != null ? Duration(milliseconds: hopTimeoutMs) : null,
          sendTimeout: hopTimeoutMs != null ? Duration(milliseconds: hopTimeoutMs) : null,
          receiveTimeout: hopTimeoutMs != null ? Duration(milliseconds: hopTimeoutMs) : null,
          validateStatus: (status) => status != null && status > 0,
        );

        try {
          final response = await clients[ci].request<String>(
            targetUrl,
            data: data,
            options: options,
          );
          final body = response.data ?? '';
          lastStatusCode = response.statusCode;
          if (body.trim().isNotEmpty && !_isHtmlErrorPage(targetUrl, body)) {
            return (body: body, statusCode: response.statusCode, error: null);
          }
          lastError = response.statusCode != null
              ? 'HTTP ${response.statusCode} 空响应'
              : '服务端返回空响应';
        } on DioException catch (e) {
          final respData = e.response?.data?.toString();
          if (respData != null && respData.trim().isNotEmpty) {
            return (body: respData, statusCode: e.response?.statusCode, error: null);
          }
          lastStatusCode = e.response?.statusCode ?? lastStatusCode;
          lastError = _formatDioError(e);
          if (!silent && ci == clients.length - 1 && targetUrl == urlsToTry.last) {
            debugPrint('[AppHttpClient] fetchText 异常 ($url): $e');
          }
          if (e.response != null) break;
        } catch (e) {
          lastError = e.toString();
          if (!silent && ci == clients.length - 1 && targetUrl == urlsToTry.last) {
            debugPrint('[AppHttpClient] fetchText 异常 ($url): $e');
          }
        }
      }

      if (!direct) {
        final resilient = await _fetchViaResilientFallback(
          targetUrl: targetUrl,
          method: effectiveMethod,
          headers: effectiveHeaders,
          data: data,
          timeoutMs: timeoutMs,
        );
        if (resilient.body.trim().isNotEmpty) {
          return resilient;
        }
        lastStatusCode = resilient.statusCode ?? lastStatusCode;
        lastError ??= resilient.error;
      }

      if (effectiveMethod.toUpperCase() == 'GET') {
        final strHeaders = effectiveHeaders.map((k, v) => MapEntry(k, '$v'));
        final proxyUrl = direct ? null : _extractHttpProxyUrl(Uri.tryParse(targetUrl));
        final curlBody = await DownloadCurlFallback.runCurlText(
          targetUrl,
          headers: strHeaders,
          noProxy: direct || proxyUrl == null,
          proxyUrl: proxyUrl,
        );
        if (curlBody != null && curlBody.trim().isNotEmpty && !_isHtmlErrorPage(targetUrl, curlBody)) {
          return (body: curlBody, statusCode: 200, error: null);
        }
      }
    }

    return (body: '', statusCode: lastStatusCode, error: lastError);
  }

  static String? _extractHttpProxyUrl(Uri? uri) {
    if (uri == null) return null;
    final dir = LocalMediaProxyRouter.instance.resolveProxyDirective(uri).trim();
    if (!dir.startsWith('PROXY ')) return null;
    final hostPort = dir.substring(6).split(';').first.trim();
    if (hostPort.isEmpty) return null;
    return hostPort.contains('://') ? hostPort : 'http://$hostPort';
  }

  Map<String, dynamic> _buildEffectiveHeaders(
    Map<String, dynamic>? headers,
    Map<String, String> parsedHeaders,
  ) {
    final effectiveHeaders = Map<String, dynamic>.from(headers ?? {});
    parsedHeaders.forEach((k, v) {
      if (!effectiveHeaders.keys.any((key) => key.toLowerCase() == k.toLowerCase())) {
        effectiveHeaders[k] = v;
      }
    });
    final uaKey = effectiveHeaders.keys.firstWhere(
      (key) => key.toLowerCase() == 'user-agent',
      orElse: () => '',
    );
    if (uaKey.isEmpty) {
      effectiveHeaders['User-Agent'] = platformDefaultUa;
    } else {
      effectiveHeaders[uaKey] = resolveUserAgent(effectiveHeaders[uaKey]?.toString());
    }
    effectiveHeaders.putIfAbsent(
      'Accept',
      () => 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    );
    effectiveHeaders.putIfAbsent('Accept-Language', () => 'zh-CN,zh;q=0.9,en;q=0.8');
    return effectiveHeaders;
  }

  bool _isGithubUrl(String requestUrl) =>
      requestUrl.contains('raw.githubusercontent.com') ||
      requestUrl.contains('github.com') ||
      requestUrl.contains('gist.githubusercontent.com');

  List<String> _buildCandidateUrls(String requestUrl, String method, bool isGithub) {
    if (isGithub && method.toUpperCase() == 'GET') {
      return HikerGithubMirrorRouter.buildCandidateUrls(requestUrl);
    }
    return <String>[requestUrl];
  }

  bool _isHtmlErrorPage(String targetUrl, String body) {
    if (!targetUrl.contains('.js')) return false;
    final trimmedLeft = body.trimLeft();
    return trimmedLeft.startsWith('<!DOCTYPE') ||
        trimmedLeft.startsWith('<html') ||
        body.contains('<title>404: Not Found</title>') ||
        body.contains('403 Forbidden');
  }

  Future<HttpTextFetchResult> _fetchViaResilientFallback({
    required String targetUrl,
    required String method,
    required Map<String, dynamic> headers,
    dynamic data,
    int? timeoutMs,
  }) async {
    final uri = Uri.tryParse(targetUrl);
    if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) {
      return (body: '', statusCode: null, error: null);
    }
    final strHeaders = <String, String>{
      for (final entry in headers.entries)
        if (entry.value != null) entry.key: entry.value.toString(),
    };
    List<int>? bodyBytes;
    if (data is List<int>) {
      bodyBytes = data;
    } else if (data is String && data.isNotEmpty) {
      bodyBytes = utf8.encode(data);
    }
    final budgetMs = (timeoutMs ?? 12000).clamp(3500, 12000);
    final resp = await ResilientHttpConnector.send(
      uri: uri,
      method: method,
      headers: strHeaders,
      bodyBytes: bodyBytes,
      totalTimeout: Duration(milliseconds: budgetMs),
      followRedirects: true,
    );
    if (resp == null) {
      return (body: '', statusCode: null, error: null);
    }
    final decoded = ResponseCharsetDecoder.decodeBytes(
      resp.bytes,
      contentType: resp.headers['content-type'],
    );
    if (decoded.trim().isNotEmpty && !_isHtmlErrorPage(targetUrl, decoded)) {
      return (body: decoded, statusCode: resp.statusCode, error: null);
    }
    return (
      body: '',
      statusCode: resp.statusCode,
      error: 'HTTP ${resp.statusCode} 空响应',
    );
  }

  String _formatDioError(DioException e) {
    if (e.response?.statusCode != null) {
      return 'HTTP ${e.response!.statusCode}';
    }
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.sendTimeout:
        return '连接超时';
      case DioExceptionType.receiveTimeout:
        return '响应读取超时';
      case DioExceptionType.badCertificate:
        return 'SSL 证书校验失败';
      case DioExceptionType.connectionError:
        final inner = e.error;
        if (inner is HandshakeException) return 'TLS 握手失败';
        if (inner is SocketException) return '网络/DNS 连接失败';
        return '网络连接异常';
      default:
        return e.message?.trim().isNotEmpty == true ? e.message!.trim() : e.type.name;
    }
  }
}

/// 全局 dart:io HttpClient 覆盖：保留系统代理快照、穿透自签/过期 SSL 证书并默认注入 UA
class DeepCloudHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    final client = super.createHttpClient(context);
    client.findProxy = LocalMediaProxyRouter.instance.resolveProxyDirective;
    client.badCertificateCallback = (X509Certificate cert, String host, int port) => true;
    client.userAgent = AppHttpClient.defaultUa;
    client.connectionTimeout = const Duration(seconds: 10);
    return client;
  }
}
