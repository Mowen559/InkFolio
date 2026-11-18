import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import '../network/http_client.dart';
import '../network/hybrid_cookie_bridge.dart';
import '../network/response_charset_decoder.dart';
import 'hiker_network_bridge.dart';
import 'rule_execution_diagnostics.dart';

/// 纯 Dart 零外部进程 HTTP 传输引擎 (MobileSyncHttpTransport)
///
/// 彻底替代 Android 上不可靠的 `/system/bin/curl` 外部进程调用，解决不同机型/ROM/SELinux
/// 环境下小程序可用性不一致的根本问题。支持：
/// - 自签与过期 HTTPS 证书穿透、自动 gzip 解压、直连代理双轨容错；
/// - 海阔增强 URL 提纯、GET/POST/PUT/DELETE/HEAD、`redirect: false`、`toHex: true`；
/// - `withHeaders: true` 标准信封与 `HybridCookieBridge` 双向 Set-Cookie 同步；
/// - GitHub 镜像自动容错与域名级失败熔断。
class MobileSyncHttpTransport {
  MobileSyncHttpTransport._();

  static final Map<String, int> _circuitBreakerHosts = {};
  static final Map<String, int> _hostFailureCounts = {};

  static const List<String> _githubProxyPrefixes = [
    'https://ghproxy.net/',
    'https://mirror.ghproxy.com/',
    'https://gh-proxy.com/',
    'https://ghproxy.cn/',
  ];

  /// 供测试或重置会话时清空熔断器
  static void resetCircuitBreaker() {
    _circuitBreakerHosts.clear();
    _hostFailureCounts.clear();
  }

  /// 执行纯 Dart 异步 HTTP 请求，返回正文或 `withHeaders: true` 标准信封 JSON
  static Future<String> execute({
    required String rawUrl,
    String? method,
    Map<String, dynamic>? headers,
    dynamic body,
    int? timeoutMs,
    bool withHeaders = false,
    bool followRedirects = true,
    bool toHex = false,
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
    final uri = Uri.tryParse(cleanUrl);
    if (uri == null || !const {'http', 'https'}.contains(uri.scheme.toLowerCase()) || uri.host.isEmpty) {
      return _emptyResult(withHeaders, cleanUrl);
    }

    final host = uri.host.toLowerCase();
    final isGithub = _isGithubHost(cleanUrl);
    if (!isGithub && _isCircuitBroken(host)) {
      return _emptyResult(withHeaders, cleanUrl);
    }

    final effectiveTimeout = Duration(
      milliseconds: (timeoutMs ?? 12000).clamp(3000, 30000),
    );
    final reqHeaders = _prepareHeaders(
      rawHeaders: cleaned.headers,
      host: host,
      fallbackUa: fallbackUa,
      ruleTitle: ruleTitle,
      preloadedCookie: preloadedCookie,
    );
    final encodedBody = _encodeBody(body, reqHeaders);
    final candidates = _buildCandidateUrls(cleanUrl, isGithub: isGithub);

    _TransportResponse? bestResp;
    for (final candidate in candidates) {
      final candidateUri = Uri.tryParse(candidate);
      if (candidateUri == null) continue;

      final resp = await _sendWithResilientFallback(
        uri: candidateUri,
        method: cleaned.method,
        headers: reqHeaders,
        bodyBytes: encodedBody,
        timeout: effectiveTimeout,
        followRedirects: followRedirects,
        ruleTitle: ruleTitle,
      );

      if (resp == null) continue;
      if (!isGithub) _hostFailureCounts[host] = 0;

      final decodedPreview = toHex
          ? ''
          : ResponseCharsetDecoder.decodeBytes(
              resp.bytes,
              explicitCharset: cleaned.charset,
              contentType: resp.headers['content-type'],
            );
      final isHtmlErrorForJs = candidate.contains('.js') &&
          (decodedPreview.trimLeft().startsWith('<!DOCTYPE') ||
              decodedPreview.trimLeft().startsWith('<html') ||
              decodedPreview.contains('<title>404: Not Found</title>') ||
              decodedPreview.contains('403 Forbidden'));

      bestResp = resp;
      if (!isHtmlErrorForJs && (resp.bytes.isNotEmpty || !followRedirects || resp.statusCode < 400)) {
        break;
      }
    }

    if (bestResp == null) {
      if (!isGithub) _recordFailure(host);
      RuleExecutionDiagnostics.record(
        category: 'HTTP',
        ruleTitle: ruleTitle,
        message: '${cleaned.method} $cleanUrl 连接失败(已尝试默认/直连/IPv4)',
        isError: true,
      );
      return _emptyResult(withHeaders, cleanUrl);
    }

    final setCookie = bestResp.headers['set-cookie'];
    if (setCookie != null && setCookie.isNotEmpty) {
      HybridCookieBridge.instance.saveCookie(host, setCookie, ruleTitle: ruleTitle);
    }

    final decodedInfo = toHex
        ? (text: _bytesToHex(bestResp.bytes), charset: 'hex')
        : ResponseCharsetDecoder.decodeWithInfo(
            bestResp.bytes,
            explicitCharset: cleaned.charset,
            contentType: bestResp.headers['content-type'],
          );
    final finalBody = decodedInfo.text;

    if (bestResp.statusCode >= 400 || bestResp.usedIpv4Fallback) {
      RuleExecutionDiagnostics.record(
        category: 'HTTP',
        ruleTitle: ruleTitle,
        message:
            '${cleaned.method} $cleanUrl -> ${bestResp.statusCode} (${decodedInfo.charset}, ${bestResp.bytes.length}B${bestResp.usedIpv4Fallback ? ", IPv4回退" : ""})',
        isError: bestResp.statusCode >= 400,
      );
    }

    if (withHeaders) {
      return jsonEncode({
        'statusCode': bestResp.statusCode,
        'code': bestResp.statusCode,
        'headers': bestResp.headers,
        'body': finalBody,
        'url': bestResp.finalUrl,
      });
    }
    return finalBody;
  }

  /// 三轨网络连接容错：默认网络 -> 直连绕过失效代理 -> 强制 IPv4 (完整保留 TLS SNI，破解 5G IPv6 黑洞)
  static Future<_TransportResponse?> _sendWithResilientFallback({
    required Uri uri,
    required String method,
    required Map<String, String> headers,
    required List<int>? bodyBytes,
    required Duration timeout,
    required bool followRedirects,
    String? ruleTitle,
  }) async {
    final first = await _sendOnce(
      uri: uri,
      method: method,
      headers: headers,
      bodyBytes: bodyBytes,
      timeout: timeout,
      followRedirects: followRedirects,
      mode: _ConnectMode.systemDefault,
    );
    if (first != null) return first;

    final direct = await _sendOnce(
      uri: uri,
      method: method,
      headers: headers,
      bodyBytes: bodyBytes,
      timeout: timeout,
      followRedirects: followRedirects,
      mode: _ConnectMode.directNoProxy,
    );
    if (direct != null) return direct;

    // 第三轨：强制 IPv4 建连并保留原始 SNI 主机名，解决 5G 蜂窝网络 AAAA IPv6 黑洞超时
    return _sendOnce(
      uri: uri,
      method: method,
      headers: headers,
      bodyBytes: bodyBytes,
      timeout: timeout,
      followRedirects: followRedirects,
      mode: _ConnectMode.forceIpv4Sni,
    );
  }

  static Future<ConnectionTask<Socket>> _ipv4ConnectionFactory(
    Uri url,
    String? proxyHost,
    int? proxyPort,
  ) async {
    final port = url.hasPort ? url.port : (url.scheme == 'https' ? 443 : 80);
    final ipv4List = await InternetAddress.lookup(url.host, type: InternetAddressType.IPv4);
    if (ipv4List.isEmpty) {
      throw SocketException('未解析到 IPv4 地址: ${url.host}');
    }
    final targetIp = ipv4List.first;
    final rawTask = await Socket.startConnect(targetIp, port);
    if (url.scheme != 'https') {
      return rawTask;
    }
    final secureFuture = rawTask.socket.then((rawSocket) {
      return SecureSocket.secure(
        rawSocket,
        host: url.host,
        onBadCertificate: (_) => true,
      );
    });
    return ConnectionTask.fromSocket(secureFuture, rawTask.cancel);
  }

  static Future<_TransportResponse?> _sendOnce({
    required Uri uri,
    required String method,
    required Map<String, String> headers,
    required List<int>? bodyBytes,
    required Duration timeout,
    required bool followRedirects,
    required _ConnectMode mode,
  }) async {
    final client = HttpClient()
      ..connectionTimeout = Duration(milliseconds: (timeout.inMilliseconds * 0.6).round().clamp(3000, 12000))
      ..autoUncompress = true
      ..badCertificateCallback = (_, __, ___) => true;
    if (mode != _ConnectMode.systemDefault) {
      client.findProxy = (_) => 'DIRECT';
    }
    if (mode == _ConnectMode.forceIpv4Sni) {
      client.connectionFactory = _ipv4ConnectionFactory;
    }

    try {
      final request = await client.openUrl(method, uri).timeout(timeout);
      request.followRedirects = followRedirects;
      request.maxRedirects = followRedirects ? 8 : 0;

      headers.forEach((k, v) {
        if (k.toLowerCase() == 'accept-encoding') return; // 交由 HttpClient 自动协商与解压
        try {
          request.headers.set(k, v, preserveHeaderCase: true);
        } catch (_) {}
      });

      if (bodyBytes != null && bodyBytes.isNotEmpty) {
        request.contentLength = bodyBytes.length;
        request.add(bodyBytes);
      }

      final response = await request.close().timeout(timeout);
      final bytesBuilder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        bytesBuilder.add(chunk);
      }

      final respHeaders = <String, String>{};
      response.headers.forEach((name, values) {
        if (values.isEmpty) return;
        final lower = name.toLowerCase();
        respHeaders[lower] = lower == 'set-cookie' ? values.join('; ') : values.join(', ');
      });

      final finalUrl = response.redirects.isNotEmpty
          ? response.redirects.last.location.toString()
          : uri.toString();

      return _TransportResponse(
        statusCode: response.statusCode,
        headers: respHeaders,
        bytes: bytesBuilder.takeBytes(),
        finalUrl: finalUrl,
        usedIpv4Fallback: mode == _ConnectMode.forceIpv4Sni,
      );
    } catch (e) {
      debugPrint('[MobileSyncHttpTransport] 请求失败 (${mode.name}) $uri: $e');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Map<String, String> _prepareHeaders({
    required Map<String, dynamic> rawHeaders,
    required String host,
    String? fallbackUa,
    String? ruleTitle,
    String? preloadedCookie,
  }) {
    final out = <String, String>{};
    bool hasUa = false;
    bool hasCookie = false;
    bool hasAccept = false;
    bool hasAcceptLang = false;

    rawHeaders.forEach((k, v) {
      final key = k.trim();
      final val = v?.toString() ?? '';
      if (key.isEmpty || val.isEmpty) return;
      final lower = key.toLowerCase();
      if (lower == 'user-agent') hasUa = true;
      if (lower == 'cookie') hasCookie = true;
      if (lower == 'accept') hasAccept = true;
      if (lower == 'accept-language') hasAcceptLang = true;
      out[key] = val;
    });

    if (!hasUa) {
      out['User-Agent'] = (fallbackUa != null && fallbackUa.trim().isNotEmpty)
          ? fallbackUa.trim()
          : AppHttpClient.defaultUa;
    }
    if (!hasCookie && host.isNotEmpty) {
      final cookie = HybridCookieBridge.instance.getMergedCookieForHost(
        host,
        ruleTitle: ruleTitle,
        preloadedCookie: preloadedCookie,
      );
      if (cookie.isNotEmpty) out['Cookie'] = cookie;
    }
    if (!hasAccept) {
      out['Accept'] = 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8';
    }
    if (!hasAcceptLang) {
      out['Accept-Language'] = 'zh-CN,zh;q=0.9,en;q=0.8';
    }
    return out;
  }

  static List<int>? _encodeBody(dynamic body, Map<String, String> headers) {
    if (body == null) return null;
    final hasCt = headers.keys.any((k) => k.toLowerCase() == 'content-type');
    final ctVal = headers.entries
        .where((e) => e.key.toLowerCase() == 'content-type')
        .map((e) => e.value.toLowerCase())
        .firstOrNull ?? '';

    if (body is List<int>) return body;
    if (body is Map) {
      if (ctVal.contains('application/json')) {
        return utf8.encode(jsonEncode(body));
      }
      if (!hasCt) {
        headers['Content-Type'] = 'application/x-www-form-urlencoded; charset=utf-8';
      }
      final encoded = body.entries
          .map((e) => '${Uri.encodeQueryComponent(e.key.toString())}=${Uri.encodeQueryComponent(e.value?.toString() ?? '')}')
          .join('&');
      return utf8.encode(encoded);
    }
    final str = body.toString();
    if (str.isEmpty) return null;
    if (!hasCt) {
      final trimmed = str.trimLeft();
      headers['Content-Type'] = (trimmed.startsWith('{') || trimmed.startsWith('['))
          ? 'application/json; charset=utf-8'
          : 'application/x-www-form-urlencoded; charset=utf-8';
    }
    return utf8.encode(str);
  }

  static bool _isGithubHost(String url) =>
      url.contains('raw.githubusercontent.com') ||
      url.contains('github.com') ||
      url.contains('gist.githubusercontent.com');

  static List<String> _buildCandidateUrls(String cleanUrl, {required bool isGithub}) {
    if (!isGithub) return [cleanUrl];
    var raw = cleanUrl;
    for (final prefix in _githubProxyPrefixes) {
      if (raw.startsWith(prefix)) {
        raw = raw.substring(prefix.length);
        break;
      }
    }
    final candidates = <String>[
      for (final prefix in _githubProxyPrefixes) '$prefix$raw',
    ];
    if (raw.contains('raw.githubusercontent.com/')) {
      final sub = raw.substring(raw.indexOf('raw.githubusercontent.com/') + 26);
      candidates.add('https://raw.gitmirror.com/$sub');
    }
    candidates.add(raw);
    return candidates;
  }

  static bool _isCircuitBroken(String host) {
    final until = _circuitBreakerHosts[host];
    return until != null && DateTime.now().millisecondsSinceEpoch < until;
  }

  static void _recordFailure(String host) {
    final count = (_hostFailureCounts[host] ?? 0) + 1;
    _hostFailureCounts[host] = count;
    if (count >= 2) {
      _circuitBreakerHosts[host] = DateTime.now().millisecondsSinceEpoch + 15000;
    }
  }

  static String _bytesToHex(List<int> bytes) {
    final buf = StringBuffer();
    for (final b in bytes) {
      buf.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }

  static String _emptyResult(bool withHeaders, String url) => withHeaders
      ? jsonEncode({'statusCode': 500, 'code': 500, 'headers': {}, 'body': '', 'url': url})
      : '';
}

enum _ConnectMode { systemDefault, directNoProxy, forceIpv4Sni }

class _TransportResponse {
  final int statusCode;
  final Map<String, String> headers;
  final List<int> bytes;
  final String finalUrl;
  final bool usedIpv4Fallback;

  const _TransportResponse({
    required this.statusCode,
    required this.headers,
    required this.bytes,
    required this.finalUrl,
    this.usedIpv4Fallback = false,
  });
}
