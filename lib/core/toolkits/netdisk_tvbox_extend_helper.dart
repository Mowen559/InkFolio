import 'dart:convert';
import '../dsl/dsl_capability_policy.dart';
import 'local_credential_vault_service.dart';
import 'netdisk_account_store.dart';
import 'netdisk_share_resolver.dart';

/// TVBox Spider `extend` 凭据合并与按提供方隔离提取助手
class NetdiskTvboxExtendHelper {
  NetdiskTvboxExtendHelper._();

  static Set<String> providersFromHint(String hint) {
    final lowerHint = hint.toLowerCase();
    final selected = <String>{};
    for (final meta in kNetdiskProviderCatalog.values) {
      final matched = meta.aliases.any((rawAlias) {
        final alias = rawAlias.toLowerCase();
        if (RegExp(r'^[a-z0-9]+$').hasMatch(alias)) {
          return RegExp('(^|[^a-z0-9])${RegExp.escape(alias)}([^a-z0-9]|\$)')
              .hasMatch(lowerHint);
        }
        return lowerHint.contains(alias);
      });
      if (matched) selected.add(meta.provider);
    }
    return selected;
  }

  static Set<String> selectedTvboxProviders(String rawExt, String hint) {
    final selected = <String>{};
    try {
      final decoded = jsonDecode(rawExt);
      if (decoded is Map) {
        for (final meta in kNetdiskProviderCatalog.values) {
          if (meta.tvboxExtendKeys.any(decoded.containsKey)) {
            selected.add(meta.provider);
          }
        }
      }
    } catch (_) {}
    selected.addAll(providersFromHint(hint));
    return selected;
  }

  static String filterUnrelatedProviderKeys(
    String rawExt,
    Set<String> selected,
  ) {
    try {
      final decoded = jsonDecode(rawExt);
      if (decoded is! Map) return rawExt;
      final filtered = Map<String, dynamic>.from(decoded);
      for (final meta in kNetdiskProviderCatalog.values) {
        if (selected.contains(meta.provider)) continue;
        for (final key in meta.tvboxExtendKeys) {
          filtered.remove(key);
        }
      }
      return jsonEncode(filtered);
    } catch (_) {
      return rawExt;
    }
  }

  static Future<String> buildTvboxExtend(
    String rawExt, {
    String providerHint = '',
    Map<String, NetdiskAccountRecord>? accounts,
  }) async {
    final all = accounts ?? await NetdiskAccountStore.loadAll();
    final trimmed = rawExt.trim();
    Map<String, dynamic>? decoded;
    if (trimmed.isEmpty) {
      decoded = <String, dynamic>{};
    } else if (trimmed.startsWith('{') && trimmed.endsWith('}')) {
      try {
        final value = jsonDecode(trimmed);
        if (value is Map) decoded = Map<String, dynamic>.from(value);
      } catch (_) {}
    }
    if (decoded == null) return rawExt;

    final selected = selectedTvboxProviders(trimmed, providerHint);
    if (selected.isEmpty) return rawExt;

    for (final provider in selected) {
      final meta = NetdiskAccountStore.metaOf(provider);
      final credential = all[provider]?.cookie.trim() ?? '';
      if (credential.isEmpty) continue;
      for (final key in meta.tvboxExtendKeys) {
        final existing = decoded[key];
        if (existing == null || existing.toString().trim().isEmpty) {
          decoded[key] = credential;
        }
      }
    }
    return jsonEncode(decoded);
  }

  static Future<String> buildMergedTvboxExtend(
    String rawExt, {
    String namespace = 'netdisk',
    String providerHint = '',
  }) async {
    if (DslCapabilityPolicy.hasActiveScope) {
      final scopeNs = namespace.trim().isEmpty ? 'netdisk' : namespace.trim();
      await DslCapabilityPolicy.require('credential', '$scopeNs:use');
    }
    final withVault = await LocalCredentialVaultService.buildMergedExtend(
      rawExt,
      namespace: namespace,
    );
    final selected = selectedTvboxProviders(rawExt, providerHint);
    final filtered = filterUnrelatedProviderKeys(withVault, selected);
    return buildTvboxExtend(filtered, providerHint: providerHint);
  }

  /// 提取当前调用作用域内命中提供方的本机凭据映射（供 Android 原生通道同步，绝不广播未选中网盘）
  static Future<Map<String, String>> collectScopedCredentials(
    String rawExt, {
    String namespace = 'netdisk',
    String providerHint = '',
    Future<String> Function(String provider)? credentialOverride,
  }) async {
    if (DslCapabilityPolicy.hasActiveScope) {
      final scopeNs = namespace.trim().isEmpty ? 'netdisk' : namespace.trim();
      await DslCapabilityPolicy.require('credential', '$scopeNs:use');
    }
    final selected = selectedTvboxProviders(rawExt, providerHint);
    if (selected.isEmpty) return const <String, String>{};
    final all = credentialOverride != null
        ? const <String, NetdiskAccountRecord>{}
        : await NetdiskAccountStore.loadAll();
    final out = <String, String>{};
    for (final provider in selected) {
      final cred = credentialOverride != null
          ? (await credentialOverride(provider)).trim()
          : (all[provider]?.cookie.trim() ?? '');
      if (cred.isNotEmpty) out[provider] = cred;
    }
    return out;
  }

  /// 从线路标签（如“夸克原画”“百度网盘”）或单集地址/Token 推断网盘提供方（避免纯数字线路误判）
  static String? inferLineNetdiskProvider({
    String label = '',
    String url = '',
    List<dynamic> sampleUrls = const [],
  }) {
    for (final raw in [url, ...sampleUrls]) {
      final candidate = '$raw'.trim();
      if (candidate.isEmpty) continue;
      final hit = NetdiskShareResolver.detectProvider(candidate);
      if (hit != null) return hit;
    }
    final cleanLabel = label.trim().toLowerCase();
    if (cleanLabel.isEmpty) return null;
    for (final meta in kNetdiskProviderCatalog.values) {
      for (final rawAlias in meta.aliases) {
        final alias = rawAlias.toLowerCase();
        if (RegExp(r'^\d+$').hasMatch(alias)) {
          final explicitNumPan = RegExp(
            '(?:^|[^0-9])${RegExp.escape(alias)}(?:网?盘|云盘|pan)',
          ).hasMatch(cleanLabel);
          if (explicitNumPan || cleanLabel == alias) return meta.provider;
          continue;
        }
        final matches = RegExp(r'^[a-z0-9]+$').hasMatch(alias)
            ? RegExp('(^|[^a-z0-9])${RegExp.escape(alias)}([^a-z0-9]|\$)')
                .hasMatch(cleanLabel)
            : cleanLabel.contains(alias);
        if (matches) return meta.provider;
      }
    }
    return null;
  }

  static String? inferPlaylistProvider(Map<String, dynamic> playlist) {
    final explicit = '${playlist['provider'] ?? ''}'.trim().toLowerCase();
    if (kNetdiskProviderCatalog.containsKey(explicit)) return explicit;
    final eps = playlist['episodes'] is List ? playlist['episodes'] as List : const [];
    final samples = <String>[];
    for (final ep in eps.take(3).whereType<Map>()) {
      final u = '${ep['url'] ?? ''}'.trim();
      if (u.isNotEmpty) samples.add(u);
    }
    return inferLineNetdiskProvider(
      label: '${playlist['sourceName'] ?? playlist['name'] ?? ''}',
      sampleUrls: samples,
    );
  }

  /// 仅当内存凭据缓存已加载且明确未登录时返回 true，防止冷启动前误判
  static bool isExplicitlyUnauthenticatedProvider(String? provider) {
    if (provider == null || provider.isEmpty) return false;
    if (!NetdiskAccountStore.hasLoadedMemoryCache) return false;
    return !NetdiskAccountStore.hasLoggedInMemory(provider);
  }

  static bool isUnauthenticatedTarget({String label = '', String url = ''}) {
    final provider = inferLineNetdiskProvider(label: label, url: url);
    return isExplicitlyUnauthenticatedProvider(provider);
  }

  /// 线路收敛排序档位：2=直连或已登录网盘，1=非网盘或未明确，0=明确未认证网盘
  static int authPriorityTierForPlaylist(Map<String, dynamic> playlist) {
    final provider = inferPlaylistProvider(playlist);
    if (provider == null) {
      final eps = playlist['episodes'] is List ? playlist['episodes'] as List : const [];
      final firstUrl = eps.isNotEmpty && eps.first is Map ? '${eps.first['url'] ?? ''}'.trim().toLowerCase() : '';
      final name = '${playlist['sourceName'] ?? playlist['name'] ?? ''}'.toLowerCase();
      if (RegExp(r'm3u8|mp4|flv|hls|直连|官源').hasMatch(name) ||
          RegExp(r'^https?://.+\.(?:m3u8|mp4|flv)(?:$|[?#])').hasMatch(firstUrl)) {
        return 2;
      }
      return 1;
    }
    if (!NetdiskAccountStore.hasLoadedMemoryCache) return 1;
    return NetdiskAccountStore.hasLoggedInMemory(provider) ? 2 : 0;
  }
}
