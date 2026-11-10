import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';

/// 移动端网络请求中枢 (统一管理 Header, CookieJar, Timeout, 证书穿透)
class AppHttpClient {
  static final AppHttpClient instance = AppHttpClient._init();
  late final Dio dio;
  final CookieJar cookieJar = CookieJar();

  static const String defaultUa =
      'Mozilla/5.0 (Linux; Android 12; Pixel 6 Pro) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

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

  /// 执行通用 GET/POST 文本抓取 (海阔 fetch / request 底层支撑，支持 silent 静默降级)
  Future<String> fetchText(
    String url, {
    String method = 'GET',
    Map<String, dynamic>? headers,
    dynamic data,
    int? timeoutMs,
    bool silent = false,
  }) async {
    try {
      final options = Options(
        method: method.toUpperCase(),
        responseType: ResponseType.plain,
        headers: headers,
        sendTimeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
        receiveTimeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
        validateStatus: (status) => status != null && status >= 200 && status < 400,
      );

      final response = await dio.request<String>(
        url,
        data: data,
        options: options,
      );
      return response.data ?? '';
    } catch (e) {
      if (!silent) {
        debugPrint('[AppHttpClient] fetchText 异常 ($url): $e');
      }
      return '';
    }
  }
}
