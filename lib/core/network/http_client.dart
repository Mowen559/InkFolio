import 'package:dio/dio.dart';
import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';

/// 移动端网络请求中枢 (统一管理 Header, CookieJar, Timeout)
class AppHttpClient {
  static final AppHttpClient instance = AppHttpClient._init();
  late final Dio dio;
  final CookieJar cookieJar = CookieJar();

  static const String defaultUa =
      'Mozilla/5.0 (Linux; Android 12; Pixel 6 Pro) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

  AppHttpClient._init() {
    dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(milliseconds: 6000),
        receiveTimeout: const Duration(milliseconds: 8000),
        headers: {
          'User-Agent': defaultUa,
          'Accept': '*/*',
        },
      ),
    );
    dio.interceptors.add(CookieManager(cookieJar));
  }

  /// 执行通用 GET/POST 文本抓取 (海阔 fetch / request 底层支撑)
  Future<String> fetchText(
    String url, {
    String method = 'GET',
    Map<String, dynamic>? headers,
    dynamic data,
    int? timeoutMs,
  }) async {
    try {
      final options = Options(
        method: method.toUpperCase(),
        responseType: ResponseType.plain,
        headers: headers,
        sendTimeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
        receiveTimeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
      );

      final response = await dio.request<String>(
        url,
        data: data,
        options: options,
      );
      return response.data ?? '';
    } catch (e) {
      return '';
    }
  }
}
