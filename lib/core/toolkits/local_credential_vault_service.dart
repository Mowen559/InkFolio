import 'dart:async';
import 'dart:convert';
import '../database/app_database.dart';
import '../network/hybrid_cookie_bridge.dart';

/// 动态凭据与代理请求头规则描述（零业务域名硬编码，完全由工具包声明注册）
class LocalVaultRule {
  final String namespace;
  final String key;
  final String title;
  final String iconColor;
  final String referer;
  final bool tokenOnly;
  final bool bearerTokenHeader;
  final List<String> cookieDomains;
  final List<String> streamDomains;
  final List<String> extendKeys;
  final List<String> hikerVarKeys;
  final Map<String, dynamic> extra;

  const LocalVaultRule({
    required this.namespace,
    required this.key,
    this.title = '',
    this.iconColor = 'blue',
    this.referer = '',
    this.tokenOnly = false,
    this.bearerTokenHeader = false,
    this.cookieDomains = const [],
    this.streamDomains = const [],
    this.extendKeys = const [],
    this.hikerVarKeys = const [],
    this.extra = const {},
  });

  factory LocalVaultRule.fromJson(String namespace, Map<String, dynamic> json) {
    List<String> strList(dynamic raw) =>
        raw is List ? raw.map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList() : const [];
    const reserved = {
      'namespace',
      'key',
      'provider',
      'title',
      'iconColor',
      'referer',
      'tokenOnly',
      'bearerTokenHeader',
      'cookieDomains',
      'streamDomains',
      'extendKeys',
      'hikerVarKeys',
    };
    final extra = <String, dynamic>{};
    json.forEach((k, v) {
      if (!reserved.contains(k)) extra[k] = v;
    });

    return LocalVaultRule(
      namespace: namespace,
      key: '${json['key'] ?? json['provider'] ?? ''}'.trim(),
      title: '${json['title'] ?? json['key'] ?? ''}'.trim(),
      iconColor: '${json['iconColor'] ?? 'blue'}'.trim(),
      referer: '${json['referer'] ?? ''}'.trim(),
      tokenOnly: json['tokenOnly'] == true,
      bearerTokenHeader: json['bearerTokenHeader'] == true,
      cookieDomains: strList(json['cookieDomains']),
      streamDomains: strList(json['streamDomains']),
      extendKeys: strList(json['extendKeys']),
      hikerVarKeys: strList(json['hikerVarKeys']),
      extra: extra,
    );
  }

  Map<String, dynamic> toJson() => {
        ...extra,
        'namespace': namespace,
        'key': key,
        'title': title,
        'iconColor': iconColor,
        'referer': referer,
        'tokenOnly': tokenOnly,
        'bearerTokenHeader': bearerTokenHeader,
        'cookieDomains': cookieDomains,
        'streamDomains': streamDomains,
        'extendKeys': extendKeys,
        'hikerVarKeys': hikerVarKeys,
      };

  bool matchesHost(String host) {
    final h = host.trim().toLowerCase();
    if (h.isEmpty) return false;
    bool hit(String d) {
      final ld = d.toLowerCase();
      return h == ld || h.endsWith('.$ld');
    }

    return cookieDomains.any(hit) || streamDomains.any(hit);
  }
}

class LocalVaultRecord {
  final String key;
  final String secret;
  final String accountName;
  final int updatedAtMs;

  const LocalVaultRecord({
    required this.key,
    this.secret = '',
    this.accountName = '',
    this.updatedAtMs = 0,
  });

  bool get isLoggedIn => secret.trim().isNotEmpty;

  String get statusText {
    if (!isLoggedIn) return '未登录';
    final name = accountName.trim();
    return name.isNotEmpty ? '已登录 · $name' : '已登录';
  }

  String get maskedPreview {
    final s = secret.trim();
    if (s.isEmpty) return '';
    if (s.length <= 24) return s;
    return '${s.substring(0, 14)}...${s.substring(s.length - 8)}';
  }

  factory LocalVaultRecord.fromJson(String key, Map<String, dynamic> json) => LocalVaultRecord(
        key: key,
        secret: json['secret']?.toString() ?? '',
        accountName: json['accountName']?.toString() ?? '',
        updatedAtMs: int.tryParse('${json['updatedAtMs'] ?? 0}') ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'key': key,
        'secret': secret,
        'accountName': accountName,
        'updatedAtMs': updatedAtMs,
      };
}

/// 纯中立本机凭据池与动态代理请求头注册服务（绝不上云同步）
class LocalCredentialVaultService {
  LocalCredentialVaultService._();

  static const String storageKey = 'dsl_local_vault_v1';
  static const String rulesStorageKey = 'dsl_local_vault_rules_v1';

  static final Map<String, Map<String, LocalVaultRule>> _rulesByNs = {};
  static final Map<String, Map<String, LocalVaultRecord>> _memoryCache = {};
  static bool _rulesLoadedFromDb = false;

  static void resetForTest() {
    _rulesByNs.clear();
    _memoryCache.clear();
    _rulesLoadedFromDb = false;
  }

  static Future<void> ensureRulesLoaded() async {
    if (_rulesLoadedFromDb) return;
    _rulesLoadedFromDb = true;
    try {
      final raw = await AppDatabase.instance.getVar(rulesStorageKey);
      if (raw == null || raw.trim().isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      decoded.forEach((nsKey, rawMap) {
        if (rawMap is Map) {
          final ns = '$nsKey'.trim().isEmpty ? 'default' : '$nsKey'.trim();
          final target = _rulesByNs.putIfAbsent(ns, () => <String, LocalVaultRule>{});
          rawMap.forEach((rk, rv) {
            if (rv is Map) {
              final rule = LocalVaultRule.fromJson(ns, Map<String, dynamic>.from(rv));
              if (rule.key.isNotEmpty) target.putIfAbsent(rule.key, () => rule);
            }
          });
        }
      });
    } catch (_) {}
  }

  static Future<void> _persistRules() async {
    try {
      final payload = <String, dynamic>{
        for (final nsEntry in _rulesByNs.entries)
          nsEntry.key: {
            for (final rEntry in nsEntry.value.entries) rEntry.key: rEntry.value.toJson(),
          },
      };
      await AppDatabase.instance.putVar(rulesStorageKey, jsonEncode(payload));
    } catch (_) {}
  }

  static void registerRules(String namespace, List<dynamic> rawRules) {
    final ns = namespace.trim().isEmpty ? 'default' : namespace.trim();
    final map = _rulesByNs.putIfAbsent(ns, () => <String, LocalVaultRule>{});
    var changed = false;
    for (final raw in rawRules) {
      if (raw is! Map) continue;
      final rule = LocalVaultRule.fromJson(ns, Map<String, dynamic>.from(raw));
      if (rule.key.isNotEmpty) {
        map[rule.key] = rule;
        changed = true;
      }
    }
    if (changed) {
      unawaited(_persistRules());
    }
  }

  static Future<Map<String, LocalVaultRecord>> loadNamespace(String namespace) async {
    await ensureRulesLoaded();
    final ns = namespace.trim().isEmpty ? 'default' : namespace.trim();
    final out = <String, LocalVaultRecord>{};
    try {
      final raw = await AppDatabase.instance.getVar(storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map && decoded[ns] is Map) {
          (decoded[ns] as Map).forEach((k, v) {
            if (v is Map) {
              out['$k'] = LocalVaultRecord.fromJson('$k', Map<String, dynamic>.from(v));
            }
          });
        }
      }
    } catch (_) {}
    _memoryCache[ns] = Map<String, LocalVaultRecord>.from(out);
    return out;
  }

  static Future<void> _persistNamespace(String ns, Map<String, LocalVaultRecord> nsMap) async {
    _memoryCache[ns] = Map<String, LocalVaultRecord>.from(nsMap);
    Map<String, dynamic> root = {};
    try {
      final raw = await AppDatabase.instance.getVar(storageKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final d = jsonDecode(raw);
        if (d is Map) root = Map<String, dynamic>.from(d);
      }
    } catch (_) {}
    final cleaned = <String, dynamic>{
      for (final e in nsMap.entries)
        if (e.value.isLoggedIn) e.key: e.value.toJson(),
    };
    if (cleaned.isEmpty) {
      root.remove(ns);
    } else {
      root[ns] = cleaned;
    }
    await AppDatabase.instance.putVar(storageKey, jsonEncode(root));
  }

  static Future<Map<String, dynamic>> saveSecret(
    String namespace,
    String key,
    String secret, {
    String accountName = '',
    Map<String, dynamic>? ruleMap,
  }) async {
    final ns = namespace.trim().isEmpty ? 'default' : namespace.trim();
    final cleanKey = key.trim();
    final cleanSecret = secret.trim();
    if (cleanKey.isEmpty || cleanSecret.isEmpty) {
      throw ArgumentError('localVault key 与 secret 不能为空');
    }
    if (ruleMap != null && ruleMap.isNotEmpty) {
      registerRules(ns, [
        {...ruleMap, 'key': cleanKey},
      ]);
    }
    final all = await loadNamespace(ns);
    all[cleanKey] = LocalVaultRecord(
      key: cleanKey,
      secret: cleanSecret,
      accountName: accountName.trim(),
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _persistNamespace(ns, all);

    final rule = _rulesByNs[ns]?[cleanKey];
    if (rule != null) {
      for (final vk in rule.hikerVarKeys) {
        try {
          await AppDatabase.instance.putVar(vk, cleanSecret);
        } catch (_) {}
      }
      for (final domain in rule.cookieDomains) {
        HybridCookieBridge.instance.saveCookie(domain, cleanSecret, skipNetdiskSync: true);
      }
    }
    return statusesMap(ns);
  }

  static Future<Map<String, dynamic>> clearSecret(String namespace, String key) async {
    final ns = namespace.trim().isEmpty ? 'default' : namespace.trim();
    final cleanKey = key.trim();
    final all = await loadNamespace(ns);
    all.remove(cleanKey);
    await _persistNamespace(ns, all);

    final rule = _rulesByNs[ns]?[cleanKey];
    if (rule != null) {
      for (final vk in rule.hikerVarKeys) {
        try {
          await AppDatabase.instance.putVar(vk, '');
        } catch (_) {}
      }
      for (final domain in rule.cookieDomains) {
        HybridCookieBridge.instance.removeDomainCookie(domain);
        try {
          await AppDatabase.instance.putVar('$domain@cookie', '');
        } catch (_) {}
      }
    }
    return statusesMap(ns);
  }

  static Future<Map<String, dynamic>> statusesMap(String namespace) async {
    final ns = namespace.trim().isEmpty ? 'default' : namespace.trim();
    final all = await loadNamespace(ns);
    final rules = _rulesByNs[ns] ?? const <String, LocalVaultRule>{};
    final keys = {...rules.keys, ...all.keys}.toList();
    var loggedCount = 0;
    final out = <String, dynamic>{};
    for (final k in keys) {
      final rec = all[k] ?? LocalVaultRecord(key: k);
      final rule = rules[k];
      if (rec.isLoggedIn) loggedCount++;
      out[k] = {
        if (rule != null) ...rule.extra,
        'key': k,
        'provider': k,
        'title': rule?.title.isNotEmpty == true ? rule!.title : k,
        'iconColor': rule?.iconColor ?? 'blue',
        if (rule != null) 'cookieDomains': rule.cookieDomains,
        'loggedIn': rec.isLoggedIn,
        'statusText': rec.statusText,
        'accountName': rec.accountName,
        'maskedPreview': rec.maskedPreview,
      };
    }
    out['loggedCount'] = loggedCount;
    out['summaryText'] = loggedCount > 0 ? '已登录 $loggedCount/${keys.isEmpty ? loggedCount : keys.length}' : '未登录';
    return out;
  }

  static Future<String> buildMergedExtend(String rawExt, {String namespace = 'netdisk'}) async {
    final ns = namespace.trim().isEmpty ? 'default' : namespace.trim();
    final all = await loadNamespace(ns);
    final rules = _rulesByNs[ns] ?? const <String, LocalVaultRule>{};
    final patch = <String, String>{};
    for (final entry in all.entries) {
      final cred = entry.value.secret.trim();
      final rule = rules[entry.key];
      if (cred.isEmpty || rule == null) continue;
      for (final ek in rule.extendKeys) {
        patch[ek] = cred;
      }
    }
    if (patch.isEmpty) return rawExt;
    final trimmed = rawExt.trim();
    if (trimmed.isEmpty) return jsonEncode(patch);
    if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          final merged = Map<String, dynamic>.from(decoded);
          patch.forEach((k, v) => merged.putIfAbsent(k, () => v));
          return jsonEncode(merged);
        }
      } catch (_) {}
    }
    return rawExt;
  }

  static String? matchShareProvider(String rawUrl) {
    final lower = rawUrl.trim().toLowerCase();
    if (lower.isEmpty) return null;
    for (final nsEntry in _rulesByNs.entries) {
      for (final rule in nsEntry.value.values) {
        final shareDomains = rule.extra['shareDomains'];
        if (shareDomains is List) {
          for (final rawD in shareDomains) {
            final d = '$rawD'.trim().toLowerCase();
            if (d.isNotEmpty && (lower.contains('$d/s/') || lower.contains('$d/t/') || lower.contains('$d/web/share'))) {
              return rule.key;
            }
          }
        }
      }
    }
    return null;
  }

  static Map<String, String> matchStreamHeadersSync(String streamUrl) {
    final host = (Uri.tryParse(streamUrl)?.host ?? '').toLowerCase();
    if (host.isEmpty) return const {};
    for (final nsEntry in _rulesByNs.entries) {
      for (final rule in nsEntry.value.values) {
        if (!rule.matchesHost(host)) continue;
        final cred = _memoryCache[nsEntry.key]?[rule.key]?.secret.trim() ?? '';
        return {
          if (rule.referer.isNotEmpty) 'Referer': rule.referer,
          if (!rule.tokenOnly && cred.isNotEmpty)
            if (rule.bearerTokenHeader && !cred.contains('='))
              'Authorization': 'Bearer $cred'
            else
              'Cookie': cred,
        };
      }
    }
    return const {};
  }

  static Future<dynamic> handleHostQuery(Map<String, dynamic> step) async {
    final action = '${step['action'] ?? 'statuses'}'.trim();
    final ns = '${step['namespace'] ?? 'netdisk'}'.trim();
    final key = '${step['key'] ?? step['provider'] ?? ''}'.trim();
    switch (action) {
      case 'registerRules':
        final list = step['rules'] is List ? step['rules'] as List : const [];
        registerRules(ns, list);
        return statusesMap(ns);
      case 'save':
        return saveSecret(
          ns,
          key,
          '${step['secret'] ?? step['cookie'] ?? ''}',
          accountName: '${step['accountName'] ?? ''}',
          ruleMap: step['rule'] is Map ? Map<String, dynamic>.from(step['rule'] as Map) : null,
        );
      case 'clear':
      case 'logout':
        return clearSecret(ns, key);
      case 'get':
        final rec = (await loadNamespace(ns))[key] ?? LocalVaultRecord(key: key);
        return {
          'key': key,
          'secret': rec.secret,
          'cookie': rec.secret,
          'loggedIn': rec.isLoggedIn,
          'statusText': rec.statusText,
          'accountName': rec.accountName,
        };
      case 'buildExtend':
        return buildMergedExtend('${step['rawExt'] ?? step['extend'] ?? ''}', namespace: ns);
      case 'list':
        final map = await statusesMap(ns);
        return map.values.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      case 'statuses':
      default:
        return statusesMap(ns);
    }
  }
}
