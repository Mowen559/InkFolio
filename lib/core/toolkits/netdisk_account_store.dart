import 'dart:convert';
import '../database/app_database.dart';
import '../network/hybrid_cookie_bridge.dart';

/// 网盘账号提供方元信息（仅含官方登录页与域名映射，零预置凭据）
class NetdiskProviderMeta {
  final String provider;
  final String title;
  final String loginUrl;
  final String referer;
  final String iconColor;
  final List<String> cookieDomains;
  final List<String> authCookieKeys;

  const NetdiskProviderMeta({
    required this.provider,
    required this.title,
    required this.loginUrl,
    required this.referer,
    required this.iconColor,
    required this.cookieDomains,
    required this.authCookieKeys,
  });
}

/// 单条网盘账号本机持久化记录（绝不参与云端同步）
class NetdiskAccountRecord {
  final String provider;
  final String cookie;
  final String accountName;
  final int updatedAtMs;

  const NetdiskAccountRecord({
    required this.provider,
    this.cookie = '',
    this.accountName = '',
    this.updatedAtMs = 0,
  });

  bool get isLoggedIn => cookie.trim().isNotEmpty;

  String get statusText {
    if (!isLoggedIn) return '未登录';
    final cleanName = accountName.trim();
    return cleanName.isNotEmpty ? '已登录 · $cleanName' : '已登录';
  }

  String get maskedPreview {
    final c = cookie.trim();
    if (c.isEmpty) return '';
    if (c.length <= 24) return c;
    return '${c.substring(0, 14)}...${c.substring(c.length - 8)}';
  }

  factory NetdiskAccountRecord.fromJson(String provider, Map<String, dynamic> j) =>
      NetdiskAccountRecord(
        provider: provider,
        cookie: j['cookie']?.toString() ?? '',
        accountName: j['accountName']?.toString() ?? '',
        updatedAtMs: int.tryParse('${j['updatedAtMs'] ?? 0}') ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'provider': provider,
        'cookie': cookie,
        'accountName': accountName,
        'updatedAtMs': updatedAtMs,
      };
}

/// 夸克 / UC / 百度 / 阿里云盘本机账号凭据仓库（仅保存于本地 SQLite KV 与 HybridCookieBridge）
class NetdiskAccountStore {
  NetdiskAccountStore._();

  static const String storageKey = 'dsl_netdisk_accounts_v1';

  static const Map<String, NetdiskProviderMeta> providers = {
    'quark': NetdiskProviderMeta(
      provider: 'quark',
      title: '夸克网盘',
      loginUrl: 'https://pan.quark.cn/',
      referer: 'https://pan.quark.cn/',
      iconColor: 'blue',
      cookieDomains: ['pan.quark.cn', 'drive.quark.cn', 'drive-pc.quark.cn', 'quark.cn'],
      authCookieKeys: ['__puus', 'Video-Auth'],
    ),
    'uc': NetdiskProviderMeta(
      provider: 'uc',
      title: 'UC 网盘',
      loginUrl: 'https://drive.uc.cn/',
      referer: 'https://drive.uc.cn/',
      iconColor: 'amber',
      cookieDomains: ['drive.uc.cn', 'uc.cn', 'www.uc.cn'],
      authCookieKeys: ['__puus', 'Video-Auth'],
    ),
    'baidu': NetdiskProviderMeta(
      provider: 'baidu',
      title: '百度网盘',
      loginUrl: 'https://pan.baidu.com/',
      referer: 'https://pan.baidu.com/',
      iconColor: 'purple',
      cookieDomains: ['pan.baidu.com', 'yun.baidu.com', 'baidu.com'],
      authCookieKeys: ['BDUSS', 'STOKEN'],
    ),
    'alipan': NetdiskProviderMeta(
      provider: 'alipan',
      title: '阿里云盘',
      loginUrl: 'https://www.aliyundrive.com/',
      referer: 'https://www.aliyundrive.com/',
      iconColor: 'indigo',
      cookieDomains: ['aliyundrive.com', 'alipan.com'],
      authCookieKeys: ['refresh_token', 'token'],
    ),
  };

  static final Map<String, NetdiskAccountRecord> _memoryCache = {};
  static bool _isSyncingBridge = false;

  static const Map<String, List<String>> _hikerVarKeys = {
    'quark': ['quark_cookie', 'quarkCookie'],
    'uc': ['uc_cookie', 'ucCookie'],
    'baidu': ['baidu_cookie', 'baiduCookie'],
    'alipan': ['ali_token', 'alipan_token'],
  };

  static String? matchProviderByHost(String host) {
    final h = host.trim().toLowerCase();
    if (h.isEmpty) return null;
    if (h == 'quark.cn' || h.endsWith('.quark.cn')) return 'quark';
    if (h == 'uc.cn' || h.endsWith('.uc.cn')) return 'uc';
    if (h == 'baidu.com' || h.endsWith('.baidu.com') || h.endsWith('.baidupcs.com')) return 'baidu';
    return null;
  }

  static bool hasValidAuthCookie(String provider, String rawCookie) {
    final clean = rawCookie.trim();
    if (clean.isEmpty) return false;
    final key = normalizeProvider(provider);
    if (key == 'alipan') return true;
    final authKeys = metaOf(key).authCookieKeys.map((e) => e.toLowerCase()).toSet();
    for (final part in clean.split(';')) {
      final idx = part.indexOf('=');
      if (idx <= 0) continue;
      final name = part.substring(0, idx).trim().toLowerCase();
      final val = part.substring(idx + 1).trim();
      if (val.isNotEmpty && authKeys.contains(name)) return true;
    }
    return false;
  }

  static Future<void> _syncHikerVars(String key, String val) async {
    final varKeys = _hikerVarKeys[key];
    if (varKeys == null) return;
    for (final vk in varKeys) {
      try {
        await AppDatabase.instance.putVar(vk, val);
      } catch (_) {}
    }
  }

  static String normalizeProvider(String raw) {
    final p = raw.trim().toLowerCase();
    if (p == 'quark' || p == 'uc' || p == 'baidu' || p == 'alipan') return p;
    if (p == 'aliyun' || p == 'aliyundrive' || p.contains('阿里')) return 'alipan';
    if (p.contains('百度')) return 'baidu';
    if (p == 'uc网盘' || p == 'uc 云盘') return 'uc';
    return 'quark';
  }

  static NetdiskProviderMeta metaOf(String provider) =>
      providers[normalizeProvider(provider)]!;

  static Future<Map<String, NetdiskAccountRecord>> loadAll() async {
    final result = <String, NetdiskAccountRecord>{
      for (final p in providers.keys) p: NetdiskAccountRecord(provider: p),
    };
    try {
      final raw = await AppDatabase.instance.getVar(storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final p in providers.keys) {
            final item = decoded[p];
            if (item is Map) {
              result[p] = NetdiskAccountRecord.fromJson(p, Map<String, dynamic>.from(item));
            }
          }
        }
      }
    } catch (_) {}
    _memoryCache
      ..clear()
      ..addAll(result);
    return result;
  }

  static Future<NetdiskAccountRecord> getAccount(String provider) async {
    final key = normalizeProvider(provider);
    final all = await loadAll();
    return all[key] ?? NetdiskAccountRecord(provider: key);
  }

  static Future<String> getCredential(String provider) async =>
      (await getAccount(provider)).cookie.trim();

  static Future<Map<String, dynamic>> saveAccount(
    String provider,
    String cookie, {
    String accountName = '',
  }) async {
    final key = normalizeProvider(provider);
    final cleanCookie = cookie.trim();
    if (cleanCookie.isEmpty) {
      throw ArgumentError('Cookie 不能为空');
    }
    final all = await loadAll();
    all[key] = NetdiskAccountRecord(
      provider: key,
      cookie: cleanCookie,
      accountName: accountName.trim(),
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _persistAll(all);
    await _syncHikerVars(key, cleanCookie);
    _isSyncingBridge = true;
    try {
      for (final domain in metaOf(key).cookieDomains) {
        HybridCookieBridge.instance.saveCookie(domain, cleanCookie, skipNetdiskSync: true);
      }
    } finally {
      _isSyncingBridge = false;
    }
    return getStatusesMap();
  }

  static Future<Map<String, dynamic>> clearAccount(String provider) async {
    final key = normalizeProvider(provider);
    final all = await loadAll();
    all[key] = NetdiskAccountRecord(provider: key);
    await _persistAll(all);
    await _syncHikerVars(key, '');
    for (final domain in metaOf(key).cookieDomains) {
      HybridCookieBridge.instance.removeDomainCookie(domain);
      try {
        await AppDatabase.instance.putVar('$domain@cookie', '');
      } catch (_) {}
    }
    return getStatusesMap();
  }

  /// 由 HybridCookieBridge 反向同步网盘登录态至本机仓库（仅命中核心鉴权字段时触发）
  static Future<void> syncFromBridgeCookie(String host, String cookie) async {
    if (_isSyncingBridge) return;
    final provider = matchProviderByHost(host);
    if (provider == null || !hasValidAuthCookie(provider, cookie)) return;
    final cleanCookie = cookie.trim();
    final current = await getAccount(provider);
    if (current.cookie.trim() == cleanCookie) return;
    final all = await loadAll();
    all[provider] = NetdiskAccountRecord(
      provider: provider,
      cookie: cleanCookie,
      accountName: current.accountName.isNotEmpty ? current.accountName : '海阔同步',
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _persistAll(all);
    await _syncHikerVars(provider, cleanCookie);
  }

  /// 由海阔规则 setItem 通用网盘键反向同步至本机仓库
  static Future<void> syncFromHikerVar(String varKey, String value) async {
    String? provider;
    for (final entry in _hikerVarKeys.entries) {
      if (entry.value.contains(varKey)) {
        provider = entry.key;
        break;
      }
    }
    if (provider == null || !hasValidAuthCookie(provider, value)) return;
    final current = await getAccount(provider);
    if (current.cookie.trim() == value.trim()) return;
    await saveAccount(
      provider,
      value,
      accountName: current.accountName.isNotEmpty ? current.accountName : '海阔同步',
    );
  }

  static Future<void> _persistAll(Map<String, NetdiskAccountRecord> all) async {
    _memoryCache
      ..clear()
      ..addAll(all);
    final payload = <String, dynamic>{
      for (final entry in all.entries)
        if (entry.value.isLoggedIn) entry.key: entry.value.toJson(),
    };
    await AppDatabase.instance.putVar(storageKey, jsonEncode(payload));
  }

  static Future<Map<String, dynamic>> getStatusesMap() async {
    final all = await loadAll();
    var loggedCount = 0;
    final out = <String, dynamic>{};
    for (final key in providers.keys) {
      final rec = all[key] ?? NetdiskAccountRecord(provider: key);
      if (rec.isLoggedIn) loggedCount++;
      out[key] = {
        'provider': key,
        'title': metaOf(key).title,
        'loggedIn': rec.isLoggedIn,
        'statusText': rec.statusText,
        'accountName': rec.accountName,
        'updatedAtMs': rec.updatedAtMs,
      };
    }
    out['summaryText'] = loggedCount > 0 ? '已登录 $loggedCount/${providers.length}' : '未登录';
    out['loggedCount'] = loggedCount;
    return out;
  }

  static Future<List<Map<String, dynamic>>> listAccountRows() async {
    final statuses = await getStatusesMap();
    return providers.keys.map((key) {
      final meta = metaOf(key);
      final st = Map<String, dynamic>.from(statuses[key] as Map);
      return {
        ...st,
        'iconColor': meta.iconColor,
      };
    }).toList();
  }

  /// 将本机已登录网盘 Cookie 非覆盖式合并到 TVBox Spider extend 配置中
  static Future<String> buildTvboxExtend(String rawExt) async {
    final all = await loadAll();
    final cookies = <String, String>{};
    final q = all['quark']?.cookie.trim() ?? '';
    final u = all['uc']?.cookie.trim() ?? '';
    final b = all['baidu']?.cookie.trim() ?? '';
    if (q.isNotEmpty) {
      cookies['quark_cookie'] = q;
      cookies['quarkCookie'] = q;
    }
    if (u.isNotEmpty) {
      cookies['uc_cookie'] = u;
      cookies['ucCookie'] = u;
    }
    if (b.isNotEmpty) {
      cookies['baidu_cookie'] = b;
      cookies['baiduCookie'] = b;
    }
    final ali = all['alipan']?.cookie.trim() ?? '';
    if (ali.isNotEmpty) {
      cookies['ali_token'] = ali;
      cookies['alipan_token'] = ali;
      cookies['token'] = ali;
    }
    if (cookies.isEmpty) return rawExt;

    final trimmed = rawExt.trim();
    if (trimmed.isEmpty) return jsonEncode(cookies);
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          final merged = Map<String, dynamic>.from(decoded);
          cookies.forEach((k, v) => merged.putIfAbsent(k, () => v));
          return jsonEncode(merged);
        }
      } catch (_) {}
    }
    return rawExt;
  }

  /// 同步查询内存缓存中的网盘请求头，供 LocalMediaProxyService 补齐防盗链头
  static Map<String, String> matchCloudStreamHeadersSync(String streamUrl) {
    final uri = Uri.tryParse(streamUrl);
    final host = (uri?.host ?? '').toLowerCase();
    if (host.isEmpty) return const {};

    String? provider;
    if (host == 'quark.cn' || host.endsWith('.quark.cn')) {
      provider = 'quark';
    } else if (host == 'uc.cn' || host.endsWith('.uc.cn')) {
      provider = 'uc';
    } else if (host == 'baidu.com' ||
        host.endsWith('.baidu.com') ||
        host.endsWith('.baidupcs.com')) {
      provider = 'baidu';
    } else if (host == 'aliyundrive.com' ||
        host.endsWith('.aliyundrive.com') ||
        host == 'alipan.com' ||
        host.endsWith('.alipan.com')) {
      provider = 'alipan';
    }
    if (provider == null) return const {};
    final meta = metaOf(provider);
    final cookie = _memoryCache[provider]?.cookie.trim() ?? '';
    return {
      'Referer': meta.referer,
      if (provider != 'alipan' && cookie.isNotEmpty) 'Cookie': cookie,
    };
  }
}
