import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import '../network/hiker_virtual_protocol_resolver.dart';
import '../network/http_body_coercer.dart';
import '../network/http_client.dart';
import '../network/http_redirect_executor.dart';
import '../network/hybrid_cookie_bridge.dart';
import '../network/response_charset_decoder.dart';
import 'hiker_github_mirror_router.dart';
import 'hiker_http2_transport.dart';
import 'hiker_network_bridge.dart';

/// 纯 Dart 高性能海阔网络执行器 (零 curl 依赖 / Keep-Alive 连接复用 / 真并发 batchFetch)
/// 完整支持海阔全选项：redirect:false、onlyHeaders、withHeaders、withStatusCode、toHex、全 HTTP 方法。
class HikerHttpExecutor {
  HikerHttpExecutor._();
  static final HikerHttpExecutor instance = HikerHttpExecutor._();

  HttpClient? _sharedClient;
  HttpClient? _directFallbackClient;
  final Map<String, int> _consecutiveHostFailures = {};
  final Set<String> _preferProxyHosts = {};
  static const int _hostBreakerThreshold = 3;

  static bool _isKnownOverseasHost(String host) =>
      host.contains('github.com') || host.contains('githubusercontent.com') ||
      host.contains('themoviedb.org') || host.contains('tmdb.org') ||
      host.contains('youtube.com') || host.contains('youtu.be') || host.contains('googleapis.com');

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
    bool http2 = false,
    List<String>? protocols,
    String? fallbackUa,
    String? ruleTitle,
    String? preloadedCookie,
    String? explicitCharset,
  }) async {
    final cleaned = HikerNetworkBridge.cleanHikerFetchRequest(rawUrl, explicitMethod: method, explicitHeaders: headers);
    final cleanUrl = cleaned.cleanUrl;
    final wantMeta = withHeaders || withStatusCode || onlyHeaders;
    final virtualRes = await HikerVirtualProtocolResolver.resolveForFetch(
      cleanUrl, ruleTitle: ruleTitle, withHeaders: withHeaders, withStatusCode: withStatusCode, onlyHeaders: onlyHeaders,
    );
    if (virtualRes != null) return virtualRes;
    if (cleanUrl.isEmpty || (!cleanUrl.startsWith('http://') && !cleanUrl.startsWith('https://'))) {
      return wantMeta ? _errorMeta(cleanUrl) : '';
    }
    if (HikerHttp2Transport.shouldUseHttp2(url: cleanUrl, headers: cleaned.headers, http2: http2, protocols: protocols)) {
      final h2 = await HikerHttp2Transport.execute(
        url: cleanUrl, method: onlyHeaders && (method == null || method.trim().isEmpty) ? 'HEAD' : cleaned.method,
        headers: cleaned.headers, body: body, timeoutMs: timeoutMs, withHeaders: withHeaders, withStatusCode: withStatusCode,
        onlyHeaders: onlyHeaders, toHex: toHex, fallbackUa: fallbackUa, ruleTitle: ruleTitle, preloadedCookie: preloadedCookie,
        explicitCharset: cleaned.charset, protocols: protocols,
      );
      if (h2 != null) return h2;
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
    final baseTimeoutMs = (timeoutMs ?? 9000).clamp(1500, 35000);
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
            headers: opts['headers'] is Map ? Map<String, dynamic>.from(opts['headers'] as Map) : null,
            body: opts['body'],
            timeoutMs: opts['timeout'] is num ? (opts['timeout'] as num).toInt() : null,
            withHeaders: opts['withHeaders'] == true,
            withStatusCode: opts['withStatusCode'] == true,
            onlyHeaders: opts['onlyHeaders'] == true,
            redirect: opts['redirect'] != false,
            toHex: opts['toHex'] == true,
            http2: opts['http2'] == true,
            fallbackUa: fallbackUa, ruleTitle: ruleTitle, preloadedCookie: preloadedCookie,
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

  static final RegExp _jsSelfRedirectRegex = RegExp(
    r'''window\.location(?:\.href)?\s*=\s*['"]([^'"]+)['"]''',
    caseSensitive: false,
  );

  static String? _extractJsCookieChallengeRedirect(
    Uri currentUri,
    String body,
    List<String> setCookies,
  ) {
    if (setCookies.isEmpty || body.isEmpty || body.length > 1800) return null;
    final match = _jsSelfRedirectRegex.firstMatch(body);
    if (match == null) return null;
    final rawTarget = match.group(1)?.trim() ?? '';
    if (rawTarget.isEmpty) return null;
    final resolved = currentUri.resolve(rawTarget);
    if (resolved.host.toLowerCase() != currentUri.host.toLowerCase()) return null;
    return resolved.toString();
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
    bool allowJsRedirectRetry = true,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    final isGithub = url.contains('github.com') || url.contains('githubusercontent.com');

    final preferProxy = isGithub || _isKnownOverseasHost(host) || _preferProxyHosts.contains(host);
    for (int attempt = 0; attempt < 2; attempt++) {
      final useDirect = preferProxy ? attempt > 0 : attempt == 0;
      try {
      final reqHeaders = <String, String>{};
      bool hasUa = false;
      bool hasCookie = false;
      String contentType = '';
      headers.forEach((k, v) {
        final lower = k.toLowerCase();
        if (lower == 'user-agent') {
          hasUa = true;
          reqHeaders[k] = AppHttpClient.resolveUserAgent(v.toString());
          return;
        }
        if (lower == 'cookie' && v.toString().trim().isNotEmpty) hasCookie = true;
        if (lower == 'content-type') contentType = v.toString().toLowerCase();
        reqHeaders[k] = v.toString();
      });

      if (!hasUa) {
        final boundUa = uri.host.isNotEmpty
            ? HybridCookieBridge.instance.getBoundUaForHost(uri.host)
            : null;
        reqHeaders[HttpHeaders.userAgentHeader] = (boundUa != null && boundUa.isNotEmpty)
            ? boundUa
            : ((fallbackUa != null && fallbackUa.trim().isNotEmpty)
                ? AppHttpClient.resolveUserAgent(fallbackUa.trim())
                : AppHttpClient.platformDefaultUa);
      }
      if (!hasCookie) {
        final String activeDomainCookie = uri.host.isNotEmpty
            ? HybridCookieBridge.instance.getMergedCookieForHost(
                uri.host.toLowerCase(), ruleTitle: ruleTitle, preloadedCookie: preloadedCookie,
              )
            : (preloadedCookie ?? '');
        if (activeDomainCookie.isNotEmpty) {
          reqHeaders[HttpHeaders.cookieHeader] = activeDomainCookie;
        }
      }

      List<int>? bodyBytes;
      if (body != null && method != 'GET' && method != 'HEAD') {
        if (contentType.isEmpty) {
          final autoCt = _inferContentType(body, host);
          if (autoCt != null) {
            contentType = autoCt;
            reqHeaders[HttpHeaders.contentTypeHeader] = autoCt;
          }
        }
        final encodedBody = _encodeBody(body, contentType);
        bodyBytes = encodedBody is List<int> ? encodedBody : utf8.encode(encodedBody.toString());
      }

      final sendResult = await HttpRedirectExecutor.send(
        client: useDirect ? _directClient : _client,
        uri: uri, method: method, headers: reqHeaders, bodyBytes: bodyBytes,
        timeout: timeout, followRedirects: redirect, preserveHeaderCase: true,
      );
      final resp = sendResult.response;
      final respHeaders = <String, String>{};
      final setCookies = List<String>.of(sendResult.setCookies);
      resp.headers.forEach((name, values) {
        final lower = name.toLowerCase();
        if (lower != 'set-cookie') {
          respHeaders[lower] = values.join(', ');
        }
      });
      if (setCookies.isNotEmpty) {
        final joinedCookies = setCookies.join('; ');
        respHeaders['set-cookie'] = joinedCookies;
        final cookieHost = sendResult.finalUri.host.isNotEmpty ? sendResult.finalUri.host : uri.host;
        if (cookieHost.isNotEmpty) {
          HybridCookieBridge.instance.saveCookie(cookieHost.toLowerCase(), joinedCookies, ruleTitle: ruleTitle);
        }
      }

      final finalUrl = sendResult.finalUri.toString();
      if (resp.statusCode >= 400) {
        debugPrint('[HikerHttpExecutor] HTTP ${resp.statusCode}: $method $finalUrl');
      }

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
        if (attempt > 0) {
          if (useDirect) { _preferProxyHosts.remove(host); } else { _preferProxyHosts.add(host); }
        }
      }

      if (allowJsRedirectRetry && redirect && !onlyHeaders && !toHex && method == 'GET') {
        final challengeTarget = _extractJsCookieChallengeRedirect(uri, bodyOut, setCookies);
        if (challengeTarget != null) {
          return _sendSingle(
            url: challengeTarget,
            method: method,
            headers: headers,
            body: body,
            timeout: timeout,
            redirect: redirect,
            onlyHeaders: onlyHeaders,
            toHex: toHex,
            wantMeta: wantMeta,
            fallbackUa: fallbackUa,
            ruleTitle: ruleTitle,
            preloadedCookie: preloadedCookie,
            explicitCharset: explicitCharset,
            allowJsRedirectRetry: false,
          );
        }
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
      } on TimeoutException {
        // 请求已完整耗尽单次超时窗口，直接记入熔断计数并快速返回，避免超时翻倍阻塞（12s -> 24s）
        _recordFailureAndShouldTrip(host, isGithub: isGithub);
        return null;
      } on Object catch (e) {
        final isTransportErr = e is SocketException || e is HttpException || e is HandshakeException;
        if (!isTransportErr) return null;
        if (attempt == 0) continue;
        if (e is HandshakeException && uri.scheme == 'https') {
          final curlFallback = _tryDesktopCurlFallback(
            url: url, method: method, headers: headers, body: body, timeout: timeout,
            redirect: redirect, onlyHeaders: onlyHeaders, toHex: toHex, wantMeta: wantMeta,
            fallbackUa: fallbackUa, ruleTitle: ruleTitle, preloadedCookie: preloadedCookie,
            explicitCharset: explicitCharset,
          );
          if (curlFallback != null) return curlFallback;
          if (!isGithub && host.isNotEmpty) HikerNetworkBridge.resetHostFailure(host);
        }
        _recordFailureAndShouldTrip(host, isGithub: isGithub);
        return null;
      }
    }
    return null;
  }

  /// 桌面端 BoringSSL 遭遇 TLS 握手拒绝（如国内 WAF/宝塔/代理重置）时，降级至系统原生 curl (Schannel) 补救
  String? _tryDesktopCurlFallback({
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
  }) {
    if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) return null;
    String runCurl(String targetUrl, {bool includeMeta = false}) => HikerNetworkBridge.executeFetchSync(
          rawUrl: targetUrl, method: method, headers: headers, body: body,
          timeoutMs: timeout.inMilliseconds, withHeaders: includeMeta, withStatusCode: includeMeta,
          onlyHeaders: onlyHeaders, redirect: redirect, toHex: toHex, fallbackUa: fallbackUa,
          ruleTitle: ruleTitle, preloadedCookie: preloadedCookie,
        );
    try {
      final res = runCurl(url, includeMeta: wantMeta);
      if (res.isEmpty) return null;
      final uri = Uri.tryParse(url);
      if (uri != null && uri.host.isNotEmpty) {
        _consecutiveHostFailures.remove(uri.host.toLowerCase());
        HikerNetworkBridge.resetHostFailure(uri.host.toLowerCase());
        if (redirect && !onlyHeaders && !toHex && !wantMeta && method == 'GET' && res.length < 1800) {
          final target = _jsSelfRedirectRegex.firstMatch(res)?.group(1)?.trim() ?? '';
          if (target.isNotEmpty) {
            final nextUri = uri.resolve(target);
            if (nextUri.host.toLowerCase() == uri.host.toLowerCase()) {
              final nextRes = runCurl(nextUri.toString());
              if (nextRes.isNotEmpty) return nextRes;
            }
          }
        }
      }
      return res;
    } catch (_) {
      return null;
    }
  }

  static String? _inferContentType(dynamic body, String host) {
    if (body is String) {
      final t = body.trimLeft();
      return (t.startsWith('{') || t.startsWith('[')) ? 'application/json; charset=utf-8' : null;
    }
    if (body is Map) {
      final isJsonHost = host.contains('quark.cn') || host.contains('uc.cn') || host.contains('aliyundrive.com') || host.contains('alipan.com');
      return isJsonHost ? 'application/json; charset=utf-8' : 'application/x-www-form-urlencoded; charset=utf-8';
    }
    return null;
  }

  dynamic _encodeBody(dynamic body, String contentType) =>
      HttpBodyCoercer.coerce(body) ??
      (body is String
          ? body
          : body is Map
              ? (contentType.contains('application/json')
                  ? jsonEncode(body)
                  : body.entries.map((e) => '${Uri.encodeQueryComponent(e.key.toString())}=${Uri.encodeQueryComponent(e.value?.toString() ?? '')}').join('&'))
              : body.toString());

  String _bytesToHex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

  String _errorMeta(String url) => jsonEncode({'statusCode': 500, 'code': 500, 'headers': <String, String>{}, 'body': '', 'url': url});
}
