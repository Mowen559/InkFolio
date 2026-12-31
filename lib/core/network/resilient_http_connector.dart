import 'dart:async';
import 'dart:io';
import 'tls_trust_policy.dart';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import '../player/local_media_proxy_router.dart';
import 'http_redirect_executor.dart';
import 'resilient_dns_resolver.dart';

/// 通用高可用 HTTP 响应载体
class ResilientHttpResponse {
  final int statusCode;
  final Map<String, String> headers;
  final List<int> bytes;
  final String finalUrl;
  final String routeTag;

  const ResilientHttpResponse({
    required this.statusCode,
    required this.headers,
    required this.bytes,
    required this.finalUrl,
    required this.routeTag,
  });

  bool get usedFallback => routeTag != 'default' && routeTag != 'healthy-ip';
}

/// 通用高可用 HTTP 建连调度器 (ResilientHttpConnector)
///
/// 解决移动端三大跨机型/跨网络顽疾：
/// 1. 严格总超时预算守卫：彻底根除旧版 3×9s=27s 串行雪崩超时拖垮多域名切换的缺陷；
/// 2. 代理智能去重：无系统代理时不白跑重复的 `directNoProxy` 轨道；
/// 3. DoH 防污染 + Happy Eyeballs 多 IP 并发竞速建连（完整保留 TLS SNI 主机名）+ 健康 IP 缓存秒连。
class ResilientHttpConnector {
  ResilientHttpConnector._();

  /// 构建指定目标 IP 且保留原始 TLS SNI 主机名的 `ConnectionTask`
  static Future<ConnectionTask<Socket>> connectToIpWithSni({
    required Uri uri,
    required String targetIp,
  }) async {
    final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
    final rawTask = await Socket.startConnect(InternetAddress(targetIp), port);
    if (uri.scheme != 'https') {
      return rawTask;
    }
    final secureFuture = rawTask.socket.then((rawSocket) {
      return SecureSocket.secure(
        rawSocket,
        host: uri.host,
        onBadCertificate: (_) => true,
      );
    });
    return ConnectionTask.fromSocket(secureFuture, rawTask.cancel);
  }

  /// 执行带严格总超时预算的高可用 HTTP 请求
  static Future<ResilientHttpResponse?> send({
    required Uri uri,
    required String method,
    required Map<String, String> headers,
    required List<int>? bodyBytes,
    required Duration totalTimeout,
    required bool followRedirects,
  }) async {
    final deadline = DateTime.now().add(totalTimeout);
    final host = uri.host.toLowerCase();
    final isLocalOrIp = host == 'localhost' || ResilientDnsResolver.isIpLiteral(host);

    // 轨道 0：命中已验证健康 IP 缓存（0ms 跳过坏节点，直接 SNI 秒连）
    if (!isLocalOrIp) {
      final cachedIp = ResilientDnsResolver.getPreferredHealthyIp(host);
      if (cachedIp != null) {
        final budget = _sliceBudget(deadline, maxMs: 5500);
        if (budget != null) {
          final resp = await _sendOnce(
            uri: uri,
            method: method,
            headers: headers,
            bodyBytes: bodyBytes,
            timeout: budget,
            followRedirects: followRedirects,
            routeTag: 'healthy-ip($cachedIp)',
            forceDirect: true,
            fixedIp: cachedIp,
          );
          if (resp != null) return resp;
          ResilientDnsResolver.markDeadIp(host, cachedIp);
        }
      }
    }

    // 轨道 1：系统默认网络（精简快速探测上限 4.5s，避免死节点吃光全部预算）
    final firstBudget = _sliceBudget(deadline, maxMs: isLocalOrIp ? totalTimeout.inMilliseconds : 4500);
    if (firstBudget != null) {
      final first = await _sendOnce(
        uri: uri,
        method: method,
        headers: headers,
        bodyBytes: bodyBytes,
        timeout: firstBudget,
        followRedirects: followRedirects,
        routeTag: 'default',
        forceDirect: false,
      );
      if (first != null) return first;
    }

    if (isLocalOrIp) return null;

    // 记录系统 DNS 返回的候选 IP（Track 1 可能因 IPv6 或代理失败，不提前拉黑 IPv4，仅优先尝试异构 DoH IP）
    final failedSysIps = await _captureSystemIpsQuickly(host);

    // 轨道 2：仅当环境确实存在系统代理时，才尝试直连绕过失效代理（无代理直接跳过，不浪费 1ms）
    if (_hasActiveSystemProxy(uri)) {
      final directBudget = _sliceBudget(deadline, maxMs: 3500);
      if (directBudget != null) {
        final direct = await _sendOnce(
          uri: uri,
          method: method,
          headers: headers,
          bodyBytes: bodyBytes,
          timeout: directBudget,
          followRedirects: followRedirects,
          routeTag: 'direct',
          forceDirect: true,
        );
        if (direct != null) return direct;
      }
    }

    // 轨道 3：DoH 防污染安全解析 + 多 IP Happy Eyeballs 并发竞速建连（保留完整 TLS SNI）
    final remainingForDoh = _sliceBudget(deadline, maxMs: 6500);
    if (remainingForDoh == null || remainingForDoh.inMilliseconds < 1500) {
      return null;
    }

    final dohTimeout = Duration(milliseconds: (remainingForDoh.inMilliseconds * 0.4).round().clamp(1200, 2600));
    final allCandidates = await ResilientDnsResolver.resolveCandidateIpv4s(
      host,
      timeout: dohTimeout,
    );
    if (allCandidates.isEmpty) return null;
    final preferred = allCandidates.where((ip) => !failedSysIps.contains(ip)).toList();
    final fallback = allCandidates.where((ip) => failedSysIps.contains(ip)).toList();
    final candidates = preferred.isNotEmpty ? [...preferred, ...fallback] : allCandidates;

    final raceBudget = _sliceBudget(deadline, maxMs: 5000);
    if (raceBudget == null || raceBudget.inMilliseconds < 1000) return null;

    return _raceCandidateIps(
      uri: uri,
      host: host,
      candidates: candidates.take(3).toList(),
      method: method,
      headers: headers,
      bodyBytes: bodyBytes,
      timeout: raceBudget,
      followRedirects: followRedirects,
    );
  }

  /// 对前 3 个 DoH 候选 IP 并发竞速请求，首个成功返回并记住该健康 IP
  static Future<ResilientHttpResponse?> _raceCandidateIps({
    required Uri uri,
    required String host,
    required List<String> candidates,
    required String method,
    required Map<String, String> headers,
    required List<int>? bodyBytes,
    required Duration timeout,
    required bool followRedirects,
  }) async {
    final winner = Completer<ResilientHttpResponse?>();
    int pending = candidates.length;

    for (final ip in candidates) {
      _sendOnce(
        uri: uri,
        method: method,
        headers: headers,
        bodyBytes: bodyBytes,
        timeout: timeout,
        followRedirects: followRedirects,
        routeTag: 'doh-sni($ip)',
        forceDirect: true,
        fixedIp: ip,
      ).then((resp) {
        if (resp != null && !winner.isCompleted) {
          ResilientDnsResolver.rememberHealthyIp(host, ip);
          winner.complete(resp);
        } else {
          if (resp == null) ResilientDnsResolver.markDeadIp(host, ip);
          pending--;
          if (pending == 0 && !winner.isCompleted) {
            winner.complete(null);
          }
        }
      });
    }

    return winner.future.timeout(timeout + const Duration(milliseconds: 500), onTimeout: () => null);
  }

  static Future<ResilientHttpResponse?> _sendOnce({
    required Uri uri,
    required String method,
    required Map<String, String> headers,
    required List<int>? bodyBytes,
    required Duration timeout,
    required bool followRedirects,
    required String routeTag,
    required bool forceDirect,
    String? fixedIp,
  }) async {
    final connectTimeout = Duration(
      milliseconds: (timeout.inMilliseconds * 0.72).round().clamp(1500, 6000),
    );
    final client = HttpClient()
      ..connectionTimeout = connectTimeout
      ..autoUncompress = true
      ..badCertificateCallback = (_, String host, __) =>
          TlsTrustPolicy.shouldAllowInsecureHost(host, allowThirdPartyRuleHost: true);

    if (forceDirect) {
      client.findProxy = (_) => 'DIRECT';
    }
    if (fixedIp != null && fixedIp.isNotEmpty) {
      client.connectionFactory = (targetUri, _, __) {
        // 仅对初始同 host 使用固定优选 IP，跨域名重定向走正常连接
        if (targetUri.host.toLowerCase() == uri.host.toLowerCase()) {
          return connectToIpWithSni(uri: targetUri, targetIp: fixedIp);
        }
        final cached = ResilientDnsResolver.getPreferredHealthyIp(targetUri.host);
        if (cached != null) {
          return connectToIpWithSni(uri: targetUri, targetIp: cached);
        }
        final port = targetUri.hasPort ? targetUri.port : (targetUri.scheme == 'https' ? 443 : 80);
        return Socket.startConnect(targetUri.host, port).then((task) {
          if (targetUri.scheme != 'https') return task;
          return ConnectionTask.fromSocket(
            task.socket.then((s) => SecureSocket.secure(s, host: targetUri.host, onBadCertificate: (_) => true)),
            task.cancel,
          );
        });
      };
    }

    try {
      final sendResult = await HttpRedirectExecutor.send(
        client: client,
        uri: uri,
        method: method,
        headers: headers,
        bodyBytes: bodyBytes,
        timeout: timeout,
        followRedirects: followRedirects,
        preserveHeaderCase: true,
      );
      final response = sendResult.response;
      final bytesBuilder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        bytesBuilder.add(chunk);
      }

      final respHeaders = <String, String>{};
      response.headers.forEach((name, values) {
        if (values.isEmpty) return;
        final lower = name.toLowerCase();
        if (lower != 'set-cookie') respHeaders[lower] = values.join(', ');
      });
      if (sendResult.setCookies.isNotEmpty) {
        respHeaders['set-cookie'] = sendResult.setCookies.join('; ');
      }

      final finalUrl = sendResult.finalUri.toString();

      return ResilientHttpResponse(
        statusCode: response.statusCode,
        headers: respHeaders,
        bytes: bytesBuilder.takeBytes(),
        finalUrl: finalUrl,
        routeTag: routeTag,
      );
    } catch (e) {
      debugPrint('[ResilientHttpConnector] 请求失败 ($routeTag) $uri: $e');
      return null;
    } finally {
      client.close(force: true);
    }
  }

  static Duration? _sliceBudget(DateTime deadline, {required int maxMs}) {
    final remainingMs = deadline.difference(DateTime.now()).inMilliseconds;
    if (remainingMs < 600) return null;
    final effective = remainingMs < maxMs ? remainingMs : maxMs;
    return Duration(milliseconds: effective);
  }

  static bool _hasActiveSystemProxy(Uri uri) {
    try {
      return LocalMediaProxyRouter.instance.hasUsableSystemProxy(uri);
    } catch (_) {
      return false;
    }
  }

  static Future<Set<String>> _captureSystemIpsQuickly(String host) async {
    try {
      final list = await InternetAddress.lookup(host, type: InternetAddressType.IPv4)
          .timeout(const Duration(milliseconds: 800));
      return list.map((a) => a.address).toSet();
    } catch (_) {
      return const {};
    }
  }
}
