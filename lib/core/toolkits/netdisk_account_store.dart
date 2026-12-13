import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../database/app_database.dart';
import '../network/hybrid_cookie_bridge.dart';
import 'local_credential_vault_service.dart';
import 'netdisk_provider_catalog.dart';
import 'netdisk_tvbox_extend_helper.dart';

export 'netdisk_provider_catalog.dart' show NetdiskProviderMeta, kNetdiskProviderCatalog;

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

/// 八大主流网盘（夸克 / UC / 百度 / 阿里 / 迅雷 / 115 / 天翼 / 123）本机账号凭据仓库（仅保存于本地 SQLite KV 与 HybridCookieBridge）
class NetdiskAccountStore {
  NetdiskAccountStore._();

  static const String storageKey = 'dsl_netdisk_accounts_v1';

  static const Map<String, NetdiskProviderMeta> providers = kNetdiskProviderCatalog;

  static final Map<String, NetdiskAccountRecord> _memoryCache = {};
  static bool _memoryLoaded = false;
  static Future<Map<String, NetdiskAccountRecord>>? _loadingAll;
  static bool _isSyncingBridge = false;

  static bool get hasLoadedMemoryCache => _memoryLoaded;

  static bool hasLoggedInMemory(String provider) =>
      _memoryCache[normalizeProvider(provider)]?.isLoggedIn ?? false;

  static Future<void> ensureLoaded() async {
    if (_memoryLoaded) return;
    await (_loadingAll ??= loadAll().whenComplete(() => _loadingAll = null));
  }

  static String? matchProviderByHost(String host, {bool includeStreamDomains = false}) {
    for (final meta in kNetdiskProviderCatalog.values) {
      if (meta.matchesHost(host, includeStreamDomains: includeStreamDomains)) {
        return meta.provider;
      }
    }
    return null;
  }

  static bool hasValidAuthCookie(String provider, String rawCookie) {
    final clean = rawCookie.trim();
    if (clean.isEmpty) return false;
    final meta = metaOf(provider);
    if (meta.allowRawToken && !clean.contains('=')) {
      return clean.length >= 6;
    }
    final authKeys = meta.authCookieKeys.map((e) => e.toLowerCase()).toSet();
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
    for (final vk in metaOf(key).hikerVarKeys) {
      try {
        await AppDatabase.instance.putVar(vk, val);
      } catch (_) {}
    }
  }

  static String normalizeProvider(String raw) {
    final p = raw.trim().toLowerCase();
    if (kNetdiskProviderCatalog.containsKey(p)) return p;
    for (final meta in kNetdiskProviderCatalog.values) {
      if (meta.aliases.contains(p)) return meta.provider;
    }
    for (final meta in kNetdiskProviderCatalog.values) {
      final longAlias = meta.aliases.where((a) => !RegExp(r'^[\da-z]{1,4}$').hasMatch(a));
      if (longAlias.any(p.contains)) return meta.provider;
    }
    return 'quark';
  }

  /// Recognizes an explicit provider-auth diagnostic without exposing credentials.
  static String? providerFromAuthDiagnostic(String diagnostic) {
    final text = diagnostic.toLowerCase();
    if (!text.contains('auth') &&
        !text.contains('cookie') &&
        !text.contains('token') &&
        !text.contains('认证') &&
        !text.contains('登录')) {
      return null;
    }
    for (final meta in kNetdiskProviderCatalog.values) {
      for (final rawAlias in meta.aliases) {
        final alias = rawAlias.toLowerCase();
        final matches = RegExp(r'^[a-z0-9]+$').hasMatch(alias)
            ? RegExp('(^|[^a-z0-9])${RegExp.escape(alias)}([^a-z0-9]|\$)')
                .hasMatch(text)
            : text.contains(alias);
        if (matches) return meta.provider;
      }
    }
    return null;
  }

  static NetdiskProviderMeta metaOf(String provider) =>
      providers[normalizeProvider(provider)]!;

  static Future<Map<String, NetdiskAccountRecord>> loadAll() async {
    final result = <String, NetdiskAccountRecord>{
      for (final p in providers.keys) p: NetdiskAccountRecord(provider: p),
    };
    try {
      final fetched = await Future.wait<dynamic>([
        AppDatabase.instance.getVar(storageKey),
        LocalCredentialVaultService.loadNamespace('netdisk'),
      ]);
      final raw = fetched[0] as String?;
      final vaultMap = fetched[1] as Map<String, LocalVaultRecord>;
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
      for (final p in providers.keys) {
        final vr = vaultMap[p];
        if (vr != null && vr.isLoggedIn && (!result[p]!.isLoggedIn || vr.updatedAtMs >= result[p]!.updatedAtMs)) {
          result[p] = NetdiskAccountRecord(
            provider: p,
            cookie: vr.secret,
            accountName: vr.accountName,
            updatedAtMs: vr.updatedAtMs,
          );
        }
      }
    } catch (_) {}
    _memoryCache
      ..clear()
      ..addAll(result);
    _memoryLoaded = true;
    return result;
  }

  static Future<NetdiskAccountRecord> getAccount(String provider) async {
    final key = normalizeProvider(provider);
    final all = await loadAll();
    return all[key] ?? NetdiskAccountRecord(provider: key);
  }

  @visibleForTesting
  static Future<String> Function(String provider)? debugCredentialOverride;

  static Future<String> getCredential(String provider) async {
    final over = debugCredentialOverride;
    if (over != null) return (await over(normalizeProvider(provider))).trim();
    return (await getAccount(provider)).cookie.trim();
  }

  static Future<void> refreshCookieIfPersisted(String provider, String refreshedCookie) async {
    if (debugCredentialOverride != null || refreshedCookie.trim().isEmpty) return;
    try {
      await saveAccount(provider, refreshedCookie);
    } catch (_) {}
  }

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
    final meta = metaOf(key);
    try {
      await LocalCredentialVaultService.saveSecret(
        'netdisk',
        key,
        cleanCookie,
        accountName: accountName.trim(),
        ruleMap: {
          'title': meta.title,
          'iconColor': meta.iconColor,
          'referer': meta.referer,
          'tokenOnly': meta.tokenOnly,
          'bearerTokenHeader': meta.bearerTokenHeader,
          'cookieDomains': meta.cookieDomains,
          'streamDomains': meta.streamDomains,
          'extendKeys': meta.tvboxExtendKeys,
          'hikerVarKeys': meta.hikerVarKeys,
        },
      );
    } catch (_) {}
    _isSyncingBridge = true;
    try {
      for (final domain in meta.cookieDomains) {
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
    try {
      await LocalCredentialVaultService.clearSecret('netdisk', key);
    } catch (_) {}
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
    for (final meta in kNetdiskProviderCatalog.values) {
      if (meta.hikerVarKeys.contains(varKey)) {
        provider = meta.provider;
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
    _memoryLoaded = true;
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

  /// 将本机已登录网盘 Cookie / Token 非覆盖式合并到 TVBox Spider extend 配置中
  static Future<String> buildTvboxExtend(
    String rawExt, {
    String providerHint = '',
  }) =>
      NetdiskTvboxExtendHelper.buildTvboxExtend(
        rawExt,
        providerHint: providerHint,
      );

  /// 统一合并动态凭据规则库（LocalCredentialVaultService）与内置网盘目录（NetdiskAccountStore）的 extend 配置
  static Future<String> buildMergedTvboxExtend(
    String rawExt, {
    String namespace = 'netdisk',
    String providerHint = '',
  }) =>
      NetdiskTvboxExtendHelper.buildMergedTvboxExtend(
        rawExt,
        namespace: namespace,
        providerHint: providerHint,
      );

  /// 提取当前作用域命中提供方的本机凭据映射（仅供原生沙箱同步，严格按提供方隔离）
  static Future<Map<String, String>> collectScopedTvboxCredentials(
    String rawExt, {
    String namespace = 'netdisk',
    String providerHint = '',
  }) =>
      NetdiskTvboxExtendHelper.collectScopedCredentials(
        rawExt,
        namespace: namespace,
        providerHint: providerHint,
        credentialOverride: debugCredentialOverride,
      );

  /// 同步查询内存缓存中的网盘请求头，供 LocalMediaProxyService 补齐防盗链头
  static Map<String, String> matchCloudStreamHeadersSync(String streamUrl) {
    final host = (Uri.tryParse(streamUrl)?.host ?? '').toLowerCase();
    final provider = matchProviderByHost(host, includeStreamDomains: true);
    if (provider == null) return const {};
    final meta = metaOf(provider);
    final cred = _memoryCache[provider]?.cookie.trim() ?? '';
    return {
      'Referer': meta.referer,
      if (!meta.tokenOnly && cred.isNotEmpty)
        if (meta.bearerTokenHeader && !cred.contains('='))
          'Authorization': 'Bearer $cred'
        else
          'Cookie': cred,
    };
  }
}
