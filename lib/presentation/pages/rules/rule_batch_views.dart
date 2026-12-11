import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';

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
                child: FilledButton.icon(
                  onPressed: onOpenRuleRepo,
                  style: FilledButton.styleFrom(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  icon: const Icon(Icons.cloud_download_outlined, size: 19),
                  label: const Text('规则仓库一键导入', style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 44,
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
                  if (!isTv && onCreateRule != null) ...[
                    const SizedBox(width: 10),
                    Expanded(
                      child: SizedBox(
                        height: 44,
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
    final cs = theme.colorScheme;
    final visibleGroups = availableGroups.where((g) => countRulesInGroup(g) > 0 || g == selectedGroup).toList();

    Widget buildPill({
      required String label,
      int? count,
      required bool selected,
      required VoidCallback onTap,
      IconData? leadingIcon,
    }) {
      return Material(
        color: selected ? cs.primary : cs.surfaceContainerHighest.withOpacity(0.5),
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(20),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (leadingIcon != null) ...[
                  Icon(leadingIcon, size: 14, color: selected ? cs.onPrimary : theme.hintColor),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: selected ? cs.onPrimary : cs.onSurface.withOpacity(0.84),
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 5),
                  Text(
                    '$count',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: selected ? cs.onPrimary.withOpacity(0.85) : theme.hintColor.withOpacity(0.8),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
            children: [
              buildPill(
                label: '全部',
                count: totalCount,
                selected: selectedGroup == '全部',
                onTap: () => onSelectGroup('全部'),
              ),
              const SizedBox(width: 8),
              ...visibleGroups.map((g) {
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: buildPill(
                    label: g,
                    count: countRulesInGroup(g),
                    selected: selectedGroup == g,
                    onTap: () => onSelectGroup(g),
                  ),
                );
              }),
              buildPill(
                label: '新建',
                leadingIcon: Icons.add_rounded,
                selected: false,
                onTap: onCreateGroup,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 小程序管理页搜索栏
class RuleSearchBar extends StatelessWidget {
  final TextEditingController controller;
  final String query;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  const RuleSearchBar({
    super.key,
    required this.controller,
    required this.query,
    required this.onChanged,
    required this.onClear,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1080),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: SizedBox(
            height: 42,
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 14),
              decoration: InputDecoration(
                hintText: '搜索名称、作者或分组...',
                hintStyle: TextStyle(fontSize: 13.5, color: theme.hintColor.withOpacity(0.75)),
                prefixIcon: Icon(Icons.search_rounded, size: 19, color: theme.hintColor),
                prefixIconConstraints: const BoxConstraints(minWidth: 40, minHeight: 40),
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
                contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                  borderSide: BorderSide(color: cs.primary.withOpacity(0.55), width: 1.2),
                ),
              ),
            ),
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
