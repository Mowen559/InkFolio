import 'dart:convert';
import '../../domain/dsl/deep_page_models.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import '../kernel/contribution_registry.dart';
import '../toolkits/app_source_manifest_prober.dart';
import '../toolkits/builtin_toolkit_registry.dart';
import '../toolkits/capability_base_registry.dart';
import '../toolkits/dsl_resource_source_store.dart';
import '../toolkits/host_source_provider_materializer.dart';
import '../toolkits/local_credential_vault_service.dart';
import 'dsl_hiker_provider_invoker.dart';

/// 主 Isolate 应用存储仓库（统一接入 AppDatabase KV 以自动纳入 SyncManager WebDAV 备份同步）
class DslAppRepository {
  static const String _storageKey = 'sys_deep_dsl_apps_v1';
  static List<DeepAppPackage>? _installedAppsCache;
  static int _appsDbEpoch = -1;
  static int _appsKvEpoch = -1;
  static final Map<String, DeepAppPackage?> _resolvedAppCache = {};
  static int _resolvedRuleEpoch = -1;
  static int _resolvedDbEpoch = -1;
  static int _resolvedKvEpoch = -1;

  static void _ensureResolvedCacheEpoch() {
    final re = AppDatabase.ruleCacheEpoch;
    final de = AppDatabase.dbInstanceEpoch;
    final ke = AppDatabase.kvMutationEpoch;
    if (_resolvedRuleEpoch != re || _resolvedDbEpoch != de || _resolvedKvEpoch != ke) {
      _resolvedAppCache.clear();
      _resolvedRuleEpoch = re;
      _resolvedDbEpoch = de;
      _resolvedKvEpoch = ke;
    }
  }

  static Future<List<DeepAppPackage>> loadInstalledApps() async {
    final de = AppDatabase.dbInstanceEpoch;
    final ke = AppDatabase.kvMutationEpoch;
    if (_installedAppsCache != null && _appsDbEpoch == de && _appsKvEpoch == ke) {
      return _installedAppsCache!;
    }
    final raw = await AppDatabase.instance.getVar(_storageKey);
    if (raw == null || raw.isEmpty) {
      _installedAppsCache = const [];
      _appsDbEpoch = de;
      _appsKvEpoch = ke;
      return const [];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      final list = decoded
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .where(DeepAppPackage.isValidJson)
          .map(DeepAppPackage.fromJson)
          .toList(growable: false);
      _installedAppsCache = list;
      _appsDbEpoch = de;
      _appsKvEpoch = ke;
      return list;
    } catch (_) {
      return const [];
    }
  }

  /// 按 appId 解析小程序（比对 `sys_deep_dsl_apps_v1` 与 `hk_rules`，始终取最高版本，同版本优先 `hk_rules`，带 Epoch 缓存）
  static Future<DeepAppPackage?> resolveAppById(String appId) async {
    final cleanId = appId.trim();
    if (cleanId.isEmpty) return null;
    _ensureResolvedCacheEpoch();
    if (_resolvedAppCache.containsKey(cleanId)) {
      return _resolvedAppCache[cleanId];
    }

    DeepAppPackage? best;
    for (final a in await loadInstalledApps()) {
      if (a.id == cleanId) {
        best = a;
        break;
      }
    }
    try {
      final rules = await AppDatabase.instance.getRuleSourceProjectionMetadata();
      for (final r in rules) {
        if (!r.isDeepApp || (r.sourceJson?.trim().isEmpty ?? true)) continue;
        final rawUrl = r.url.trim();
        final directMatch = r.id == cleanId ||
            r.title == cleanId ||
            rawUrl == 'deepapp://$cleanId' ||
            r.id.endsWith(':$cleanId');
        // 仅当 id/title/url 未明确指向其他包或需要精确匹配 app.id 时才解码，避免无效全库 jsonDecode
        if (!directMatch && !r.sourceJson!.contains('"$cleanId"')) continue;
        try {
          final decoded = jsonDecode(r.sourceJson!);
          if (decoded is Map) {
            final map = Map<String, dynamic>.from(decoded);
            final pkgAppId = (map['app'] is Map ? map['app']['id']?.toString().trim() : '') ?? '';
            if ((directMatch || pkgAppId == cleanId) && DeepAppPackage.isValidJson(map)) {
              final dbPkg = DeepAppPackage.fromJson(map);
              _resolvedAppCache[dbPkg.id] = BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(dbPkg);
              if (best == null || dbPkg.version >= best.version) {
                best = dbPkg;
              }
            }
          }
        } catch (_) {}
      }
    } catch (_) {}
    var resolved = best != null
        ? BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(best)
        : BuiltinToolkitRegistry.findById(cleanId);
    resolved ??= await _resolveReplacementApp(cleanId);
    _resolvedAppCache[cleanId] = resolved;
    return resolved;
  }

  /// 动态按 `replaces` 声明解析替代包（零硬编码规则 ID，同旧 ID 存在多个替代包时取最高版本）
  static Future<DeepAppPackage?> _resolveReplacementApp(String legacyAppId) async {
    DeepAppPackage? best;
    for (final a in await loadInstalledApps()) {
      if (a.replaces.containsKey(legacyAppId) && (best == null || a.version > best.version)) {
        best = a;
      }
    }
    try {
      final rules = await AppDatabase.instance.getRuleSourceProjectionMetadata();
      for (final r in rules) {
        if (!r.isDeepApp || (r.sourceJson?.trim().isEmpty ?? true)) continue;
        final raw = r.sourceJson!;
        if (!raw.contains('"replaces"') || !raw.contains('"$legacyAppId"')) continue;
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            final map = Map<String, dynamic>.from(decoded);
            if (!DeepAppPackage.isValidJson(map)) continue;
            final dbPkg = DeepAppPackage.fromJson(map);
            if (dbPkg.replaces.containsKey(legacyAppId) &&
                (best == null || dbPkg.version >= best.version)) {
              best = dbPkg;
            }
          }
        } catch (_) {}
      }
    } catch (_) {}
    return best != null ? BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(best) : null;
  }

  static Future<void> saveRawPackageJson(Map<String, dynamic> rawPkg) async {
    if (!DeepAppPackage.isValidJson(rawPkg)) {
      throw const FormatException('不合法的 DeepPage DSL v1 应用包');
    }
    final raw = await AppDatabase.instance.getVar(_storageKey);
    final list = (raw != null && raw.isNotEmpty)
        ? (jsonDecode(raw) as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
    final appId = (rawPkg['app'] as Map)['id']?.toString() ?? '';
    list.removeWhere((item) => (item['app'] is Map ? item['app']['id'] : null) == appId);
    list.insert(0, rawPkg);
    await AppDatabase.instance.putVar(_storageKey, jsonEncode(list));
    try {
      ContributionRegistry.instance.registerDeepApp(
        BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(DeepAppPackage.fromJson(rawPkg)),
      );
    } catch (_) {}
  }

  static Future<void> removeInstalledApp(String appId) async {
    final cleanId = appId.trim();
    if (cleanId.isEmpty) return;
    try {
      final raw = await AppDatabase.instance.getVar(_storageKey);
      if (raw == null || raw.isEmpty) return;
      final list = (jsonDecode(raw) as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      final before = list.length;
      list.removeWhere((item) => (item['app'] is Map ? item['app']['id']?.toString().trim() : null) == cleanId);
      if (list.length != before) {
        await AppDatabase.instance.putVar(_storageKey, jsonEncode(list));
      }
      await DslResourceSourceStore.removeByOwnerApp(cleanId);
      await HostSourceProviderMaterializer.refresh();
    } catch (_) {}
  }

  /// 将已安装的 DeepApp 与内置能力工具包同步至微内核 ProviderRegistry
  static Future<void> syncContributions({
    List<HikerRule>? changedRules,
    bool syncAllRuleSources = true,
  }) async {
    await CapabilityBaseRegistry.instance.ensureLoaded();
    await LocalCredentialVaultService.ensureRulesLoaded();
    final byId = <String, DeepAppPackage>{};
    try {
      for (final pkg in await loadInstalledApps()) {
        byId[pkg.id] = pkg;
      }
      final declaredKeys = <String>[];
      final rules = await AppDatabase.instance.getAllRules();
      for (final r in rules) {
        if (!r.isDeepApp || (r.sourceJson?.trim().isEmpty ?? true)) continue;
        try {
          final decoded = jsonDecode(r.sourceJson!);
          if (decoded is Map && DeepAppPackage.isValidJson(Map<String, dynamic>.from(decoded))) {
            final map = Map<String, dynamic>.from(decoded);
            final dbPkg = DeepAppPackage.fromJson(map);
            final prev = byId[dbPkg.id];
            if (prev == null || dbPkg.version >= prev.version) {
              byId[dbPkg.id] = dbPkg;
            }
            final appMap = map['app'] is Map ? Map<String, dynamic>.from(map['app'] as Map) : const <String, dynamic>{};
            final slots = map['contributes'] is Map ? (map['contributes'] as Map)['slots'] : null;
            final keepInLauncher = appMap['hiddenInLauncher'] == false;
            final hasSidebar = slots is List && slots.any((s) => s is Map && '${s['slot'] ?? ''}'.trim() == 'sidebar.panel');
            if (!keepInLauncher && (map['capabilityBase'] == true || appMap['capabilityBase'] == true || appMap['hiddenInLauncher'] == true || hasSidebar)) {
              declaredKeys..add(r.id)..add(dbPkg.id);
            }
          }
        } catch (_) {}
      }
      CapabilityBaseRegistry.instance.recordDeclaredKeys(declaredKeys);
      _ensureResolvedCacheEpoch();
      for (final pkg in byId.values) {
        final effectivePkg = BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(pkg);
        _resolvedAppCache[effectivePkg.id] = effectivePkg;
        ContributionRegistry.instance.registerDeepApp(effectivePkg);
      }
      DslHikerProviderInvoker.syncHikerRules(rules);
      CapabilityBaseRegistry.instance.applyCustomRolesToKernel();
      if (syncAllRuleSources) {
        await AppSourceManifestProber.probeAndSyncAllRules(rules);
      } else if (changedRules != null && changedRules.isNotEmpty) {
        await AppSourceManifestProber.syncRuleSourcesBatch(changedRules);
      }
      await HostSourceProviderMaterializer.refresh();
    } catch (_) {}
  }
}
