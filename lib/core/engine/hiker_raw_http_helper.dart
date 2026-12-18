part of 'hiker_http_executor.dart';

/// 原始二进制 HTTP 抓取响应（零 Base64 / 零 JSON 字符串正文中转）
typedef HikerRawHttpResult = ({
  int statusCode,
  Map<String, String> headers,
  String url,
  Uint8List bytes,
});

extension HikerHttpExecutorRaw on HikerHttpExecutor {
  /// 执行单个海阔 HTTP 请求并直接返回状态码、响应头与原始 [Uint8List] 正文
  Future<HikerRawHttpResult> executeFetchRaw({
    required String rawUrl,
    String? method,
    Map<String, dynamic>? headers,
    dynamic body,
    int? timeoutMs,
    bool onlyHeaders = false,
    bool redirect = true,
    bool http2 = false,
    List<String>? protocols,
    String? fallbackUa,
    String? ruleTitle,
    String? preloadedCookie,
  }) async {
    final cleaned = HikerNetworkBridge.cleanHikerFetchRequest(
      rawUrl,
      explicitMethod: method,
      explicitHeaders: headers,
    );
    final cleanUrl = cleaned.cleanUrl;
    if (cleanUrl.isEmpty ||
        (!cleanUrl.startsWith('http://') && !cleanUrl.startsWith('https://'))) {
      return (
        statusCode: 500,
        headers: const <String, String>{},
        url: cleanUrl,
        bytes: Uint8List(0),
      );
    }

    if (HikerHttp2Transport.shouldUseHttp2(
      url: cleanUrl,
      headers: cleaned.headers,
      http2: http2,
      protocols: protocols,
    )) {
      final h2 = await HikerHttp2Transport.execute(
        url: cleanUrl,
        method: onlyHeaders && (method == null || method.trim().isEmpty)
            ? 'HEAD'
            : cleaned.method,
        headers: cleaned.headers,
        body: body,
        timeoutMs: timeoutMs,
        withHeaders: true,
        withStatusCode: true,
        onlyHeaders: onlyHeaders,
        toBase64: true,
        fallbackUa: fallbackUa,
        ruleTitle: ruleTitle,
        preloadedCookie: preloadedCookie,
        explicitCharset: cleaned.charset,
        protocols: protocols,
      );
      if (h2 != null) {
        final decoded = jsonDecode(h2) as Map<String, dynamic>;
        final rawB64 = decoded['body']?.toString() ?? '';
        final rawHeaders = <String, String>{};
        if (decoded['headers'] is Map) {
          (decoded['headers'] as Map).forEach((k, v) {
            if (k != null && v != null) rawHeaders[k.toString()] = v.toString();
          });
        }
        return (
          statusCode: (decoded['statusCode'] is num)
              ? (decoded['statusCode'] as num).toInt()
              : 200,
          headers: rawHeaders,
          url: decoded['url']?.toString() ?? cleanUrl,
          bytes: rawB64.isEmpty ? Uint8List(0) : base64Decode(rawB64),
        );
      }
    }

    final uri = Uri.tryParse(cleanUrl);
    final host = uri?.host.toLowerCase() ?? '';
    final isGithub = cleanUrl.contains('raw.githubusercontent.com') ||
        cleanUrl.contains('github.com') ||
        cleanUrl.contains('gist.githubusercontent.com');
    if (!isGithub && host.isNotEmpty && HikerNetworkBridge.isHostBlocked(host)) {
      return (
        statusCode: 500,
        headers: const <String, String>{},
        url: cleanUrl,
        bytes: Uint8List(0),
      );
    }

    final reqMethod = (onlyHeaders && (method == null || method.trim().isEmpty))
        ? 'HEAD'
        : cleaned.method;
    final candidates = HikerGithubMirrorRouter.buildCandidateUrls(cleanUrl);
    final baseTimeoutMs = (timeoutMs ?? 9000).clamp(1500, 120000);
    final perAttemptTimeout = candidates.length > 1
        ? Duration(milliseconds: baseTimeoutMs.clamp(1500, 4000))
        : Duration(milliseconds: baseTimeoutMs);

    for (final candidate in candidates) {
      final result = await _sendSingleRaw(
        url: candidate,
        method: reqMethod,
        headers: cleaned.headers,
        body: body,
        timeout: perAttemptTimeout,
        redirect: redirect,
        onlyHeaders: onlyHeaders,
        fallbackUa: fallbackUa,
        ruleTitle: ruleTitle,
        preloadedCookie: preloadedCookie,
      );
      if (result != null) {
        HikerGithubMirrorRouter.rememberWinner(candidate);
        return result;
      }
      HikerGithubMirrorRouter.markFailed(candidate);
    }
    return (
      statusCode: 500,
      headers: const <String, String>{},
      url: cleanUrl,
      bytes: Uint8List(0),
    );
  }

  Future<HikerRawHttpResult?> _sendSingleRaw({
    required String url,
    required String method,
    required Map<String, dynamic> headers,
    required dynamic body,
    required Duration timeout,
    required bool redirect,
    required bool onlyHeaders,
    String? fallbackUa,
    String? ruleTitle,
    String? preloadedCookie,
  }) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    final isGithub = url.contains('github.com') || url.contains('githubusercontent.com');
    final preferProxy = isGithub ||
        HikerHttpExecutor._isKnownOverseasHost(host) ||
        _preferProxyHosts.contains(host);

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
          final fallbackOrHostUa = AppHttpClient.resolveUserAgent(
            fallbackUa,
            preferDesktopFallback: !host.startsWith('m.'),
          );
          reqHeaders[HttpHeaders.userAgentHeader] =
              (boundUa != null && boundUa.isNotEmpty) ? boundUa : fallbackOrHostUa;
        }
        if (!hasCookie) {
          final activeDomainCookie = uri.host.isNotEmpty
              ? HybridCookieBridge.instance.getMergedCookieForHost(
                  uri.host.toLowerCase(),
                  ruleTitle: ruleTitle,
                  preloadedCookie: preloadedCookie,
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
          bodyBytes =
              encodedBody is List<int> ? encodedBody : utf8.encode(encodedBody.toString());
        }

        final sendResult = await HttpRedirectExecutor.send(
          client: useDirect ? _directClient : _client,
          uri: uri,
          method: method,
          headers: reqHeaders,
          bodyBytes: bodyBytes,
          timeout: timeout,
          followRedirects: redirect,
          preserveHeaderCase: true,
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
          final cookieHost =
              sendResult.finalUri.host.isNotEmpty ? sendResult.finalUri.host : uri.host;
          if (cookieHost.isNotEmpty) {
            HybridCookieBridge.instance.saveCookie(
              cookieHost.toLowerCase(),
              joinedCookies,
              ruleTitle: ruleTitle,
            );
          }
        }

        final finalUrl = sendResult.finalUri.toString();
        if (onlyHeaders) {
          if (host.isNotEmpty) {
            _consecutiveHostFailures.remove(host);
            if (!isGithub) HikerNetworkBridge.resetHostFailure(host);
          }
          await resp.drain<void>().timeout(const Duration(seconds: 2)).catchError((_) {});
          return (
            statusCode: resp.statusCode,
            headers: respHeaders,
            url: finalUrl,
            bytes: Uint8List(0),
          );
        }

        final chunksBuilder = BytesBuilder(copy: false);
        await for (final chunk in resp.timeout(timeout)) {
          chunksBuilder.add(chunk);
        }
        final chunks = chunksBuilder.takeBytes();

        if (host.isNotEmpty) {
          _consecutiveHostFailures.remove(host);
          if (!isGithub) HikerNetworkBridge.resetHostFailure(host);
          if (attempt > 0) {
            if (useDirect) {
              _preferProxyHosts.remove(host);
            } else {
              _preferProxyHosts.add(host);
            }
          }
        }
        return (
          statusCode: resp.statusCode,
          headers: respHeaders,
          url: finalUrl,
          bytes: chunks,
        );
      } on TimeoutException {
        _recordFailureAndShouldTrip(host, isGithub: isGithub);
        return null;
      } on Object catch (e) {
        final isTransportErr =
            e is SocketException || e is HttpException || e is HandshakeException;
        if (!isTransportErr) return null;
        if (attempt == 0) continue;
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
    bool toBase64 = false,
    required bool wantMeta,
    String? fallbackUa,
    String? ruleTitle,
    String? preloadedCookie,
    String? explicitCharset,
  }) {
    if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux)) return null;
    String runCurl(String targetUrl, {bool includeMeta = false}) =>
        HikerNetworkBridge.executeFetchSync(
          rawUrl: targetUrl,
          method: method,
          headers: headers,
          body: body,
          timeoutMs: timeout.inMilliseconds,
          withHeaders: includeMeta,
          withStatusCode: includeMeta,
          onlyHeaders: onlyHeaders,
          redirect: redirect,
          toHex: toHex,
          fallbackUa: fallbackUa,
          ruleTitle: ruleTitle,
          preloadedCookie: preloadedCookie,
        );
    try {
      final res = runCurl(url, includeMeta: wantMeta);
      if (res.isEmpty) return null;
      final uri = Uri.tryParse(url);
      if (uri != null && uri.host.isNotEmpty) {
        _consecutiveHostFailures.remove(uri.host.toLowerCase());
        HikerNetworkBridge.resetHostFailure(uri.host.toLowerCase());
        if (redirect && !onlyHeaders && !toHex && !wantMeta && method == 'GET' && res.length < 1800) {
          final target =
              HikerHttpExecutor._jsSelfRedirectRegex.firstMatch(res)?.group(1)?.trim() ?? '';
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

  String? _inferContentType(dynamic body, String host) {
    if (body is String) {
      final t = body.trimLeft();
      return (t.startsWith('{') || t.startsWith('['))
          ? 'application/json; charset=utf-8'
          : null;
    }
    if (body is Map) {
      final isJsonHost = host.contains('quark.cn') ||
          host.contains('uc.cn') ||
          host.contains('aliyundrive.com') ||
          host.contains('alipan.com');
      return isJsonHost
          ? 'application/json; charset=utf-8'
          : 'application/x-www-form-urlencoded; charset=utf-8';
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
                  : body.entries
                      .map((e) =>
                          '${Uri.encodeQueryComponent(e.key.toString())}=${Uri.encodeQueryComponent(e.value?.toString() ?? '')}')
                      .join('&'))
              : body.toString());
}
