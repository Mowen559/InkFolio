import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../presentation/pages/market_page.dart';
import '../dsl/dsl_isolate_executor.dart';
import '../dsl/dsl_role_dispatcher.dart';
import '../kernel/contribution_models.dart';
import '../kernel/contribution_registry.dart';
import '../market/market_service.dart';
import '../market/rule_import_service.dart';
import 'local_resource_import_service.dart';

/// 小程序通过 CapabilityProviders 组件注册的所需能力条目
class CapabilityRequirement {
  final String role;
  final String title;
  final String description;
  final String suggestedAppId;
  final List<String> keywords;
  final bool required;

  const CapabilityRequirement({
    required this.role,
    required this.title,
    this.description = '',
    this.suggestedAppId = '',
    this.keywords = const [],
    this.required = false,
  });
}

class CapabilityProviderEntry {
  final ContributedProviderDescriptor descriptor;
  final bool enabled;

  const CapabilityProviderEntry({required this.descriptor, required this.enabled});
}

class ResolvedCapabilityGroup {
  final CapabilityRequirement requirement;
  final List<CapabilityProviderEntry> providers;

  const ResolvedCapabilityGroup({required this.requirement, required this.providers});

  bool get hasInstalled => providers.isNotEmpty;
  bool get isSatisfied => providers.any((p) => p.enabled);
}

class CapabilitySnapshot {
  final List<ResolvedCapabilityGroup> registered;
  final List<CapabilityProviderEntry> extras;

  const CapabilitySnapshot({required this.registered, required this.extras});

  int get satisfiedCount => registered.where((g) => g.isSatisfied).length;
  int get missingCount => registered.where((g) => !g.isSatisfied).length;
  int get totalInstalled =>
      registered.fold<int>(0, (s, g) => s + g.providers.length) + extras.length;
}

class CapabilityInstallResult {
  final bool ok;
  final String message;
  final bool repoConfigured;

  const CapabilityInstallResult({
    required this.ok,
    required this.message,
    this.repoConfigured = true,
  });
}

/// 能力装载快照解析、启停持久化与纯白盒快速安装/导入协调器
class DslCapabilityInstallHelper {
  DslCapabilityInstallHelper._();

  static List<CapabilityRequirement> parseRequirements(Map<String, dynamic> props, dynamic bound) {
    final map = <String, CapabilityRequirement>{};
    void addItem(dynamic raw) {
      if (raw is String) {
        final role = raw.trim();
        if (role.isEmpty) return;
        map.putIfAbsent(
          role,
          () => CapabilityRequirement(role: role, title: DslRoleDispatcher.roleDisplayName(role)),
        );
        return;
      }
      if (raw is! Map) return;
      final role = '${raw['role'] ?? ''}'.trim();
      if (role.isEmpty) return;
      final title = '${raw['title'] ?? raw['label'] ?? ''}'.trim();
      final kws = raw['keywords'] is List
          ? (raw['keywords'] as List).map((e) => '$e'.trim()).where((s) => s.isNotEmpty).toList()
          : const <String>[];
      map[role] = CapabilityRequirement(
        role: role,
        title: title.isNotEmpty ? title : DslRoleDispatcher.roleDisplayName(role),
        description: '${raw['description'] ?? ''}'.trim(),
        suggestedAppId: '${raw['suggestedAppId'] ?? raw['appId'] ?? ''}'.trim(),
        keywords: kws,
        required: raw['required'] == true,
      );
    }

    for (final src in [props['roles'], props['registry'], props['requirements'], props['capabilities'], bound]) {
      if (src is List) {
        for (final item in src) {
          addItem(item);
        }
      }
    }
    return map.values.toList();
  }

  static CapabilitySnapshot buildSnapshot({
    required List<CapabilityRequirement> requirements,
    bool showUnregistered = true,
  }) {
    final reg = ContributionRegistry.instance.providers;
    final all = reg.listAll();
    final registeredRoles = requirements.map((r) => r.role).toSet();

    final groups = <ResolvedCapabilityGroup>[];
    for (final req in requirements) {
      final matched = all
          .where((p) => p.role == req.role)
          .map((p) => CapabilityProviderEntry(descriptor: p, enabled: reg.isEnabled(p.uniqueKey)))
          .toList()
        ..sort((a, b) => b.descriptor.priority.compareTo(a.descriptor.priority));
      groups.add(ResolvedCapabilityGroup(requirement: req, providers: matched));
    }

    final extras = showUnregistered
        ? all
            .where((p) => !registeredRoles.contains(p.role))
            .map((p) => CapabilityProviderEntry(descriptor: p, enabled: reg.isEnabled(p.uniqueKey)))
            .toList()
        : const <CapabilityProviderEntry>[];

    return CapabilitySnapshot(registered: groups, extras: extras);
  }

  static Future<void> toggleProvider(String uniqueKey, bool enabled) =>
      ContributionRegistry.instance.setProviderEnabled(uniqueKey, enabled);

  static Future<void> refreshContributions() => DslAppRepository.syncContributions();

  /// 从用户已配置的外部规则仓库检索匹配组件并一键安装（零客户端硬编码 URL）
  static Future<CapabilityInstallResult> tryInstallFromConfiguredRepo(
    CapabilityRequirement req, {
    MarketService? marketService,
  }) async {
    final service = marketService ?? MarketService();
    final subUrl = await service.getSubscriptionUrl();
    if (subUrl == null || subUrl.trim().isEmpty) {
      return const CapabilityInstallResult(ok: false, message: '尚未配置外部规则仓库地址', repoConfigured: false);
    }
    final items = await service.fetchMarketRules(forceRefresh: false);
    final matched = findMatchingMarketItem(items, req);
    if (matched == null) {
      return CapabilityInstallResult(ok: false, message: '当前规则仓库未匹配到「${req.title}」', repoConfigured: true);
    }
    final rule = await service.installOrUpdateRule(matched);
    await DslAppRepository.syncContributions();
    return CapabilityInstallResult(ok: true, message: '已安装「${rule.title}」并装载能力');
  }

  static MarketRuleItem? findMatchingMarketItem(List<MarketRuleItem> items, CapabilityRequirement req) {
    final sug = req.suggestedAppId.trim().toLowerCase();
    if (sug.isNotEmpty) {
      for (final item in items) {
        final id = item.id.trim().toLowerCase();
        if (id == sug || id == 'tool:$sug' || id.endsWith(':$sug')) return item;
      }
    }
    final terms = <String>[
      if (req.role.isNotEmpty) req.role.toLowerCase(),
      ...req.keywords.map((e) => e.toLowerCase()),
    ];
    for (final item in items) {
      final hay = '${item.id} ${item.title} ${item.description} ${item.category} ${item.rawCategory}'.toLowerCase();
      if (terms.any((t) => t.length >= 3 && hay.contains(t))) return item;
    }
    return null;
  }

  static Future<CapabilityInstallResult> importFromText(String rawText) async {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return const CapabilityInstallResult(ok: false, message: '请输入规则链接、口令或 JSON');
    final res = await RuleImportService.instance.parseAndImport(trimmed, useAutoGroupRecommendation: true);
    await DslAppRepository.syncContributions();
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
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => MarketPage(initialCategory: category)),
    );
    await DslAppRepository.syncContributions();
  }

  /// 打开快速安装 / 导入组件弹窗（链接/口令粘贴、本地文件、规则仓库）
  static Future<CapabilityInstallResult?> showQuickImportDialog(
    BuildContext context, {
    CapabilityRequirement? targetRequirement,
  }) async {
    final ctrl = TextEditingController();
    final action = await showDialog<({String mode, String text})>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          targetRequirement == null ? '快速安装 / 导入能力组件' : '安装「${targetRequirement.title}」',
          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                targetRequirement == null
                    ? '支持粘贴 rule.json 直链、rules-index.json 规则仓库、dcapp1: 分享口令或完整 JSON；也可选择本地文件或进入规则仓库安装。'
                    : '客户端不预置第三方代码；请从您配置的规则仓库安装，或直接粘贴组件直链/口令、选择本地文件导入（需能力角色：${targetRequirement.role}）。',
                style: TextStyle(fontSize: 12.5, color: Theme.of(ctx).hintColor),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                maxLines: 3,
                minLines: 2,
                decoration: InputDecoration(
                  labelText: '组件直链 / dcapp1: 口令 / 规则仓库地址',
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
          TextButton(
            onPressed: () => Navigator.of(ctx).pop((mode: 'market', text: '')),
            child: const Text('规则仓库'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop((mode: 'file', text: '')),
            child: const Text('本地文件'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop((mode: 'text', text: ctrl.text.trim())),
            child: const Text('立即导入'),
          ),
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
    return importFromText(action.text);
  }
}
