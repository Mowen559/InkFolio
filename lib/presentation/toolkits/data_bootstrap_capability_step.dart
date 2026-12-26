import 'package:flutter/material.dart';

import '../../core/database/app_database.dart';
import '../../core/dsl/dsl_app_repository.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/market/market_service.dart';
import '../../core/market/rule_import_service.dart';
import '../../core/toolkits/capability_base_registry.dart';
import '../../domain/models/rule.dart';

typedef CapabilityListLoader = Future<List<MarketRuleItem>> Function({bool forceRefresh});
typedef CapabilityInstalledLoader = Future<Map<String, HikerRule>> Function();
typedef CapabilityInstaller = Future<HikerRule> Function(MarketRuleItem item);
typedef CapabilityUninstaller = Future<void> Function(String ruleId);

/// 向导最后一步「规则仓库能力底座」数据状态与批量导入/卸载辅助器
class CapabilityStepController {
  CapabilityStepController({
    this.loaderOverride,
    this.installedLoaderOverride,
    this.installerOverride,
    this.uninstallerOverride,
  });

  final CapabilityListLoader? loaderOverride;
  final CapabilityInstalledLoader? installedLoaderOverride;
  final CapabilityInstaller? installerOverride;
  final CapabilityUninstaller? uninstallerOverride;

  List<MarketRuleItem> items = const [];
  Map<String, HikerRule> installedByTitle = const {};
  final Set<String> selectedIds = <String>{};
  final Map<String, String> errorById = <String, String>{};
  bool isInstalling = false;
  int completedCount = 0;
  int totalToInstall = 0;
  String? loadError;

  HikerRule? _findInstalledRule(MarketRuleItem item) {
    final normId = CapabilityBaseRegistry.normalizeKey(item.id);
    for (final rule in installedByTitle.values) {
      if (CapabilityBaseRegistry.normalizeKey(rule.id) == normId ||
          rule.url.trim() == 'deepapp://$normId') {
        return rule;
      }
    }
    return installedByTitle[item.title];
  }

  bool isInstalled(MarketRuleItem item) => _findInstalledRule(item) != null;

  bool get allInstalled => items.isNotEmpty && items.every(isInstalled);

  int get pickedPendingCount =>
      items.where((it) => !isInstalled(it) && selectedIds.contains(it.id)).length;

  Future<void> load({
    required bool hasCustomCatalogOverride,
    bool forceRefresh = false,
  }) async {
    loadError = null;
    try {
      if (hasCustomCatalogOverride && loaderOverride == null) {
        items = const [];
        installedByTitle = const {};
        return;
      }
      final loaded = loaderOverride != null
          ? await loaderOverride!(forceRefresh: forceRefresh)
          : (await MarketService.instance.fetchMarketRules(forceRefresh: forceRefresh))
              .where((r) => r.isCapabilityBase)
              .toList();
      final installed = installedLoaderOverride != null
          ? await installedLoaderOverride!()
          : await MarketService.instance.getInstalledRuleMap();

      items = loaded;
      installedByTitle = installed;
      if (selectedIds.isEmpty) {
        for (final it in items) {
          if (!isInstalled(it)) selectedIds.add(it.id);
        }
      } else {
        selectedIds.removeWhere((id) => items.any((it) => it.id == id && isInstalled(it)));
      }
    } catch (e) {
      loadError = '$e'.replaceFirst('Bad state: ', '');
    }
  }

  Future<bool> installSelected(VoidCallback onUpdate) async {
    if (loadError != null && items.isEmpty) return false;
    final targets = items.where((it) => !isInstalled(it) && selectedIds.contains(it.id)).toList();
    if (targets.isEmpty) return true;

    isInstalling = true;
    completedCount = 0;
    totalToInstall = targets.length;
    errorById.clear();
    onUpdate();

    var allOk = true;
    for (final item in targets) {
      try {
        final rule = installerOverride != null
            ? await installerOverride!(item)
            : await MarketService.instance.installOrUpdateRule(
                item,
                useAutoGroupRecommendation: true,
              );
        installedByTitle = Map<String, HikerRule>.from(installedByTitle)..[item.title] = rule;
        selectedIds.remove(item.id);
      } catch (e) {
        allOk = false;
        errorById[item.id] = '$e'.replaceFirst('Bad state: ', '');
      }
      completedCount++;
      onUpdate();
    }

    isInstalling = false;
    onUpdate();
    return allOk;
  }

  Future<void> uninstall(MarketRuleItem item, VoidCallback onUpdate) async {
    final existing = _findInstalledRule(item);
    if (existing == null) return;
    if (uninstallerOverride != null) {
      await uninstallerOverride!(existing.id);
    } else {
      final normAppId = CapabilityBaseRegistry.normalizeKey(item.id);
      await AppDatabase.instance.deleteRule(existing.id);
      await CapabilityBaseRegistry.instance.forgetEntryKeys([existing.id, normAppId]);
      if (normAppId.isNotEmpty) {
        await DslAppRepository.removeInstalledApp(normAppId);
        ContributionRegistry.instance.unregisterPackage(normAppId);
      }
      RuleImportService.changeNotifier.notifyRuleChanged();
    }
    installedByTitle = Map<String, HikerRule>.from(installedByTitle)..remove(existing.title);
    selectedIds.add(item.id);
    onUpdate();
  }

  void toggleSelect(String id, bool selected) {
    if (selected) {
      selectedIds.add(id);
    } else {
      selectedIds.remove(id);
    }
  }

  void toggleAllUninstalled(bool selectAll) {
    for (final it in items) {
      if (isInstalled(it)) continue;
      if (selectAll) {
        selectedIds.add(it.id);
      } else {
        selectedIds.remove(it.id);
      }
    }
  }
}

/// 规则仓库「能力底座」单步导入卡片视图
class BootstrapCapabilityStepCard extends StatelessWidget {
  const BootstrapCapabilityStepCard({
    super.key,
    required this.controller,
    required this.onRefresh,
    required this.onStateChanged,
  });

  final CapabilityStepController controller;
  final VoidCallback onRefresh;
  final VoidCallback onStateChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final selectable = controller.items.where((it) => !controller.isInstalled(it)).toList();
    final allPicked = selectable.isNotEmpty &&
        selectable.every((it) => controller.selectedIds.contains(it.id));

    return Card(
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: theme.dividerColor.withOpacity(0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer.withOpacity(0.65),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(Icons.hub_rounded, size: 20, color: cs.primary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('规则仓库能力底座', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                      Text(
                        '导入仓库内置能力底座供跨规则静默按需调用，已装项自动跳过',
                        style: theme.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                if (selectable.isNotEmpty && !controller.isInstalling)
                  TextButton(
                    onPressed: () {
                      controller.toggleAllUninstalled(!allPicked);
                      onStateChanged();
                    },
                    child: Text(allPicked ? '取消全选' : '全选'),
                  ),
              ],
            ),
            if (controller.isInstalling) ...[
              const SizedBox(height: 10),
              LinearProgressIndicator(
                value: controller.totalToInstall > 0
                    ? controller.completedCount / controller.totalToInstall
                    : null,
                minHeight: 5,
                borderRadius: BorderRadius.circular(6),
              ),
              const SizedBox(height: 4),
              Text(
                '正在导入能力底座 (${controller.completedCount}/${controller.totalToInstall})...',
                style: theme.textTheme.bodySmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w600),
              ),
            ],
            const Divider(height: 18),
            if (controller.loadError != null)
              _buildNotice(theme, cs, '${controller.loadError}', showRetry: true)
            else if (controller.items.isEmpty)
              _buildNotice(theme, cs, '当前规则仓库暂无能力底座条目，可直接跳过或完成向导。', showRetry: false)
            else
              for (final item in controller.items) _buildItemRow(theme, cs, item),
          ],
        ),
      ),
    );
  }

  Widget _buildNotice(ThemeData theme, ColorScheme cs, String text, {required bool showRetry}) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(0.4),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
          if (showRetry) TextButton(onPressed: onRefresh, child: const Text('重试')),
        ],
      ),
    );
  }

  Widget _buildItemRow(ThemeData theme, ColorScheme cs, MarketRuleItem item) {
    final installed = controller.isInstalled(item);
    final selected = installed || controller.selectedIds.contains(item.id);
    final err = controller.errorById[item.id];
    final roleHint = item.roles.isNotEmpty ? item.roles.join(' · ') : '';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      decoration: BoxDecoration(
        color: installed
            ? Colors.green.withOpacity(0.06)
            : (selected ? cs.primaryContainer.withOpacity(0.22) : cs.surfaceContainerLowest),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: installed
              ? Colors.green.withOpacity(0.35)
              : (selected ? cs.primary.withOpacity(0.4) : theme.dividerColor.withOpacity(0.35)),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Checkbox(
            value: selected,
            onChanged: installed || controller.isInstalling
                ? null
                : (v) {
                    controller.toggleSelect(item.id, v == true);
                    onStateChanged();
                  },
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(item.title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                    _pill(installed ? '已安装' : '推荐', installed ? Colors.green.shade700 : cs.primary),
                    if (item.version.isNotEmpty)
                      Text('v${item.version}', style: TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                  ],
                ),
                if (item.description.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(item.description, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                ],
                if (roleHint.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(roleHint, style: TextStyle(fontSize: 11, color: cs.primary.withOpacity(0.85))),
                ],
                if (err != null && err.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text('失败: $err', style: TextStyle(fontSize: 11.5, color: cs.error)),
                ],
              ],
            ),
          ),
          if (installed)
            TextButton(
              onPressed: controller.isInstalling ? null : () => controller.uninstall(item, onStateChanged),
              child: Text('卸载', style: TextStyle(color: cs.error, fontSize: 12)),
            ),
        ],
      ),
    );
  }

  Widget _pill(String label, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
        decoration: BoxDecoration(
          color: color.withOpacity(0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(label, style: TextStyle(fontSize: 10.5, color: color, fontWeight: FontWeight.w600)),
      );
}
