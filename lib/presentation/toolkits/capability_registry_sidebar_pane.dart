import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/dsl/dsl_app_repository.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/market/market_service.dart';
import '../../core/market/rule_import_service.dart';
import '../../core/toolkits/capability_base_registry.dart';
import '../../core/toolkits/dsl_capability_install_helper.dart';
import '../../domain/models/rule.dart';
import '../dsl/deep_app_host_page.dart';
import '../pages/market/market_capability_tags.dart';
import 'capability_registry_dialogs.dart';

/// 侧边栏嵌入式「能力底座」动态注册与管理面板
class CapabilityRegistrySidebarPane extends StatefulWidget {
  final List<HikerRule> allRawRules;
  final VoidCallback onRefreshRules;
  final ValueChanged<HikerRule>? onOpenRule;
  final VoidCallback? onOpenMarketCapabilities;

  const CapabilityRegistrySidebarPane({
    super.key,
    required this.allRawRules,
    required this.onRefreshRules,
    this.onOpenRule,
    this.onOpenMarketCapabilities,
  });

  @override
  State<CapabilityRegistrySidebarPane> createState() => _CapabilityRegistrySidebarPaneState();
}

class _CapabilityRegistrySidebarPaneState extends State<CapabilityRegistrySidebarPane> {
  String _filter = 'all'; // all | enabled | disabled
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    CapabilityBaseRegistry.instance.ensureLoaded();
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg), backgroundColor: isError ? Colors.red.shade700 : null),
    );
  }

  Future<void> _registerLocalMiniApps() async {
    final registry = CapabilityBaseRegistry.instance;
    final candidates = widget.allRawRules
        .where((r) => r.type != 'rule_interface' && r.type != 'sub_rule' && !registry.isHiddenCapabilityRule(r))
        .toList();
    final chosen = await showPickLocalRulesForCapabilityDialog(context, candidates);
    if (chosen == null || chosen.isEmpty || !mounted) return;
    setState(() => _busy = true);
    try {
      for (final r in chosen) {
        await registry.registerRule(r, source: 'manual');
      }
      widget.onRefreshRules();
      _toast('已将 ${chosen.length} 项规则纳管为能力底座，已从「小程序」列表隐藏');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _registerFromMarket(Set<String> registeredKeys) async {
    final chosen = await showPickMarketCapabilityDialog(context, registeredKeys: registeredKeys);
    if (chosen == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final installed = await MarketService.instance.installOrUpdateRule(chosen);
      await CapabilityBaseRegistry.instance.registerRule(
        installed,
        extraRoles: chosen.roles,
        description: chosen.description,
        source: 'market',
      );
      widget.onRefreshRules();
      _toast('已安装并注册底座「${installed.title}」');
    } catch (e) {
      _toast('注册底座失败：$e', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _registerViaImport() async {
    final beforeIds = widget.allRawRules.map((e) => e.id).toSet();
    final res = await DslCapabilityInstallHelper.showQuickImportDialog(context);
    if (res == null || !mounted) return;
    if (!res.ok) {
      _toast(res.message, isError: true);
      return;
    }
    try {
      final allAfter = await AppDatabase.instance.getAllRuleMetadata();
      final added = allAfter.where((r) => !beforeIds.contains(r.id)).toList();
      for (final r in added) {
        await CapabilityBaseRegistry.instance.registerRule(r, source: 'import');
      }
      RuleImportService.changeNotifier.notifyRuleChanged();
      widget.onRefreshRules();
      _toast(added.isNotEmpty ? '已导入并注册 ${added.length} 个能力底座' : res.message);
    } catch (e) {
      _toast('导入后同步底座失败：$e', isError: true);
    }
  }

  Future<void> _editRoles(CapabilityBaseSnapshot snap) async {
    final updated = await showEditCapabilityRolesDialog(context, snap);
    if (updated == null || !mounted) return;
    await CapabilityBaseRegistry.instance.updateCustomRoles(snap, updated);
    _toast('已更新「${snap.title}」的能力提供清单');
  }

  Future<void> _moveBackToMiniApp(CapabilityBaseSnapshot snap) async {
    if (snap.rule == null) return;
    await CapabilityBaseRegistry.instance.unregisterToMiniApp(snap.rule!);
    widget.onRefreshRules();
    _toast('已将「${snap.title}」恢复展示在「小程序」列表');
  }

  Future<void> _uninstallBase(CapabilityBaseSnapshot snap) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('卸载能力底座「${snap.title}」？'),
        content: const Text('卸载后将清理本地规则包并注销其提供的能力，其他依赖该能力的小程序功能将受影响。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('确认卸载'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await CapabilityBaseRegistry.instance.removeAndUninstall(snap);
    widget.onRefreshRules();
    _toast('已卸载能力底座「${snap.title}」');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final listenable = Listenable.merge([CapabilityBaseRegistry.instance, ContributionRegistry.instance]);

    return AnimatedBuilder(
      animation: listenable,
      builder: (context, _) {
        final snapshots = CapabilityBaseRegistry.instance.buildSnapshots(widget.allRawRules);
        final registeredKeys = snapshots.map((s) => s.key).toSet();
        final visible = snapshots.where((s) {
          if (_filter == 'enabled') return s.enabled;
          if (_filter == 'disabled') return !s.enabled;
          return true;
        }).toList();

        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 6, 4),
              child: Row(
                children: [
                  Icon(Icons.extension_outlined, size: 17, color: cs.primary),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '能力底座 (${snapshots.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                    ),
                  ),
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 8),
                      child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  else
                    IconButton(
                      icon: const Icon(Icons.refresh_rounded, size: 18),
                      tooltip: '刷新能力列表',
                      visualDensity: VisualDensity.compact,
                      constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
                      padding: EdgeInsets.zero,
                      onPressed: widget.onRefreshRules,
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  FilledButton.tonalIcon(
                    key: const ValueKey('cap_register_local_btn'),
                    style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6)),
                    icon: const Icon(Icons.playlist_add_rounded, size: 15),
                    label: const Text('纳管本地规则', style: TextStyle(fontSize: 11.5)),
                    onPressed: _busy ? null : _registerLocalMiniApps,
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('cap_register_market_btn'),
                    style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6)),
                    icon: const Icon(Icons.cloud_download_outlined, size: 15),
                    label: const Text('仓库添加', style: TextStyle(fontSize: 11.5)),
                    onPressed: _busy ? null : () => _registerFromMarket(registeredKeys),
                  ),
                  OutlinedButton.icon(
                    key: const ValueKey('cap_register_import_btn'),
                    style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6)),
                    icon: const Icon(Icons.link_rounded, size: 15),
                    label: const Text('口令/文件', style: TextStyle(fontSize: 11.5)),
                    onPressed: _busy ? null : _registerViaImport,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
              child: Row(
                children: [
                  for (final f in const [('all', '全部'), ('enabled', '已启用'), ('disabled', '已停用')]) ...[
                    ChoiceChip(
                      label: Text(f.$2, style: const TextStyle(fontSize: 11)),
                      selected: _filter == f.$1,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => setState(() => _filter = f.$1),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: visible.isEmpty
                  ? _buildEmptyState(context, snapshots.isEmpty)
                  : ListView.separated(
                      padding: const EdgeInsets.all(10),
                      itemCount: visible.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (_, idx) => _buildBaseCard(context, visible[idx]),
                    ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildEmptyState(BuildContext context, bool noBasesAtAll) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.extension_off_outlined, size: 36, color: theme.hintColor),
            const SizedBox(height: 8),
            Text(
              noBasesAtAll ? '暂无已注册的能力底座' : '当前筛选下无能力底座',
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 4),
            Text(
              '可从规则仓库「能力底座」分类安装，或将现有小程序纳管到底座中隐藏展示并供其他应用调用。',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: theme.hintColor),
            ),
            if (widget.onOpenMarketCapabilities != null && noBasesAtAll) ...[
              const SizedBox(height: 10),
              FilledButton.tonal(
                onPressed: widget.onOpenMarketCapabilities,
                child: const Text('前往仓库查看能力底座'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _openCapabilityBase(CapabilityBaseSnapshot snap) async {
    final rule = snap.rule;
    if (rule != null && widget.onOpenRule != null) {
      widget.onOpenRule!(rule);
      return;
    }
    try {
      final pkg = await DslAppRepository.resolveAppById(snap.appId);
      if (pkg != null && pkg.pages.isNotEmpty && mounted) {
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => DeepAppHostPage(pkg: pkg)),
        );
        return;
      }
    } catch (_) {}
    _toast('该能力底座仅提供后台能力接口，暂无独立页面');
  }

  Widget _buildBaseCard(BuildContext context, CapabilityBaseSnapshot snap) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final canOpen = snap.hasUiPages && (snap.rule != null || snap.appId.isNotEmpty);
    return Container(
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest.withOpacity(0.32),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: snap.enabled ? cs.primary.withOpacity(0.24) : theme.dividerColor.withOpacity(0.2)),
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: canOpen ? () => _openCapabilityBase(snap) : null,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  snap.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                                ),
                              ),
                              if (canOpen) ...[
                                const SizedBox(width: 4),
                                Icon(Icons.open_in_new_rounded, size: 13, color: cs.primary),
                              ],
                            ],
                          ),
                          Text('ID: ${snap.appId} · v${snap.version}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: theme.hintColor)),
                        ],
                      ),
                    ),
                    Switch(
                      value: snap.enabled,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onChanged: (v) => CapabilityBaseRegistry.instance.setCapabilityEnabled(snap.appId, v),
                    ),
                  ],
                ),
                if (snap.description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(snap.description, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                ],
                const SizedBox(height: 6),
                snap.roles.isNotEmpty
                    ? MarketCapabilityTags(roles: snap.roles, maxTags: 6)
                    : Text('尚未识别到提供角色，可点击「编辑能力」手工标记', style: TextStyle(fontSize: 11, color: cs.error)),
                if (snap.exportedPipelines.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    '导出能力接口 (${snap.exportedPipelines.length}): ${snap.exportedPipelines.map((e) => e.description.isNotEmpty ? e.description : e.name).take(4).join(' · ')}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: theme.hintColor),
                  ),
                ],
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: [
                    if (canOpen)
                      FilledButton.tonal(
                        style: FilledButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2)),
                        onPressed: () => _openCapabilityBase(snap),
                        child: const Text('进入页面', style: TextStyle(fontSize: 11)),
                      ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2)),
                      onPressed: () => _editRoles(snap),
                      child: const Text('编辑能力', style: TextStyle(fontSize: 11)),
                    ),
                    if (snap.rule != null)
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2)),
                        onPressed: () => _moveBackToMiniApp(snap),
                        child: const Text('移回小程序', style: TextStyle(fontSize: 11)),
                      ),
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: cs.error,
                        visualDensity: VisualDensity.compact,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      ),
                      onPressed: () => _uninstallBase(snap),
                      child: const Text('卸载', style: TextStyle(fontSize: 11)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
