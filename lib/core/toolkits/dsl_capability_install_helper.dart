import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../../presentation/pages/market_page.dart';
import '../database/app_database.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../dsl/dsl_role_dispatcher.dart';
import '../kernel/contribution_models.dart';
import '../kernel/contribution_registry.dart';
import '../market/market_service.dart';
import '../market/rule_import_service.dart';
import 'dsl_app_capability_binding_store.dart';
import 'local_resource_import_service.dart';
import 'netdisk_provider_catalog.dart';

/// 小程序声明所需外部插件 / 能力的依赖规格
class CapabilityRequirement {
  final String appId;
  final String role;
  final String protocol;
  final String title;
  final String description;
  final List<String> aliases;
  final String installUrl;
  final List<String> keywords;
  final bool required;

  const CapabilityRequirement({
    this.appId = '',
    required this.role,
    this.protocol = '',
    required this.title,
    this.description = '',
    this.aliases = const [],
    this.installUrl = '',
    this.keywords = const [],
    this.required = false,
  });
}

/// 第一部分：当前宿主小程序自身向外导出的能力
class ExportedCapabilityItem {
  final String uniqueKey;
  final String role;
  final String pipeline;
  final String description;
  final bool enabled;

  const ExportedCapabilityItem({
    required this.uniqueKey,
    required this.role,
    required this.pipeline,
    required this.description,
    required this.enabled,
  });
}

/// 第二部分：依赖的单个外部 DSL 小程序/插件条目（按插件去重聚合）
class DependencyPluginItem {
  final CapabilityRequirement requirement;
  final String resolvedAppId;
  final String displayTitle;
  final String packageVersion;
  final List<String> rolesProvided;
  final bool installed;
  final bool packageEnabled;
  final bool enabledForHost;
  final List<ContributedProviderDescriptor> providers;

  const DependencyPluginItem({
    required this.requirement,
    required this.resolvedAppId,
    required this.displayTitle,
    required this.packageVersion,
    required this.rolesProvided,
    required this.installed,
    required this.packageEnabled,
    required this.enabledForHost,
    required this.providers,
  });

  bool get isActiveForHost => installed && packageEnabled && enabledForHost;
}

class CapabilitySnapshot {
  final List<ExportedCapabilityItem> exports;
  final List<DependencyPluginItem> dependencies;
  final List<DependencyPluginItem> otherPlugins;

  const CapabilitySnapshot({
    required this.exports,
    required this.dependencies,
    required this.otherPlugins,
  });

  int get readyDependencyCount => dependencies.where((d) => d.isActiveForHost).length;
}

class CapabilityInstallResult {
  final bool ok;
  final String message;
  final bool needsManualImport;

  const CapabilityInstallResult({
    required this.ok,
    required this.message,
    this.needsManualImport = false,
  });
}

/// 按小程序隔离的依赖剖析、启停开关与纯白盒就地直装协调器
class DslCapabilityInstallHelper {
  DslCapabilityInstallHelper._();

  static List<CapabilityRequirement> parseRequirements(Map<String, dynamic> props, dynamic bound) {
    final map = <String, CapabilityRequirement>{};
    void addItem(dynamic raw) {
      if (raw is String) {
        final role = raw.trim();
        if (role.isEmpty) return;
        map.putIfAbsent(
          'role:$role',
          () => CapabilityRequirement(role: role, title: DslRoleDispatcher.roleDisplayName(role)),
        );
        return;
      }
      if (raw is! Map) return;
      final role = '${raw['role'] ?? ''}'.trim();
      final appId = '${raw['appId'] ?? raw['suggestedAppId'] ?? ''}'.trim();
      if (role.isEmpty && appId.isEmpty) return;
      final key = appId.isNotEmpty ? 'app:$appId' : 'role:$role';
      final kws = raw['keywords'] is List
          ? (raw['keywords'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
          : const <String>[];
      final aliases = raw['aliases'] is List
          ? (raw['aliases'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
          : const <String>[];
      final title = '${raw['title'] ?? raw['label'] ?? ''}'.trim();
      map[key] = CapabilityRequirement(
        appId: appId,
        role: role,
        title: title.isNotEmpty ? title : (role.isNotEmpty ? DslRoleDispatcher.roleDisplayName(role) : appId),
        description: '${raw['description'] ?? ''}'.trim(),
        aliases: aliases,
        installUrl: '${raw['installUrl'] ?? ''}'.trim(),
        keywords: kws,
        required: raw['required'] == true,
      );
    }

    for (final src in [
      props['roles'],
      props['dependencies'],
      props['registry'],
      props['requirements'],
      props['capabilities'],
      bound,
    ]) {
      if (src is List) {
        for (final item in src) {
          addItem(item);
        }
      }
    }
    return map.values.toList();
  }

  static CapabilitySnapshot buildSnapshot({
    DeepAppPackage? hostPkg,
    required String hostAppId,
    required List<CapabilityRequirement> requirements,
    bool showOtherPlugins = false,
  }) {
    final reg = ContributionRegistry.instance;
    final cleanHostId = hostAppId.trim();

    // 第一部分：本小程序向外提供的能力
    final exports = <ExportedCapabilityItem>[];
    final hostBundle = reg.bundleFor(cleanHostId) ?? (hostPkg != null ? ContributionBundle.fromDeepApp(hostPkg) : null);
    if (hostBundle != null) {
      for (final p in hostBundle.providers) {
        exports.add(
          ExportedCapabilityItem(
            uniqueKey: p.uniqueKey,
            role: p.role,
            pipeline: p.pipeline,
            description: p.description.isNotEmpty
                ? p.description
                : '${DslRoleDispatcher.roleDisplayName(p.role)} (${p.pipeline})',
            enabled: reg.isPackageEnabled(cleanHostId) && reg.providers.isEnabled(p.uniqueKey),
          ),
        );
      }
    }

    // 第二部分：每个依赖插件一卡聚合（优先按 appId 匹配）
    final bundles = reg.registeredBundles
        .where((b) => b.providerId != 'builtin' && !b.providerId.startsWith('hiker:') && b.providerId != cleanHostId)
        .toList();
    final matchedBundleIds = <String>{};

    DependencyPluginItem buildFromBundle(CapabilityRequirement req, ContributionBundle bundle) {
      matchedBundleIds.add(bundle.providerId);
      final roles = bundle.providers.map((p) => p.role).where((r) => r.isNotEmpty).toSet().toList()..sort();
      return DependencyPluginItem(
        requirement: req,
        resolvedAppId: bundle.providerId,
        displayTitle: req.title.isNotEmpty ? req.title : bundle.providerId,
        packageVersion: bundle.packageVersion,
        rolesProvided: roles,
        installed: true,
        packageEnabled: reg.isPackageEnabled(bundle.providerId),
        enabledForHost: !DslAppCapabilityBindingStore.isDisabledSync(cleanHostId, bundle.providerId),
        providers: bundle.providers,
      );
    }

    final dependencies = <DependencyPluginItem>[];
    for (final req in requirements) {
      ContributionBundle? found;
      final candidates = <String>[req.appId, ...req.aliases].where((s) => s.isNotEmpty);
      for (final id in candidates) {
        found = reg.bundleFor(id);
        if (found != null) break;
      }
      if (found == null && req.appId.isEmpty && req.role.isNotEmpty) {
        for (final b in reg.registeredBundles.where((b) => b.providerId != 'builtin' && b.providerId != cleanHostId)) {
          if (b.providers.any((p) => p.role == req.role)) {
            found = b;
            break;
          }
        }
      }
      if (found != null) {
        dependencies.add(buildFromBundle(req, found));
      } else {
        dependencies.add(
          DependencyPluginItem(
            requirement: req,
            resolvedAppId: req.appId,
            displayTitle: req.title,
            packageVersion: '',
            rolesProvided: req.role.isNotEmpty ? [req.role] : const [],
            installed: false,
            packageEnabled: false,
            enabledForHost: false,
            providers: const [],
          ),
        );
      }
    }

    final others = <DependencyPluginItem>[];
    if (showOtherPlugins || requirements.isEmpty) {
      for (final b in bundles) {
        if (matchedBundleIds.contains(b.providerId)) continue;
        final role = b.providers.isNotEmpty ? b.providers.first.role : '';
        others.add(
          buildFromBundle(
            CapabilityRequirement(appId: b.providerId, role: role, title: b.providerId),
            b,
          ),
        );
      }
    }

    return CapabilitySnapshot(exports: exports, dependencies: dependencies, otherPlugins: others);
  }

  static Future<void> toggleExportProvider(String uniqueKey, bool enabled) =>
      ContributionRegistry.instance.setProviderEnabled(uniqueKey, enabled);

  static Future<void> toggleDependencyForHost(String hostAppId, String depAppId, bool enabled) async {
    if (enabled && !ContributionRegistry.instance.isPackageEnabled(depAppId)) {
      await ContributionRegistry.instance.setPackageEnabled(depAppId, true);
    }
    await DslAppCapabilityBindingStore.setDependencyEnabled(hostAppId, depAppId, enabled);
  }

  static Future<void> refreshContributions() => DslAppRepository.syncContributions();

  /// 纯白盒就地一键安装：本地已有启用 -> 已配仓库匹配安装 -> 外部小程序清单声明的 installUrl 直装
  static Future<CapabilityInstallResult> installDependencyInPlace(
    CapabilityRequirement req, {
    String hostAppId = '',
  }) async {
    await DslAppRepository.syncContributions();
    final targetId = req.appId.trim();
    if (targetId.isNotEmpty && ContributionRegistry.instance.bundleFor(targetId) != null) {
      await toggleDependencyForHost(hostAppId, targetId, true);
      return CapabilityInstallResult(ok: true, message: '已启用本地组件「${req.title}」');
    }

    // 1) 从用户已配置/保存的外部规则仓库匹配并直接安装
    final subUrls = <String>{};
    final activeSub = await MarketService.instance.getSubscriptionUrl();
    if (activeSub != null && activeSub.trim().isNotEmpty) subUrls.add(activeSub.trim());
    try {
      for (final s in await AppDatabase.instance.getRuleSources()) {
        if (s.url.trim().isNotEmpty) subUrls.add(s.url.trim());
      }
    } catch (_) {}

    for (final repoUrl in subUrls) {
      try {
        var items = await MarketService.instance.fetchMarketRules(subscriptionUrl: repoUrl);
        var matched = findMatchingMarketItem(items, req);
        if (matched == null) {
          items = await MarketService.instance.fetchMarketRules(subscriptionUrl: repoUrl, forceRefresh: true);
          matched = findMatchingMarketItem(items, req);
        }
        if (matched != null) {
          final rule = await MarketService.instance.installOrUpdateRule(matched);
          await DslAppRepository.syncContributions();
          if (hostAppId.isNotEmpty && targetId.isNotEmpty) {
            await toggleDependencyForHost(hostAppId, targetId, true);
          }
          return CapabilityInstallResult(ok: true, message: '已直接安装「${rule.title}」并启用');
        }
      } catch (_) {}
    }

    // 2) 若外部小程序自身规则声明了 installUrl（客户端零硬编码），直接下载安装
    if (req.installUrl.startsWith('http://') || req.installUrl.startsWith('https://')) {
      final synthetic = MarketRuleItem(
        id: targetId.isNotEmpty ? 'tool:$targetId' : 'ext:${req.role}',
        title: req.title,
        author: 'DeepCloud Community',
        version: '1',
        category: '工具',
        rawCategory: 'tool',
        description: req.description,
        icon: '',
        ruleUrl: req.installUrl,
      );
      final rule = await MarketService.instance.installOrUpdateRule(synthetic);
      await DslAppRepository.syncContributions();
      if (hostAppId.isNotEmpty && targetId.isNotEmpty) {
        await toggleDependencyForHost(hostAppId, targetId, true);
      }
      return CapabilityInstallResult(ok: true, message: '已直接安装「${rule.title}」并启用');
    }

    return CapabilityInstallResult(
      ok: false,
      message: '未检索到在线安装源，请选择直链 / 口令 / 本地文件导入「${req.title}」',
      needsManualImport: true,
    );
  }

  static String _normProto(String raw) {
    final clean = raw.trim().toLowerCase();
    for (final meta in kNetdiskProviderCatalog.values) {
      if (meta.provider == clean || meta.aliases.any((a) => a.trim().toLowerCase() == clean)) {
        return meta.provider;
      }
    }
    return clean;
  }

  static MarketRuleItem? findMatchingMarketItem(List<MarketRuleItem> items, CapabilityRequirement req) {
    final ids = [req.appId, ...req.aliases].map((e) => e.trim().toLowerCase()).where((e) => e.isNotEmpty).toList();
    for (final sug in ids) {
      for (final item in items) {
        final id = item.id.trim().toLowerCase();
        if (id == sug || id == 'tool:$sug' || id.endsWith(':$sug')) return item;
      }
    }
    final targetRole = req.role.trim().toLowerCase();
    final targetProto = _normProto(req.protocol);
    if (targetProto.isNotEmpty) {
      for (final item in items) {
        final roleOk = targetRole.isEmpty || item.roles.any((r) => r.trim().toLowerCase() == targetRole);
        final protoOk = item.protocols.any((p) => _normProto(p) == targetProto);
        if (roleOk && protoOk) return item;
      }
    }
    final kwTerms = req.keywords.map((e) => e.trim().toLowerCase()).where((e) => e.length >= 2).toList();
    if (targetRole.isNotEmpty && kwTerms.isNotEmpty) {
      for (final item in items) {
        final hay = '${item.id} ${item.title} ${item.description} ${item.category} ${item.rawCategory}'.toLowerCase();
        final roleHit = item.roles.any((r) => r.trim().toLowerCase() == targetRole) || hay.contains(targetRole);
        final kwHit = kwTerms.any((t) => hay.contains(t));
        if (roleHit && kwHit) return item;
      }
      return null;
    }
    final terms = <String>[
      if (targetRole.isNotEmpty) targetRole,
      ...kwTerms.where((e) => e.length >= 3),
    ];
    for (final item in items) {
      final hay = '${item.id} ${item.title} ${item.description} ${item.category} ${item.rawCategory}'.toLowerCase();
      if (terms.any((t) => t.length >= 3 && hay.contains(t))) return item;
    }
    return null;
  }

  static Future<CapabilityInstallResult> importFromText(String rawText, {String hostAppId = ''}) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return const CapabilityInstallResult(ok: false, message: '请输入规则链接、口令或 JSON');
    final res = await RuleImportService.instance.parseAndImport(trimmed, useAutoGroupRecommendation: true);
    await DslAppRepository.syncContributions();
    if (res.success && hostAppId.isNotEmpty) {
      for (final r in res.rules) {
        if (r.isDeepApp) {
          final slug = r.id.contains(':') ? r.id.split(':').last : r.id;
          await DslAppCapabilityBindingStore.setDependencyEnabled(hostAppId, slug, true);
        }
      }
    }
    return CapabilityInstallResult(ok: res.success, message: res.message);
  }

  static Future<CapabilityInstallResult?> importFromLocalFiles() async {
    final summary = await LocalResourceImportService.pickAndImportFiles();
    if (summary == null) return null;
    await DslAppRepository.syncContributions();
    return CapabilityInstallResult(ok: summary.totalCount > 0, message: summary.describe());
  }

  static Future<void> openMarket(BuildContext context, {String? category}) async {
    if (!context.mounted) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => MarketPage(initialCategory: category)));
    await DslAppRepository.syncContributions();
  }

  static Future<CapabilityInstallResult?> showQuickImportDialog(
    BuildContext context, {
    CapabilityRequirement? targetRequirement,
    String hostAppId = '',
  }) async {
    final ctrl = TextEditingController();
    final action = await showDialog<({String mode, String text})>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          targetRequirement == null ? '快速导入能力组件' : '导入「${targetRequirement.title}」',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '支持粘贴 rule.json 直链、rules-index.json 规则仓库、dcapp1: 分享口令或 JSON；也可选择本地文件或前往规则仓库。',
                style: TextStyle(fontSize: 12.5, color: Theme.of(ctx).hintColor),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                maxLines: 3,
                minLines: 2,
                decoration: InputDecoration(
                  labelText: '组件直链 / dcapp1: 口令 / JSON',
                  hintText: 'https://.../rule.json 或 dcapp1:...',
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                  suffixIcon: IconButton(
                    tooltip: '粘贴剪贴板',
                    icon: const Icon(Icons.content_paste_rounded, size: 18),
                    onPressed: () async {
                      final data = await Clipboard.getData(Clipboard.kTextPlain);
                      if (data?.text != null) ctrl.text = data!.text!.trim();
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop((mode: 'market', text: '')), child: const Text('规则仓库')),
          TextButton(onPressed: () => Navigator.of(ctx).pop((mode: 'file', text: '')), child: const Text('本地文件')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop((mode: 'text', text: ctrl.text.trim())), child: const Text('立即导入')),
        ],
      ),
    );
    ctrl.dispose();
    if (action == null || !context.mounted) return null;
    if (action.mode == 'market') {
      await openMarket(context);
      return null;
    }
    if (action.mode == 'file') return importFromLocalFiles();
    return importFromText(action.text, hostAppId: hostAppId);
  }
}
