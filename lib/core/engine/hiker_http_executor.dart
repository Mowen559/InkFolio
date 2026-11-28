import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../network/http_client.dart';
import '../network/hybrid_cookie_bridge.dart';
import '../network/response_charset_decoder.dart';
import 'hiker_github_mirror_router.dart';
import 'hiker_network_bridge.dart';

/// 纯 Dart 高性能海阔网络执行器 (零 curl 依赖 / Keep-Alive 连接复用 / 真并发 batchFetch)
/// 完整支持海阔全选项：redirect:false、onlyHeaders、withHeaders、withStatusCode、toHex、全 HTTP 方法。
class HikerHttpExecutor {
  HikerHttpExecutor._();
  static final HikerHttpExecutor instance = HikerHttpExecutor._();

  HttpClient? _sharedClient;
  HttpClient? _directFallbackClient;
  final Map<String, int> _consecutiveHostFailures = {};
  static const int _hostBreakerThreshold = 3;

  HttpClient get _client => _sharedClient ??= _buildClient(direct: false);
  HttpClient get _directClient => _directFallbackClient ??= _buildClient(direct: true);

  static HttpClient _buildClient({required bool direct}) {
    final client = HttpClient();
    if (direct) client.findProxy = (_) => 'DIRECT';
    client.badCertificateCallback = (_, __, ___) => true;
    client.autoUncompress = true;
    client.idleTimeout = const Duration(seconds: 20);
    client.maxConnectionsPerHost = 16;
    return client;
  }

  /// 清理域名连续失败计数（测试或手动重试前复位）
  void resetHostFailureCount(String host) {
    final lower = host.trim().toLowerCase();
    if (lower.isEmpty) return;
    _consecutiveHostFailures.remove(lower);
    HikerNetworkBridge.resetHostFailure(lower);
  }

  bool _recordFailureAndShouldTrip(String host, {bool isGithub = false}) {
    if (isGithub || host.isEmpty) return false;
    final lower = host.toLowerCase();
    final next = (_consecutiveHostFailures[lower] ?? 0) + 1;
    _consecutiveHostFailures[lower] = next;
    if (next >= _hostBreakerThreshold) {
      HikerNetworkBridge.recordHostFailure(lower, 10000);
      return true;
    }
    return false;
  }

  /// 执行单个海阔 HTTP 请求，返回正文字符串或带头部的 JSON 载荷
  Future<String> executeFetch({
    required String rawUrl,
    String? method,
    Map<String, dynamic>? headers,
    dynamic body,
    int? timeoutMs,
    bool withHeaders = false,
    bool withStatusCode = false,
    bool onlyHeaders = false,
    bool redirect = true,
    bool toHex = false,
    String? fallbackUa,
    String? ruleTitle,
    String? preloadedCookie,
    String? explicitCharset,
  }) async {
    final cleaned = HikerNetworkBridge.cleanHikerFetchRequest(
      rawUrl,
      explicitMethod: method,
      explicitHeaders: headers,
    );
    final cleanUrl = cleaned.cleanUrl;
    final wantMeta = withHeaders || withStatusCode || onlyHeaders;
    if (cleanUrl.isEmpty || (!cleanUrl.startsWith('http://') && !cleanUrl.startsWith('https://'))) {
      return wantMeta ? _errorMeta(cleanUrl) : '';
    }

    final uri = Uri.tryParse(cleanUrl);
    final host = uri?.host.toLowerCase() ?? '';
    final isGithub = cleanUrl.contains('raw.githubusercontent.com') ||
        cleanUrl.contains('github.com') ||
        cleanUrl.contains('gist.githubusercontent.com');
    if (!isGithub && host.isNotEmpty && HikerNetworkBridge.isHostBlocked(host)) {
      return wantMeta ? _errorMeta(cleanUrl) : '';
    }

    final reqMethod = (onlyHeaders && (method == null || method.trim().isEmpty))
        ? 'HEAD'
        : cleaned.method;
    final candidates = HikerGithubMirrorRouter.buildCandidateUrls(cleanUrl);
    final baseTimeoutMs = (timeoutMs ?? 12000).clamp(1500, 35000);
    final perAttemptTimeout = candidates.length > 1
        ? Duration(milliseconds: baseTimeoutMs.clamp(1500, 4000))
        : Duration(milliseconds: baseTimeoutMs);

    Future<String?> runAttempt(String url, {bool meta = false}) => _sendSingle(
          url: url,
          method: reqMethod,
          headers: cleaned.headers,
          body: body,
          timeout: perAttemptTimeout,
          redirect: redirect,
          onlyHeaders: onlyHeaders,
          toHex: toHex,
          wantMeta: meta,
          fallbackUa: fallbackUa,
          ruleTitle: ruleTitle,
          preloadedCookie: preloadedCookie,
          explicitCharset: cleaned.charset,
        );

    if (candidates.length > 1 && reqMethod == 'GET' && !onlyHeaders && !wantMeta) {
      final raced = await HikerGithubMirrorRouter.raceGet(
        candidates: candidates,
        send: (u) => runAttempt(u),
      );
      if (raced != null) return raced;
    }

    for (final candidate in candidates) {
      final result = await runAttempt(candidate, meta: wantMeta);
      if (result != null) {
        HikerGithubMirrorRouter.rememberWinner(candidate);
        return result;
      }
      HikerGithubMirrorRouter.markFailed(candidate);
    }
    return wantMeta ? _errorMeta(cleanUrl) : '';
  }

  /// 真并发批量抓取 (对齐海阔 batchFetch / bf，内置并发池限流，严格保序)
  Future<List<String>> executeBatch(
    List<Map<String, dynamic>> tasks, {
    int maxConcurrency = 10,
    String? fallbackUa,
    String? ruleTitle,
    String? preloadedCookie,
    String? explicitCharset,
  }) async {
    if (tasks.isEmpty) return const [];
    final results = List<String>.filled(tasks.length, '');
    final concurrency = maxConcurrency.clamp(1, 20);
    int nextIndex = 0;

    Future<void> worker() async {
      while (true) {
        final idx = nextIndex++;
        if (idx >= tasks.length) return;
        final task = tasks[idx];
        final rawUrl = task['url']?.toString() ?? '';
        if (rawUrl.trim().isEmpty) {
          results[idx] = '';
          continue;
        }
        final opts = task['options'] is Map
            ? Map<String, dynamic>.from(task['options'] as Map)
            : task;
        try {
          results[idx] = await executeFetch(
            rawUrl: rawUrl,
            method: opts['method']?.toString(),
            headers: opts['headers'] is Map
                ? Map<String, dynamic>.from(opts['headers'] as Map)
                : null,
            body: opts['body'],
            timeoutMs: opts['timeout'] is num ? (opts['timeout'] as num).toInt() : null,
            withHeaders: opts['withHeaders'] == true,
            withStatusCode: opts['withStatusCode'] == true,
            onlyHeaders: opts['onlyHeaders'] == true,
            redirect: opts['redirect'] != false,
            toHex: opts['toHex'] == true,
            fallbackUa: fallbackUa,
            ruleTitle: ruleTitle,
            preloadedCookie: preloadedCookie,
          );
        } catch (_) {
          results[idx] = '';
        }
      }
    }

    final workerCount = tasks.length < concurrency ? tasks.length : concurrency;
    await Future.wait(List.generate(workerCount, (_) => worker()));
    return results;
  }

  Future<String?> _sendSingle({
    required String url,
    required String method,
    required Map<String, dynamic> headers,
    required dynamic body,
    required Duration timeout,
    required bool redirect,
    required bool onlyHeaders,
    required bool toHex,
    required bool wantMeta,
    String? fallbackUa,
    String? ruleTitle,
    String? preloadedCookie,
    String? explicitCharset,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    final isGithub = url.contains('github.com') || url.contains('githubusercontent.com');

    for (int attempt = 0; attempt < 2; attempt++) {
      final useDirect = attempt > 0;
      try {
        final req = await (useDirect ? _directClient : _client)
            .openUrl(method, uri)
            .timeout(timeout);
      req.followRedirects = redirect;
      req.maxRedirects = redirect ? 8 : 0;

      bool hasUa = false;
      bool hasCookie = false;
      String? explicitCookie;
      String contentType = '';
      headers.forEach((k, v) {
        final lower = k.toLowerCase();
        if (lower == 'user-agent') {
          hasUa = true;
          req.headers.set(k, AppHttpClient.resolveUserAgent(v.toString()));
          return;
        }
        if (lower == 'cookie') {
          hasCookie = true;
          explicitCookie = v.toString();
        }
        if (lower == 'content-type') contentType = v.toString().toLowerCase();
        req.headers.set(k, v.toString());
      });

      if (!hasUa) {
        final boundUa = uri.host.isNotEmpty
            ? HybridCookieBridge.instance.getBoundUaForHost(uri.host)
            : null;
        final resolvedUa = (boundUa != null && boundUa.isNotEmpty)
            ? boundUa
            : ((fallbackUa != null && fallbackUa.trim().isNotEmpty)
                ? AppHttpClient.resolveUserAgent(fallbackUa.trim())
                : AppHttpClient.platformDefaultUa);
        req.headers.set(HttpHeaders.userAgentHeader, resolvedUa);
      }
      final String activeDomainCookie = uri.host.isNotEmpty
          ? HybridCookieBridge.instance.getMergedCookieForHost(
              uri.host.toLowerCase(),
              ruleTitle: ruleTitle,
              preloadedCookie: preloadedCookie,
            )
          : (preloadedCookie ?? '');

      final expCookie = explicitCookie;
      if (hasCookie && expCookie != null && expCookie.isNotEmpty) {
        if (activeDomainCookie.isNotEmpty) {
          final augmentedCookie = HybridCookieBridge.mergeCookies(
            activeDomainCookie,
            expCookie,
          );
          req.headers.set(HttpHeaders.cookieHeader, augmentedCookie);
        }
      } else if (activeDomainCookie.isNotEmpty) {
        req.headers.set(HttpHeaders.cookieHeader, activeDomainCookie);
      }

      if (body != null && method != 'GET' && method != 'HEAD') {
        final encodedBody = _encodeBody(body, contentType);
        if (contentType.isEmpty && body is Map) {
          req.headers.set(HttpHeaders.contentTypeHeader, 'application/x-www-form-urlencoded; charset=utf-8');
        }
        req.add(utf8.encode(encodedBody));
      }

      final resp = await req.close().timeout(timeout);
      final respHeaders = <String, String>{};
      final setCookies = <String>[];
      resp.headers.forEach((name, values) {
        final lower = name.toLowerCase();
        if (lower == 'set-cookie') {
          setCookies.addAll(values);
        } else {
          respHeaders[lower] = values.join(', ');
        }
      });
      if (setCookies.isNotEmpty) {
        final joinedCookies = setCookies.join('; ');
        respHeaders['set-cookie'] = joinedCookies;
        if (uri.host.isNotEmpty) {
          HybridCookieBridge.instance.saveCookie(
            uri.host.toLowerCase(),
            joinedCookies,
            ruleTitle: ruleTitle,
          );
        }
      }

      final finalUrl = resp.redirects.isNotEmpty
          ? uri.resolveUri(resp.redirects.last.location).toString()
          : url;

      if (onlyHeaders) {
        if (host.isNotEmpty) {
          _consecutiveHostFailures.remove(host);
          if (!isGithub) HikerNetworkBridge.resetHostFailure(host);
        }
        await resp.drain<void>().timeout(const Duration(seconds: 2)).catchError((_) {});
        return jsonEncode({
          'statusCode': resp.statusCode,
          'code': resp.statusCode,
          'headers': respHeaders,
          'body': '',
          'url': finalUrl,
        });
      }

      final chunks = <int>[];
      await for (final chunk in resp.timeout(timeout)) {
        chunks.addAll(chunk);
      }

      final bodyOut = toHex
          ? _bytesToHex(chunks)
          : ResponseCharsetDecoder.decodeBytes(
              chunks,
              explicitCharset: explicitCharset,
              contentType: resp.headers.value(HttpHeaders.contentTypeHeader),
            );

      if (host.isNotEmpty) {
        _consecutiveHostFailures.remove(host);
        if (!isGithub) HikerNetworkBridge.resetHostFailure(host);
      }

      if (wantMeta) {
        return jsonEncode({
          'statusCode': resp.statusCode,
          'code': resp.statusCode,
          'headers': respHeaders,
          'body': bodyOut,
          'url': finalUrl,
        });
      }
      return bodyOut;
      } on SocketException {
        if (attempt == 0) continue;
        _recordFailureAndShouldTrip(host, isGithub: isGithub);
        return null;
      } on HttpException {
        if (attempt == 0) continue;
        _recordFailureAndShouldTrip(host, isGithub: isGithub);
        return null;
      } on HandshakeException {
        if (attempt == 0) continue;
        _recordFailureAndShouldTrip(host, isGithub: isGithub);
        return null;
      } on TimeoutException {
        _recordFailureAndShouldTrip(host, isGithub: isGithub);
        return null;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  String _encodeBody(dynamic body, String contentType) {
    if (body is String) return body;
    if (body is Map) {
      if (contentType.contains('application/json')) {
        return jsonEncode(body);
      }
      return body.entries
          .map((e) => '${Uri.encodeQueryComponent(e.key.toString())}=${Uri.encodeQueryComponent(e.value?.toString() ?? '')}')
          .join('&');
    }
    return body.toString();
  }

  String _bytesToHex(List<int> bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return sb.toString();
  }

  String _errorMeta(String url) => jsonEncode({
        'statusCode': 500,
        'code': 500,
        'headers': <String, String>{},
        'body': '',
        'url': url,
      });
}
