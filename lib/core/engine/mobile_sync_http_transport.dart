import 'dart:async';
import 'dart:convert';
import '../network/domain_mirror_registry.dart';
import '../network/hiker_virtual_protocol_resolver.dart';
import '../network/http_client.dart';
import '../network/hybrid_cookie_bridge.dart';
import '../network/resilient_dns_resolver.dart';
import '../network/resilient_http_connector.dart';
import '../network/response_charset_decoder.dart';
import 'hiker_network_bridge.dart';
import 'rule_execution_diagnostics.dart';

/// 纯 Dart 零外部进程 HTTP 传输门面 (MobileSyncHttpTransport)
///
/// 底层高可用建连（严格总预算 + 代理智能去重 + DoH 防污染 + 多 IP 并发 SNI 竞速）
/// 已彻底解耦至 [ResilientHttpConnector] 与 [ResilientDnsResolver]，
/// 本门面聚焦于：
/// 1. 海阔增强 URL 提纯（方法、字符集、内联头）；
/// 2. `HybridCookieBridge` 双向 Set-Cookie 同步；
/// 3. UTF-8 / GBK / GB2312 全字库自动解码与 `withHeaders` 标准信封封装；
/// 4. GitHub 镜像智能容错与域名级熔断保护。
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

  /// 供测试或重置会话时清空熔断器与 DNS 优选缓存
  static void resetCircuitBreaker() {
    _circuitBreakerHosts.clear();
    _hostFailureCounts.clear();
    ResilientDnsResolver.clearCache();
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
    if (HikerVirtualProtocolResolver.isVirtualProtocol(cleanUrl)) {
      final vRes = await HikerVirtualProtocolResolver.resolve(cleanUrl, ruleTitle: ruleTitle);
      if (vRes.handled) {
        if (withHeaders) {
          return jsonEncode({
            'statusCode': vRes.statusCode,
            'code': vRes.statusCode,
            'headers': {},
            'body': vRes.body,
            'url': cleanUrl,
          });
        }
        return vRes.body;
      }
    }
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
      milliseconds: (timeoutMs ?? 12000).clamp(2500, 25000),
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

    ResilientHttpResponse? bestResp;
    for (final candidate in candidates) {
      final candidateUri = Uri.tryParse(candidate);
      if (candidateUri == null) continue;

      final resp = await ResilientHttpConnector.send(
        uri: candidateUri,
        method: cleaned.method,
        headers: reqHeaders,
        bodyBytes: encodedBody,
        totalTimeout: effectiveTimeout,
        followRedirects: followRedirects,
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
        if (!isGithub && candidateUri.host.toLowerCase() != host) {
          DomainMirrorRegistry.promoteMirror(host, candidateUri.host);
        }
        break;
      }
    }

    if (bestResp == null) {
      if (!isGithub) {
        _recordFailure(host);
        DomainMirrorRegistry.recordFailure(host);
      }
      RuleExecutionDiagnostics.record(
        category: 'HTTP',
        ruleTitle: ruleTitle,
        message: '${cleaned.method} $cleanUrl 连接失败(已尝试默认/DoH竞速)',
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

    if (bestResp.statusCode >= 400 || bestResp.usedFallback) {
      RuleExecutionDiagnostics.record(
        category: 'HTTP',
        ruleTitle: ruleTitle,
        message:
            '${cleaned.method} $cleanUrl -> ${bestResp.statusCode} [${bestResp.routeTag}] (${decodedInfo.charset}, ${bestResp.bytes.length}B)',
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
            .firstOrNull ??
        '';

    if (body is List<int>) return body;
    if (body is Map) {
      if (ctVal.contains('application/json')) return utf8.encode(jsonEncode(body));
      if (!hasCt) headers['Content-Type'] = 'application/x-www-form-urlencoded; charset=utf-8';
      final encoded = body.entries
          .map((e) =>
              '${Uri.encodeQueryComponent(e.key.toString())}=${Uri.encodeQueryComponent(e.value?.toString() ?? '')}')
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
    if (!isGithub) {
      return DomainMirrorRegistry.resolveCandidateUrls(cleanUrl);
    }
    var raw = cleanUrl;
    for (final prefix in _githubProxyPrefixes) {
      if (raw.startsWith(prefix)) {
        raw = raw.substring(prefix.length);
        break;
      }
    }
    final candidates = <String>[for (final prefix in _githubProxyPrefixes) '$prefix$raw'];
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
      _circuitBreakerHosts[host] = DateTime.now().millisecondsSinceEpoch + 20000;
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
