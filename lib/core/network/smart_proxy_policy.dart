import 'dart:io';
import 'package:dio/dio.dart';
import '../toolkits/netdisk_account_store.dart';

typedef HttpTextFetchResult = ({String body, int? statusCode, String? error});

/// 域名智能代理分级策略
enum SmartProxyTier {
  /// 强制直连（回环/私网/国内网盘与CDN）
  directOnly,

  /// 有可用代理时优先走代理（海外基础设施：GitHub / 社区网关 / TMDB）
  proxyPrefer,

  /// 未知站点：结合命中缓存与 Happy Eyeballs 自适应竞速
  adaptive,
}

/// 纯函数域名代理分级、拦截判定与写操作防重放守卫
class SmartProxyPolicy {
  SmartProxyPolicy._();

  static const Set<String> _idempotentMethods = {'GET', 'HEAD', 'OPTIONS'};

  static const List<String> _proxyPreferSuffixes = [
    'github.com',
    'githubusercontent.com',
    'api.github.com',
    'mowen.mcccd.cc.cd',
    'workers.dev',
    'themoviedb.org',
    'tmdb.org',
    'jsdelivr.net',
    'googleapis.com',
  ];

  static const List<String> _directOnlySuffixes = [
    'cmd.im',
    'pasteme.tyrantg.com',
    'pasteme.cn',
    'bilivideo.com',
    'bilibili.com',
    'iqiyi.com',
    'mgtv.com',
    'douban.com',
    'toutiao.com',
    'byteimg.com',
  ];

  static bool isIdempotentMethod(String method) =>
      _idempotentMethods.contains(method.trim().toUpperCase());

  static SmartProxyTier classifyUri(Uri uri) {
    final host = uri.host.trim().toLowerCase();
    if (host.isEmpty || isLocalOrPrivateHost(host)) {
      return SmartProxyTier.directOnly;
    }
    if (NetdiskAccountStore.matchProviderByHost(host, includeStreamDomains: true) != null) {
      return SmartProxyTier.directOnly;
    }
    if (_matchesAnySuffix(host, _directOnlySuffixes)) {
      return SmartProxyTier.directOnly;
    }
    if (_matchesAnySuffix(host, _proxyPreferSuffixes)) {
      return SmartProxyTier.proxyPrefer;
    }
    return SmartProxyTier.adaptive;
  }

  static bool isLocalOrPrivateHost(String host) {
    final h = host.trim().toLowerCase();
    if (h.isEmpty || h == 'localhost' || h == '127.0.0.1' || h == '::1') return true;
    if (h.startsWith('10.') || h.startsWith('192.168.')) return true;
    final m = RegExp(r'^172\.(\d+)\.').firstMatch(h);
    if (m != null) {
      final second = int.tryParse(m.group(1)!) ?? 0;
      if (second >= 16 && second <= 31) return true;
    }
    return false;
  }

  /// 判断主机名是否为原始 IPv4 或 IPv6 字面量（常见于国内 IPTV/边缘 CDN 节点，避免被系统代理抢跑）
  static bool isIpLiteralHost(String host) {
    final h = host.trim();
    if (h.isEmpty) return false;
    final clean = (h.startsWith('[') && h.endsWith(']')) ? h.substring(1, h.length - 1) : h;
    return InternetAddress.tryParse(clean) != null;
  }

  /// 判定 HTTP 状态码或响应体是否属于需要跨路试探的网络/WAF/地区拦截
  static bool isBlockedStatusOrHtml(int? statusCode, {String? targetUrl, String? body}) {
    if (statusCode == null || statusCode <= 0) return true;
    if (statusCode == 403 ||
        statusCode == 451 ||
        statusCode == 429 ||
        statusCode == 502 ||
        statusCode == 503 ||
        statusCode == 521 ||
        statusCode == 522 ||
        statusCode == 524) {
      return true;
    }
    if (body == null) return false;
    final trimmed = body.trimLeft();
    if (targetUrl != null && targetUrl.contains('.js')) {
      if (trimmed.startsWith('<!DOCTYPE') ||
          trimmed.startsWith('<html') ||
          body.contains('<title>404: Not Found</title>') ||
          body.contains('403 Forbidden')) {
        return true;
      }
    }
    if (body.length < 65536) {
      final lower = body.toLowerCase();
      if (lower.contains('cf-chl-bypass') ||
          lower.contains('just a moment...') ||
          lower.contains('challenge-platform') ||
          lower.contains('attention required! | cloudflare')) {
        return true;
      }
    }
    return false;
  }

  /// 写操作防重放守卫：仅允许在明确“尚未触达服务端（建连前失败）”时换路重发。
  /// 若已收到任何服务端响应，或处于 sendTimeout/receiveTimeout（载荷可能已送达），严禁重放。
  static bool canRetryWriteAfterFailure(Object error) {
    if (error is SocketException || error is HandshakeException || error is TlsException) {
      return true;
    }
    if (error is DioException) {
      if (error.response != null) return false;
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.connectionError:
        case DioExceptionType.badCertificate:
          return true;
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.badResponse:
        case DioExceptionType.cancel:
        case DioExceptionType.unknown:
        default:
          return error.error is SocketException || error.error is HandshakeException;
      }
    }
    return false;
  }

  static bool _matchesAnySuffix(String host, List<String> suffixes) {
    for (final s in suffixes) {
      if (host == s || host.endsWith('.$s')) return true;
    }
    return false;
  }
}
