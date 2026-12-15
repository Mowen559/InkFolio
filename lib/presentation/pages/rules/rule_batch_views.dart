import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/guide/feature_guide_anchor_registry.dart';
import '../../components/compact_filter_dropdown.dart';

/// 暂无小程序规则时的空态引导视图
class RuleEmptyStateView extends StatelessWidget {
  final VoidCallback onOpenRuleRepo;
  final VoidCallback onShowImportDialog;
  final VoidCallback? onCreateRule;

  const RuleEmptyStateView({
    super.key,
    required this.onOpenRuleRepo,
    required this.onShowImportDialog,
    this.onCreateRule,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    final isTv = DeviceProfile.isTv(context);

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 400),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      primary.withOpacity(0.16),
                      primary.withOpacity(0.06),
                    ],
                  ),
                  border: Border.all(color: primary.withOpacity(0.18)),
                ),
                child: Icon(Icons.extension_outlined, size: 36, color: primary),
              ),
              const SizedBox(height: 18),
              const Text(
                '暂无小程序规则',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.2),
              ),
              const SizedBox(height: 8),
              Text(
                isTv
                    ? '可从规则仓库一键导入，或通过局域网推送 / 规则云空间同步'
                    : '您可以从规则仓库一键导入，或粘贴规则口令快速开始',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, height: 1.5, color: theme.hintColor),
              ),
              const SizedBox(height: 24),
              SizedBox(
                width: double.infinity,
                height: 46,
                child: FeatureGuideAnchor(
                  anchorId: FeatureGuideAnchors.rulesEmptyRepoBtn,
                  child: FilledButton.icon(
                    onPressed: onOpenRuleRepo,
                    style: FilledButton.styleFrom(
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: const Icon(Icons.cloud_download_outlined, size: 19),
                    label: const Text('规则仓库一键导入', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 44,
                      child: FeatureGuideAnchor(
                        anchorId: FeatureGuideAnchors.rulesEmptyImportBtn,
                        child: OutlinedButton.icon(
                          onPressed: onShowImportDialog,
                          style: OutlinedButton.styleFrom(
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                            side: BorderSide(color: theme.dividerColor.withOpacity(0.35)),
                          ),
                          icon: Icon(isTv ? Icons.wifi_tethering_rounded : Icons.add_rounded, size: 18),
                          label: Text(isTv ? '局域网 / 云导入' : '导入口令', style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                        ),
                      ),
                    ),
                  ),
                  if (!isTv && onCreateRule != null) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 44,
                        child: FeatureGuideAnchor(
                          anchorId: FeatureGuideAnchors.rulesEmptyCreateBtn,
                          child: OutlinedButton.icon(
                            onPressed: onCreateRule,
                            style: OutlinedButton.styleFrom(
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              side: BorderSide(color: theme.dividerColor.withOpacity(0.35)),
                            ),
                            icon: const Icon(Icons.edit_note_rounded, size: 18),
                            label: const Text('新建规则', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 20),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  color: isDark
                      ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.24)
                      : theme.colorScheme.surfaceContainerHighest.withOpacity(0.45),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline_rounded, size: 16, color: theme.hintColor),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isTv
                            ? 'TV 端推荐通过规则仓库、局域网互传或规则云空间获取规则'
                            : '支持海阔视界口令、云剪贴板、DeepPage DSL 及本地规则包导入',
                        style: TextStyle(fontSize: 11.5, height: 1.4, color: theme.hintColor),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 顶部分组筛选胶囊条（隐藏空计数噪声，选中态主色胶囊）
class RuleGroupFilterBar extends StatelessWidget {
  final int totalCount;
  final List<String> availableGroups;
  final String selectedGroup;
  final int Function(String group) countRulesInGroup;
  final ValueChanged<String> onSelectGroup;
  final VoidCallback onCreateGroup;

  const RuleGroupFilterBar({
    super.key,
    required this.totalCount,
    required this.availableGroups,
    required this.selectedGroup,
    required this.countRulesInGroup,
    required this.onSelectGroup,
    required this.onCreateGroup,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visibleGroups = availableGroups.where((g) => countRulesInGroup(g) > 0 || g == selectedGroup).toList();
    final options = <CompactFilterOption<String>>[
      (value: '全部', label: '全部', count: totalCount, icon: Icons.apps_rounded),
      for (final g in visibleGroups)
        (value: g, label: g, count: countRulesInGroup(g), icon: Icons.folder_outlined),
    ];

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: CompactFilterDropdown<String>(
          buttonKey: const ValueKey('manage_group_dropdown'),
          padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
          selectedValue: selectedGroup,
          options: options,
          prefix: '分组',
          tooltip: '切换管理分组',
          onSelected: onSelectGroup,
          onReset: selectedGroup != '全部' ? () => onSelectGroup('全部') : null,
          trailing: InkWell(
            onTap: onCreateGroup,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              height: 31,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.45),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add_rounded, size: 15, color: theme.colorScheme.primary),
                  const SizedBox(width: 2),
                  const Text('新建', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 小程序管理页单行搜索与分组筛选工具栏（消除搜索栏右侧留白与独立换行）
class RuleSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final int? totalCount;
  final List<String>? availableGroups;
  final String? selectedGroup;
  final int Function(String group)? countRulesInGroup;
  final ValueChanged<String>? onSelectGroup;

  const RuleSearchBar({
    super.key,
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.onClear,
    this.totalCount,
    this.availableGroups,
    this.selectedGroup,
    this.countRulesInGroup,
    this.onSelectGroup,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final hasGroupFilter =
        availableGroups != null && selectedGroup != null && countRulesInGroup != null && onSelectGroup != null;
    final options = hasGroupFilter
        ? <CompactFilterOption<String>>[
            (value: '全部', label: '全部', count: totalCount ?? 0, icon: Icons.apps_rounded),
            for (final g in availableGroups!.where((g) => countRulesInGroup!(g) > 0 || g == selectedGroup))
              (value: g, label: g, count: countRulesInGroup!(g), icon: Icons.folder_outlined),
          ]
        : const <CompactFilterOption<String>>[];

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: LayoutBuilder(
            builder: (_, constraints) {
              final narrow = constraints.maxWidth < 380;
              return Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 40,
                      child: TextField(
                        controller: controller,
                        onChanged: onChanged,
                        textInputAction: TextInputAction.search,
                        style: const TextStyle(fontSize: 13.5),
                        decoration: InputDecoration(
                          hintText: '搜索名称、作者或分组...',
                          hintStyle: TextStyle(fontSize: 13, color: theme.hintColor.withOpacity(0.75)),
                          prefixIcon: Icon(Icons.search_rounded, size: 18, color: theme.hintColor),
                          prefixIconConstraints: const BoxConstraints(minWidth: 38, minHeight: 38),
                          suffixIcon: query.isNotEmpty
                              ? IconButton(
                                  icon: const Icon(Icons.close_rounded, size: 17),
                                  tooltip: '清空搜索',
                                  onPressed: onClear,
                                )
                              : null,
                          filled: true,
                          fillColor: cs.surfaceContainerHighest.withOpacity(0.55),
                          isDense: true,
                          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: BorderSide(color: cs.primary.withOpacity(0.55), width: 1.2),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (hasGroupFilter) ...[
                    const SizedBox(width: 8),
                    ConstrainedBox(
                      constraints: BoxConstraints(maxWidth: narrow ? 116 : 168),
                      child: CompactFilterDropdown<String>(
                        buttonKey: const ValueKey('manage_group_dropdown'),
                        selectedValue: selectedGroup!,
                        options: options,
                        prefix: '分组',
                        showPrefix: !narrow,
                        height: 40,
                        tooltip: '切换管理分组',
                        onSelected: onSelectGroup!,
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

/// 分组或搜索筛选下无规则时的空态视图
class RuleEmptyGroupView extends StatelessWidget {
  final String selectedGroup;
  final String searchQuery;
  final VoidCallback onShowAll;
  final VoidCallback? onClearSearch;

  const RuleEmptyGroupView({
    super.key,
    required this.selectedGroup,
    this.searchQuery = '',
    required this.onShowAll,
    this.onClearSearch,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasSearch = searchQuery.trim().isNotEmpty;
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            hasSearch ? Icons.search_off_rounded : Icons.folder_open_outlined,
            size: 56,
            color: theme.hintColor.withOpacity(0.4),
          ),
          const SizedBox(height: 12),
          Text(
            hasSearch ? '未找到匹配「${searchQuery.trim()}」的小程序' : '分组「$selectedGroup」下暂无小程序',
            style: TextStyle(fontSize: 15, color: theme.hintColor),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: hasSearch ? (onClearSearch ?? onShowAll) : onShowAll,
            icon: Icon(hasSearch ? Icons.clear_rounded : Icons.arrow_back_rounded, size: 16),
            label: Text(hasSearch ? '清空搜索' : '查看全部小程序'),
          ),
        ],
      ),
    );
  }
}

/// 嵌入侧边栏时的「小程序管理」紧凑顶栏
class RuleManagerEmbeddedHeader extends StatelessWidget {
  final bool isBatchMode;
  final int selectedCount;
  final bool allFilteredSelected;
  final VoidCallback onExitBatch;
  final VoidCallback onToggleSelectAll;
  final VoidCallback? onDeleteSelected;
  final VoidCallback onShowImportDialog;
  final VoidCallback onEnterBatchMode;

  const RuleManagerEmbeddedHeader({
    super.key,
    required this.isBatchMode,
    required this.selectedCount,
    required this.allFilteredSelected,
    required this.onExitBatch,
    required this.onToggleSelectAll,
    required this.onDeleteSelected,
    required this.onShowImportDialog,
    required this.onEnterBatchMode,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 4),
      child: Row(children: isBatchMode
          ? [
              IconButton(icon: const Icon(Icons.close_rounded, size: 19), tooltip: '退出批量管理', onPressed: onExitBatch, visualDensity: VisualDensity.compact),
              Expanded(child: Text('已选 $selectedCount 项', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700))),
              TextButton(onPressed: onToggleSelectAll, style: TextButton.styleFrom(visualDensity: VisualDensity.compact), child: Text(allFilteredSelected ? '取消全选' : '全选', style: const TextStyle(fontSize: 12))),
              IconButton(icon: const Icon(Icons.delete_sweep_rounded, color: Colors.redAccent, size: 20), tooltip: '批量删除已选项', onPressed: onDeleteSelected, visualDensity: VisualDensity.compact),
            ]
          : [
              Icon(Icons.dashboard_customize_outlined, size: 17, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 6),
              const Expanded(child: Text('小程序管理', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700))),
              IconButton(icon: const Icon(Icons.add_rounded, size: 21), tooltip: '导入规则口令', onPressed: onShowImportDialog, visualDensity: VisualDensity.compact),
              IconButton(icon: const Icon(Icons.checklist_rounded, size: 19), tooltip: '批量管理', onPressed: onEnterBatchMode, visualDensity: VisualDensity.compact),
            ]),
    );
  }
}

/// 批量管理模式底部操作栏
class RuleBatchBottomBar extends StatelessWidget {
  final int selectedCount;
  final VoidCallback onCancel;
  final VoidCallback onDeleteSelected;

  const RuleBatchBottomBar({
    super.key,
    required this.selectedCount,
    required this.onCancel,
    required this.onDeleteSelected,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surface,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.08),
              blurRadius: 10,
              offset: const Offset(0, -3),
            ),
          ],
        ),
        child: Row(
          children: [
            Text(
              '已选择 $selectedCount 个小程序',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
            ),
            const Spacer(),
            OutlinedButton(onPressed: onCancel, child: const Text('取消')),
            const SizedBox(width: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: selectedCount == 0 ? null : onDeleteSelected,
              icon: const Icon(Icons.delete_sweep_rounded, size: 18),
              label: Text('彻底删除 ($selectedCount)'),
            ),
          ],
        ),
      ),
    );
  }
}
