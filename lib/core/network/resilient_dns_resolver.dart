import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'tls_trust_policy.dart';

/// 通用多源 DoH（DNS-over-HTTPS）防污染安全解析与优选健康 IP 缓存中枢
///
/// 100% 通用中立组件，无任何站点硬编码：
/// 1. 直连纯 IP 公共 DoH（阿里 `223.5.5.5` / 腾讯 `1.12.12.12`），彻底绕过运营商 DNS 污染与过期死节点缓存；
/// 2. 自动过滤无效/私网污染 IP 与近期失败的黑名单死节点；
/// 3. 缓存每个域名的优选健康 IP（默认 5 分钟），后续同域名请求 0ms 直连加速。
class ResilientDnsResolver {
  ResilientDnsResolver._();

  static const Duration healthyTtl = Duration(minutes: 5);
  static const Duration deadIpTtl = Duration(minutes: 3);

  /// 纯 IP 直连公共 DoH 端点（避免再次触发被污染的系统 DNS）
  static const List<String> defaultDohEndpoints = [
    'https://223.5.5.5/resolve',
    'https://1.12.12.12/resolve',
  ];

  static final Map<String, ({String ip, DateTime expiresAt})> _healthyIpCache = {};
  static final Map<String, DateTime> _deadIpCache = {};

  /// 供测试注入自定义 DoH 查询函数（默认使用真实 HTTPS 请求）
  static Future<List<String>> Function(String host, Duration timeout)? customDohLookup;

  /// 重置全部缓存（用于测试或网络环境切换）
  static void clearCache() {
    _healthyIpCache.clear();
    _deadIpCache.clear();
  }

  /// 获取该域名当前仍在有效期内的优选健康 IP
  static String? getPreferredHealthyIp(String host) {
    final key = host.trim().toLowerCase();
    if (key.isEmpty || isIpLiteral(key)) return null;
    final entry = _healthyIpCache[key];
    if (entry == null) return null;
    if (DateTime.now().isAfter(entry.expiresAt) || isDeadIp(key, entry.ip)) {
      _healthyIpCache.remove(key);
      return null;
    }
    return entry.ip;
  }

  /// 记住某个域名已验证可连通的健康 IP
  static void rememberHealthyIp(String host, String ip) {
    final key = host.trim().toLowerCase();
    final cleanIp = ip.trim();
    if (key.isEmpty || !_isUsablePublicIpv4(cleanIp)) return;
    _deadIpCache.remove('$key|$cleanIp');
    _healthyIpCache[key] = (
      ip: cleanIp,
      expiresAt: DateTime.now().add(healthyTtl),
    );
  }

  /// 将不可达/超时的坏节点 IP 加入短期黑名单，避免反复撞墙
  static void markDeadIp(String host, String ip) {
    final key = host.trim().toLowerCase();
    final cleanIp = ip.trim();
    if (key.isEmpty || cleanIp.isEmpty) return;
    _deadIpCache['$key|$cleanIp'] = DateTime.now().add(deadIpTtl);
    final healthy = _healthyIpCache[key];
    if (healthy != null && healthy.ip == cleanIp) {
      _healthyIpCache.remove(key);
    }
  }

  /// 判断指定 host+ip 是否在死节点黑名单期内
  static bool isDeadIp(String host, String ip) {
    final cacheKey = '${host.trim().toLowerCase()}|${ip.trim()}';
    final expiry = _deadIpCache[cacheKey];
    if (expiry == null) return false;
    if (DateTime.now().isAfter(expiry)) {
      _deadIpCache.remove(cacheKey);
      return false;
    }
    return true;
  }

  static bool isIpLiteral(String host) => InternetAddress.tryParse(host.trim()) != null;

  /// 解析目标域名的候选健康 IPv4 列表（DoH 优先 + 系统 DNS 补全，自动剔除死节点与污染 IP）
  static Future<List<String>> resolveCandidateIpv4s(
    String host, {
    Duration timeout = const Duration(milliseconds: 2800),
    Set<String> excludeIps = const {},
  }) async {
    final cleanHost = host.trim().toLowerCase();
    if (cleanHost.isEmpty || isIpLiteral(cleanHost)) return const [];

    final dohFuture = customDohLookup != null
        ? customDohLookup!(cleanHost, timeout)
        : _queryAllDohEndpoints(cleanHost, timeout);
    final sysFuture = _lookupSystemIpv4s(cleanHost, timeout);

    final results = await Future.wait([dohFuture, sysFuture]);
    final dohIps = results[0];
    final sysIps = results[1];

    final ordered = <String>[];
    final seen = <String>{};

    void addAllFiltered(List<String> source) {
      for (final ip in source) {
        final c = ip.trim();
        if (!_isUsablePublicIpv4(c)) continue;
        if (excludeIps.contains(c) || isDeadIp(cleanHost, c)) continue;
        if (seen.add(c)) ordered.add(c);
      }
    }

    // DoH 结果优先排在前面（直接绕过运营商缓存的死节点），再补充系统 DNS 异构 IP
    addAllFiltered(dohIps);
    addAllFiltered(sysIps);
    return ordered;
  }

  /// 从标准 DoH JSON 响应中提取有效 IPv4 A 记录（纯函数，支持直接单测）
  static List<String> parseDohJsonResponse(String body) {
    if (body.trim().isEmpty) return const [];
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return const [];
      final answers = decoded['Answer'];
      if (answers is! List) return const [];

      final ips = <String>[];
      for (final item in answers) {
        if (item is! Map) continue;
        if (item['type'] != 1) continue; // 仅取 A 记录 (IPv4)
        final data = item['data']?.toString().trim() ?? '';
        if (_isUsablePublicIpv4(data) && !ips.contains(data)) {
          ips.add(data);
        }
      }
      return ips;
    } catch (_) {
      return const [];
    }
  }

  static Future<List<String>> _queryAllDohEndpoints(String host, Duration timeout) async {
    final merged = <String>[];
    final tasks = defaultDohEndpoints.map((ep) => _querySingleDoh(ep, host, timeout)).toList();
    final lists = await Future.wait(tasks);
    for (final list in lists) {
      for (final ip in list) {
        if (!merged.contains(ip)) merged.add(ip);
      }
    }
    return merged;
  }

  static Future<List<String>> _querySingleDoh(
    String endpoint,
    String host,
    Duration timeout,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = timeout
      ..badCertificateCallback = (_, String host, __) =>
          TlsTrustPolicy.shouldAllowInsecureHost(host, allowThirdPartyRuleHost: true);
    client.findProxy = (_) => 'DIRECT';
    try {
      final uri = Uri.parse('$endpoint?name=${Uri.encodeQueryComponent(host)}&type=A');
      final req = await client.getUrl(uri).timeout(timeout);
      req.headers.set(HttpHeaders.acceptHeader, 'application/dns-json');
      final resp = await req.close().timeout(timeout);
      if (resp.statusCode != 200) return const [];
      final body = await utf8.decoder.bind(resp).join().timeout(timeout);
      return parseDohJsonResponse(body);
    } catch (_) {
      return const [];
    } finally {
      client.close(force: true);
    }
  }

  static Future<List<String>> _lookupSystemIpv4s(String host, Duration timeout) async {
    try {
      final addrs = await InternetAddress.lookup(host, type: InternetAddressType.IPv4).timeout(timeout);
      return addrs.map((a) => a.address).toList();
    } catch (_) {
      return const [];
    }
  }

  static bool _isUsablePublicIpv4(String ip) {
    final addr = InternetAddress.tryParse(ip);
    if (addr == null || addr.type != InternetAddressType.IPv4) return false;
    final parts = ip.split('.');
    if (parts.length != 4) return false;
    final a = int.tryParse(parts[0]) ?? -1;
    final b = int.tryParse(parts[1]) ?? -1;
    if (a <= 0 || a == 127 || a == 10 || a >= 224) return false;
    if (a == 192 && b == 168) return false;
    if (a == 169 && b == 254) return false;
    if (a == 172 && b >= 16 && b <= 31) return false;
    return true;
  }
}
