import 'dart:convert';
import '../../domain/dsl/deep_page_models.dart';
import '../database/app_database.dart';
import '../kernel/contribution_registry.dart';
import '../toolkits/builtin_toolkit_registry.dart';
import '../toolkits/local_credential_vault_service.dart';
import 'dsl_hiker_provider_invoker.dart';

/// 主 Isolate 应用存储仓库（统一接入 AppDatabase KV 以自动纳入 SyncManager WebDAV 备份同步）
class DslAppRepository {
  static const String _storageKey = 'sys_deep_dsl_apps_v1';

  static Future<List<DeepAppPackage>> loadInstalledApps() async {
    final raw = await AppDatabase.instance.getVar(_storageKey);
    if (raw == null || raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((m) => Map<String, dynamic>.from(m))
          .where(DeepAppPackage.isValidJson)
          .map(DeepAppPackage.fromJson)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 按 appId 解析小程序（优先读取用户已安装应用与 hk_rules 中的 DeepApp，缺失时回落内置纯白盒工具包）
  static Future<DeepAppPackage?> resolveAppById(String appId) async {
    final cleanId = appId.trim();
    if (cleanId.isEmpty) return null;
    final installed = await loadInstalledApps();
    for (final a in installed) {
      if (a.id == cleanId) return BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(a);
    }
    try {
      final rules = await AppDatabase.instance.getAllRules();
      for (final r in rules) {
        if (!r.isDeepApp || (r.sourceJson?.trim().isEmpty ?? true)) continue;
        final rawUrl = r.url.trim();
        final directMatch = r.id == cleanId ||
            r.title == cleanId ||
            rawUrl == 'deepapp://$cleanId' ||
            r.id.endsWith(':$cleanId');
        try {
          final decoded = jsonDecode(r.sourceJson!);
          if (decoded is Map) {
            final map = Map<String, dynamic>.from(decoded);
            final pkgAppId = (map['app'] is Map ? map['app']['id']?.toString().trim() : '') ?? '';
            if ((directMatch || pkgAppId == cleanId) && DeepAppPackage.isValidJson(map)) {
              return BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(
                DeepAppPackage.fromJson(map),
              );
            }
          }
        } catch (_) {}
      }
    } catch (_) {}
    return BuiltinToolkitRegistry.findById(cleanId);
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

  /// 将已安装的 DeepApp 与内置能力工具包同步至微内核 ProviderRegistry
  static Future<void> syncContributions() async {
    await LocalCredentialVaultService.ensureRulesLoaded();
    final syncedIds = <String>{};
    try {
      final installed = await loadInstalledApps();
      for (final pkg in installed) {
        final eff = BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(pkg);
        ContributionRegistry.instance.registerDeepApp(eff);
        syncedIds.add(eff.id);
      }
      final rules = await AppDatabase.instance.getAllRules();
      for (final r in rules) {
        if (!r.isDeepApp || (r.sourceJson?.trim().isEmpty ?? true)) continue;
        try {
          final decoded = jsonDecode(r.sourceJson!);
          if (decoded is Map && DeepAppPackage.isValidJson(Map<String, dynamic>.from(decoded))) {
            final eff = BuiltinToolkitRegistry.preferNewerBuiltinIfOutdated(
              DeepAppPackage.fromJson(Map<String, dynamic>.from(decoded)),
            );
            ContributionRegistry.instance.registerDeepApp(eff);
            syncedIds.add(eff.id);
          }
        } catch (_) {}
      }
      DslHikerProviderInvoker.syncHikerRules(rules);
    } catch (_) {}
  }
}
