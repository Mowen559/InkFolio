import 'package:dio/dio.dart';
import '../player/local_media_proxy_router.dart';
import 'smart_proxy_policy.dart';

/// 基于三层分级策略、Happy Eyeballs 自适应与非幂等防重放守卫的统一 Dio 调度器
class SmartHttpExecutor {
  SmartHttpExecutor._();

  static List<Dio> buildOrderedClients({
    required Uri uri,
    required Dio directDio,
    required Dio proxyDio,
    Dio? nativeDio,
  }) {
    final router = LocalMediaProxyRouter.instance;
    final tier = SmartProxyPolicy.classifyUri(uri);
    final hasProxy = router.hasUsableSystemProxy(uri);
    final host = uri.host.toLowerCase();

    if (tier == SmartProxyTier.directOnly) {
      return [
        directDio,
        if (hasProxy) proxyDio,
        if (nativeDio != null) nativeDio,
      ];
    }

    if (tier == SmartProxyTier.proxyPrefer) {
      if (hasProxy) {
        return [proxyDio, if (nativeDio != null) nativeDio, directDio];
      }
      return [if (nativeDio != null) nativeDio, proxyDio, directDio];
    }

    final cached = router.getCachedUseProxy(host);
    if (cached == true) {
      if (hasProxy) {
        return [proxyDio, if (nativeDio != null) nativeDio, directDio];
      }
      return [if (nativeDio != null) nativeDio, proxyDio, directDio];
    }
    return [
      directDio,
      if (hasProxy) proxyDio,
      if (nativeDio != null) nativeDio,
    ];
  }

  static Future<Response<dynamic>> sendRequest({
    required String url,
    required Dio directDio,
    required Dio proxyDio,
    Dio? nativeDio,
    String method = 'GET',
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
    CancelToken? cancelToken,
    bool forceDirect = false,
  }) async {
    final router = LocalMediaProxyRouter.instance;
    await router.refreshSystemProxy();
    final uri = Uri.tryParse(url);
    if (uri == null || forceDirect) {
      return directDio.request<dynamic>(
        url,
        data: data,
        queryParameters: queryParameters,
        cancelToken: cancelToken,
        options: (options ?? Options()).copyWith(method: method.toUpperCase()),
      );
    }

    final effectiveMethod = (options?.method ?? method).toUpperCase();
    final host = uri.host.toLowerCase();
    final tier = SmartProxyPolicy.classifyUri(uri);
    final isIdempotent = SmartProxyPolicy.isIdempotentMethod(effectiveMethod);
    final hasProxy = router.hasUsableSystemProxy(uri);
    final cached = router.getCachedUseProxy(host);
    final baseOpts = (options ?? Options()).copyWith(
      method: effectiveMethod,
      validateStatus: options?.validateStatus ?? ((status) => status != null && status > 0),
    );

    if (isIdempotent &&
        tier == SmartProxyTier.adaptive &&
        cached == null &&
        hasProxy) {
      final proxyClient = proxyDio;
      try {
        final raced = await router.openAdaptive<Response<dynamic>>(
          uri: uri,
          open: ({required bool direct}) {
            final target = direct ? directDio : proxyClient;
            return target.request<dynamic>(
              url,
              data: data,
              queryParameters: queryParameters,
              cancelToken: cancelToken,
              options: baseOpts,
            );
          },
          statusCodeOf: (r) => r.statusCode ?? 0,
          discardResponse: (_) {},
        );
        return raced.response;
      } catch (_) {
        // 若竞速双路均抛异常，由下方有序链路兜底（含 Android nativeDio）
      }
    }

    final clients = buildOrderedClients(
      uri: uri,
      directDio: directDio,
      proxyDio: proxyDio,
      nativeDio: nativeDio,
    );

    Response<dynamic>? fallbackBlocked;
    for (int i = 0; i < clients.length; i++) {
      final client = clients[i];
      final usedProxy = !identical(client, directDio);
      final isLast = i == clients.length - 1;
      try {
        final resp = await client.request<dynamic>(
          url,
          data: data,
          queryParameters: queryParameters,
          cancelToken: cancelToken,
          options: baseOpts,
        );
        final code = resp.statusCode ?? 0;
        final isBlocked = isIdempotent && SmartProxyPolicy.isBlockedStatusOrHtml(code);
        if (!isBlocked) {
          if (code >= 200 && code < 400 && tier != SmartProxyTier.directOnly) {
            router.rememberHostRoute(host, useProxy: usedProxy);
          }
          return resp;
        }
        fallbackBlocked ??= resp;
        router.invalidateHost(host);
        if (isLast) return fallbackBlocked;
      } catch (e) {
        if (e is DioException && e.type == DioExceptionType.cancel) rethrow;
        if (!isIdempotent && !SmartProxyPolicy.canRetryWriteAfterFailure(e)) {
          rethrow;
        }
        if (usedProxy) {
          router.invalidateHost(host);
        }
        if (isLast) {
          if (fallbackBlocked != null) return fallbackBlocked;
          rethrow;
        }
      }
    }
    if (fallbackBlocked != null) return fallbackBlocked;
    throw DioException(requestOptions: RequestOptions(path: url));
  }

  static Future<HttpTextFetchResult> fetchText({
    required String requestUrl,
    required List<String> urlsToTry,
    required String method,
    required Map<String, dynamic> headers,
    required dynamic data,
    required int? timeoutMs,
    required bool silent,
    required bool direct,
    required Dio directDio,
    required Dio proxyDio,
    Dio? nativeDio,
    required bool Function(String targetUrl, String body) isHtmlErrorPage,
    required String Function(DioException e) formatDioError,
    required Future<HttpTextFetchResult> Function({
      required String targetUrl,
      required String method,
      required Map<String, dynamic> headers,
      dynamic data,
      int? timeoutMs,
    }) resilientFallback,
    required Future<String?> Function(String targetUrl, {Map<String, String> headers, bool noProxy, String? proxyUrl}) curlTextFallback,
    required String? Function(Uri? uri) extractHttpProxyUrl,
  }) async {
    final router = LocalMediaProxyRouter.instance;
    if (!direct) {
      await router.refreshSystemProxy();
    }
    final upperMethod = method.toUpperCase();
    final isIdempotent = SmartProxyPolicy.isIdempotentMethod(upperMethod);
    int? lastStatusCode;
    String? lastError;

    for (final targetUrl in urlsToTry) {
      final targetUri = Uri.tryParse(targetUrl);
      final targetHost = targetUri?.host.toLowerCase() ?? '';
      if (!direct &&
          targetUri != null &&
          isIdempotent &&
          SmartProxyPolicy.classifyUri(targetUri) == SmartProxyTier.adaptive &&
          router.getCachedUseProxy(targetHost) == null &&
          router.hasUsableSystemProxy(targetUri)) {
        try {
          final raced = await router.openAdaptive<Response<String>>(
            uri: targetUri,
            open: ({required bool direct}) => (direct ? directDio : proxyDio).request<String>(
              targetUrl,
              data: data,
              options: _plainOptions(upperMethod, headers, timeoutMs),
            ),
            statusCodeOf: (r) => r.statusCode ?? 0,
            discardResponse: (_) {},
          );
          final body = raced.response.data ?? '';
          lastStatusCode = raced.response.statusCode;
          if (body.trim().isNotEmpty &&
              !isHtmlErrorPage(targetUrl, body) &&
              !SmartProxyPolicy.isBlockedStatusOrHtml(lastStatusCode, targetUrl: targetUrl, body: body)) {
            return (body: body, statusCode: lastStatusCode, error: null);
          }
        } catch (_) {}
      }

      final clients = direct || targetUri == null
          ? [directDio, if (!direct && nativeDio != null) nativeDio]
          : buildOrderedClients(
              uri: targetUri,
              directDio: directDio,
              proxyDio: proxyDio,
              nativeDio: nativeDio,
            );

      for (int ci = 0; ci < clients.length; ci++) {
        final isFirstOfMany = clients.length > 1 && ci == 0;
        final hopTimeoutMs = (isFirstOfMany && timeoutMs != null && timeoutMs > 6000) ? 6000 : timeoutMs;
        try {
          final response = await clients[ci].request<String>(
            targetUrl,
            data: data,
            options: _plainOptions(upperMethod, headers, hopTimeoutMs),
          );
          final body = response.data ?? '';
          lastStatusCode = response.statusCode;
          final blocked = SmartProxyPolicy.isBlockedStatusOrHtml(
            lastStatusCode,
            targetUrl: targetUrl,
            body: body,
          );
          if (body.trim().isNotEmpty && !isHtmlErrorPage(targetUrl, body) && !blocked) {
            if (!direct && targetHost.isNotEmpty) {
              router.rememberHostRoute(targetHost, useProxy: !identical(clients[ci], directDio));
            }
            return (body: body, statusCode: response.statusCode, error: null);
          }
          if (blocked && targetHost.isNotEmpty) router.invalidateHost(targetHost);
          lastError = response.statusCode != null ? 'HTTP ${response.statusCode} 空响应' : '服务端返回空响应';
        } on DioException catch (e) {
          final respData = e.response?.data?.toString();
          final respCode = e.response?.statusCode;
          if (respData != null &&
              respData.trim().isNotEmpty &&
              !SmartProxyPolicy.isBlockedStatusOrHtml(respCode, targetUrl: targetUrl, body: respData)) {
            return (body: respData, statusCode: respCode, error: null);
          }
          lastStatusCode = respCode ?? lastStatusCode;
          lastError = formatDioError(e);
          if (!isIdempotent && !SmartProxyPolicy.canRetryWriteAfterFailure(e)) break;
        } catch (e) {
          lastError = e.toString();
        }
      }

      if (!direct) {
        final resilient = await resilientFallback(
          targetUrl: targetUrl,
          method: method,
          headers: headers,
          data: data,
          timeoutMs: timeoutMs,
        );
        if (resilient.body.trim().isNotEmpty) return resilient;
        lastStatusCode = resilient.statusCode ?? lastStatusCode;
        lastError ??= resilient.error;
      }

      if (upperMethod == 'GET') {
        final strHeaders = headers.map((k, v) => MapEntry(k, '$v'));
        final proxyUrl = direct ? null : extractHttpProxyUrl(targetUri);
        final curlBody = await curlTextFallback(
          targetUrl,
          headers: strHeaders,
          noProxy: direct || proxyUrl == null,
          proxyUrl: proxyUrl,
        );
        if (curlBody != null && curlBody.trim().isNotEmpty && !isHtmlErrorPage(targetUrl, curlBody)) {
          return (body: curlBody, statusCode: 200, error: null);
        }
      }
    }

    return (body: '', statusCode: lastStatusCode, error: lastError);
  }

  static Options _plainOptions(String method, Map<String, dynamic> headers, int? timeoutMs) =>
      Options(
        method: method,
        responseType: ResponseType.plain,
        headers: headers,
        connectTimeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
        sendTimeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
        receiveTimeout: timeoutMs != null ? Duration(milliseconds: timeoutMs) : null,
        validateStatus: (status) => status != null && status > 0,
      );
}
