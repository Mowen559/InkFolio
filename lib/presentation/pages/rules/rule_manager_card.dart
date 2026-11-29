import 'package:flutter/material.dart';
import '../../../domain/models/rule.dart';
import '../../components/tv_focusable_card.dart';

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
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.colorScheme.primary.withOpacity(0.1),
              ),
              child: Icon(Icons.layers_clear_outlined, size: 40, color: theme.colorScheme.primary),
            ),
            const SizedBox(height: 16),
            const Text('暂无小程序规则', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text(
              '您可以从规则仓库一键导入，或粘贴海阔规则口令',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: theme.hintColor),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onOpenRuleRepo,
                  icon: const Icon(Icons.cloud_download_outlined, size: 18),
                  label: const Text('规则仓库一键导入'),
                ),
                OutlinedButton.icon(
                  onPressed: onShowImportDialog,
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text('导入口令'),
                ),
                if (onCreateRule != null)
                  OutlinedButton.icon(
                    onPressed: onCreateRule,
                    icon: const Icon(Icons.edit_note_rounded, size: 18),
                    label: const Text('新建规则'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 顶部分组筛选胶囊条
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
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        children: [
          ChoiceChip(
            label: Text('全部 ($totalCount)'),
            selected: selectedGroup == '全部',
            onSelected: (selected) {
              if (selected) onSelectGroup('全部');
            },
          ),
          const SizedBox(width: 8),
          ...availableGroups.map((g) {
            final count = countRulesInGroup(g);
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text('$g ($count)'),
                selected: selectedGroup == g,
                onSelected: (selected) {
                  if (selected) onSelectGroup(g);
                },
              ),
            );
          }),
          ActionChip(
            avatar: const Icon(Icons.add_rounded, size: 16),
            label: const Text('新建分组'),
            onPressed: onCreateGroup,
          ),
        ],
      ),
    );
  }
}

/// TV 可聚焦小程序规则管理卡片
class RuleManagerCard extends StatelessWidget {
  final HikerRule rule;
  final bool isActive;
  final bool isCopying;
  final bool isBatchMode;
  final bool isSelected;
  final VoidCallback onSelect;
  final VoidCallback? onLongPress;
  final ValueChanged<bool?>? onSelectionChanged;
  final VoidCallback onChangeGroup;
  final VoidCallback onCopyShortCommand;
  final VoidCallback? onEdit;
  final VoidCallback onDelete;

  const RuleManagerCard({
    super.key,
    required this.rule,
    required this.isActive,
    required this.isCopying,
    this.isBatchMode = false,
    this.isSelected = false,
    required this.onSelect,
    this.onLongPress,
    this.onSelectionChanged,
    required this.onChangeGroup,
    required this.onCopyShortCommand,
    this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final groupLabel = (rule.group != null && rule.group!.trim().isNotEmpty) ? rule.group!.trim() : '默认';
    final highlightBorder = (isBatchMode && isSelected) || isActive;

    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(
          color: highlightBorder ? theme.colorScheme.primary : theme.dividerColor.withOpacity(0.08),
          width: highlightBorder ? 1.5 : 0.8,
        ),
      ),
      color: (isBatchMode && isSelected)
          ? theme.colorScheme.primary.withOpacity(0.12)
          : (isActive ? theme.colorScheme.primary.withOpacity(0.06) : null),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: TvFocusable(
                onTap: onSelect,
                onLongPress: onLongPress,
                borderRadius: BorderRadius.circular(12),
                scaleMultiplier: 1.01,
                showFocusShadow: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: Row(
                    children: [
                      if (isBatchMode) ...[
                        Checkbox(
                          value: isSelected,
                          activeColor: theme.colorScheme.primary,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                          onChanged: onSelectionChanged,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: isActive ? theme.colorScheme.primary : theme.colorScheme.primary.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.extension_rounded,
                          size: 21,
                          color: isActive ? Colors.white : theme.colorScheme.primary,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    rule.title,
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 15,
                                      color: isActive ? theme.colorScheme.primary : null,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (isActive) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: theme.colorScheme.primary,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: const Text(
                                      '使用中',
                                      style: TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.bold),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 4),
                            Row(
                              children: [
                                InkWell(
                                  canRequestFocus: false,
                                  onTap: onChangeGroup,
                                  borderRadius: BorderRadius.circular(6),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: theme.colorScheme.primary.withOpacity(0.08),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(Icons.folder_outlined, size: 11, color: theme.colorScheme.primary),
                                        const SizedBox(width: 3),
                                        Text(
                                          groupLabel,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w600,
                                            color: theme.colorScheme.primary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: theme.colorScheme.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      rule.author.isNotEmpty ? rule.author : '官方内置',
                                      style: TextStyle(fontSize: 11, color: theme.hintColor),
                                      overflow: TextOverflow.ellipsis,
                                      maxLines: 1,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text('v${rule.version}', style: TextStyle(fontSize: 11, color: theme.hintColor)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            if (!isBatchMode) ...[
              const SizedBox(width: 4),
              if (onEdit != null)
                _RuleCardActionButton(
                  tooltip: '编辑规则',
                  icon: Icon(Icons.edit_outlined, size: 18, color: theme.iconTheme.color),
                  onPressed: onEdit!,
                ),
              _RuleCardActionButton(
                tooltip: '调整分组',
                icon: Icon(Icons.drive_file_move_outlined, size: 19, color: theme.iconTheme.color),
                onPressed: onChangeGroup,
              ),
              _RuleCardActionButton(
                tooltip: '分享口令 / 导出 .hkzip 小程序包',
                icon: isCopying
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : Icon(Icons.ios_share_rounded, size: 18, color: theme.iconTheme.color),
                onPressed: isCopying ? null : onCopyShortCommand,
              ),
              _RuleCardActionButton(
                tooltip: '删除规则',
                icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 19),
                focusBorderColor: Colors.redAccent,
                onPressed: onDelete,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RuleCardActionButton extends StatelessWidget {
  final String tooltip;
  final Widget icon;
  final VoidCallback? onPressed;
  final Color? focusBorderColor;

  const _RuleCardActionButton({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.focusBorderColor,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: TvFocusable(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(10),
        scaleMultiplier: 1.08,
        showFocusShadow: false,
        focusBorderColor: focusBorderColor,
        child: SizedBox(
          width: 36,
          height: 36,
          child: Center(child: icon),
        ),
      ),
    );
  }
}
