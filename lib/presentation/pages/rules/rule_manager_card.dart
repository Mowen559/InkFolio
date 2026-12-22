import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import '../../../domain/models/rule.dart';
import '../../../core/rules/secret_space_service.dart';
import '../../components/hiker_rule_avatar.dart';
import '../../components/tv_focusable_card.dart';
import 'hiker_java_settings.dart';
export 'rule_batch_views.dart' show RuleEmptyStateView, RuleGroupFilterBar;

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

  ({IconData icon, Color tint}) _resolveVisualStyle(ColorScheme cs, String groupLabel) {
    final g = '${rule.type} $groupLabel ${rule.title}'.toLowerCase();
    if (rule.isDeepApp) return (icon: Icons.auto_awesome_rounded, tint: cs.primary);
    if (g.contains('影视') || g.contains('电影') || g.contains('哔哩') || g.contains('视频')) {
      return (icon: Icons.play_circle_outline_rounded, tint: cs.primary);
    }
    if (g.contains('音乐') || g.contains('听歌')) return (icon: Icons.music_note_rounded, tint: cs.tertiary);
    if (g.contains('听书') || g.contains('有声')) return (icon: Icons.headphones_rounded, tint: cs.tertiary);
    if (g.contains('小说') || g.contains('阅读')) return (icon: Icons.menu_book_rounded, tint: cs.secondary);
    if (g.contains('漫画')) return (icon: Icons.collections_bookmark_outlined, tint: cs.secondary);
    if (g.contains('工具') || g.contains('网盘') || g.contains('开发')) {
      return (icon: Icons.handyman_outlined, tint: cs.primary);
    }
    return (icon: Icons.extension_outlined, tint: cs.primary);
  }

  void _showCompactActionsSheet(BuildContext context, String groupLabel) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isTv = DeviceProfile.isTv(context);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => SafeArea(
        child: Container(
          decoration: BoxDecoration(
            color: cs.surface,
            borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          ),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: theme.dividerColor.withOpacity(0.35),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
                child: Text(
                  rule.title,
                  style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              if (!isTv && onEdit != null)
                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  leading: const Icon(Icons.edit_outlined, size: 20),
                  title: const Text('编辑规则'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    onEdit!();
                  },
                ),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: const Icon(Icons.drive_file_move_outlined, size: 20),
                title: Text('调整分组（当前：$groupLabel）'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onChangeGroup();
                },
              ),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: const Icon(Icons.memory_rounded, size: 20),
                title: const Text('执行引擎（Rhino / QuickJS）'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  showRuleEngineOverrideSheet(context, rule);
                },
              ),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: const Icon(Icons.lock_outline_rounded, size: 20),
                title: Text(SecretSpaceService.instance.isRuleSecret(rule) ? '移出秘密空间' : '移入秘密空间'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final next = !SecretSpaceService.instance.isRuleSecret(rule);
                  await SecretSpaceService.instance.markRuleSecret(rule.title, next);
                },
              ),
              if (!isTv)
                ListTile(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  leading: const Icon(Icons.ios_share_rounded, size: 20),
                  title: const Text('分享口令 / 导出 .hkzip 小程序包'),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    if (!isCopying) onCopyShortCommand();
                  },
                ),
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                leading: const Icon(Icons.delete_outline_rounded, size: 20, color: Colors.redAccent),
                title: const Text('删除规则', style: TextStyle(color: Colors.redAccent)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  onDelete();
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final groupLabel = (rule.group != null && rule.group!.trim().isNotEmpty) ? rule.group!.trim() : '默认';
    final highlightBorder = (isBatchMode && isSelected) || isActive;
    final isTv = DeviceProfile.isTv(context);
    final visual = _resolveVisualStyle(cs, groupLabel);
    final authorText = rule.author.trim().isNotEmpty ? rule.author.trim() : '官方内置';
    final metaLine = rule.version.trim().isNotEmpty ? '$authorText · v${rule.version}' : authorText;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompactMobile = !isTv && (constraints.maxWidth < 340 || MediaQuery.sizeOf(context).width < 600);
        final isUltraNarrow = !isTv && constraints.maxWidth < 230;
        final avatarSize = isUltraNarrow ? 32.0 : 42.0;

        return Container(
          decoration: BoxDecoration(
            color: (isBatchMode && isSelected)
                ? cs.primary.withOpacity(0.11)
                : (isActive ? cs.primary.withOpacity(0.06) : cs.surfaceContainerLowest),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: highlightBorder ? cs.primary.withOpacity(0.65) : cs.outlineVariant.withOpacity(0.32),
              width: highlightBorder ? 1.2 : 0.75,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(theme.brightness == Brightness.dark ? 0.16 : 0.035),
                blurRadius: 10,
                offset: const Offset(0, 2.5),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: isUltraNarrow ? 6 : 10, vertical: 8),
            child: Row(
              children: [
                Expanded(
                  child: TvFocusable(
                    onTap: onSelect,
                    onLongPress: onLongPress,
                    borderRadius: BorderRadius.circular(12),
                    scaleMultiplier: 1.005,
                    showFocusShadow: false,
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: isUltraNarrow ? 2 : 4, vertical: 4),
                      child: Row(
                        children: [
                          if (isBatchMode) ...[
                            Checkbox(
                              value: isSelected,
                              activeColor: cs.primary,
                              visualDensity: VisualDensity.compact,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
                              onChanged: onSelectionChanged,
                            ),
                            const SizedBox(width: 4),
                          ],
                          HikerRuleAvatar(
                            rule: rule,
                            size: avatarSize,
                            borderRadius: isUltraNarrow ? 9 : 12,
                            fallback: Container(
                              width: avatarSize,
                              height: avatarSize,
                              decoration: BoxDecoration(
                                color: isActive ? cs.primary : visual.tint.withOpacity(0.11),
                                borderRadius: BorderRadius.circular(isUltraNarrow ? 9 : 12),
                              ),
                              child: Icon(
                                visual.icon,
                                size: isUltraNarrow ? 17 : 21,
                                color: isActive ? cs.onPrimary : visual.tint,
                              ),
                            ),
                          ),
                          SizedBox(width: isUltraNarrow ? 8 : 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    rule.title,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 14.5,
                                      color: isActive ? cs.primary : cs.onSurface,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                if (isActive) ...[
                                  const SizedBox(width: 6),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: cs.primary.withOpacity(0.14),
                                      borderRadius: BorderRadius.circular(999),
                                      border: Border.all(color: cs.primary.withOpacity(0.3), width: 0.7),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Container(
                                          width: 5,
                                          height: 5,
                                          decoration: BoxDecoration(color: cs.primary, shape: BoxShape.circle),
                                        ),
                                        const SizedBox(width: 4),
                                        Text(
                                          '使用中',
                                          style: TextStyle(
                                            fontSize: 10,
                                            color: cs.primary,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 5),
                            Row(
                              children: [
                                Flexible(
                                  child: InkWell(
                                    canRequestFocus: false,
                                    onTap: onChangeGroup,
                                    borderRadius: BorderRadius.circular(6),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                      decoration: BoxDecoration(
                                        color: visual.tint.withOpacity(0.1),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Text(
                                        groupLabel,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: visual.tint,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    metaLine,
                                    style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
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
              if (isCompactMobile)
                _RuleCardActionButton(
                  tooltip: '更多操作',
                  icon: isCopying
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(Icons.more_vert_rounded, size: 20, color: theme.hintColor),
                  onPressed: () => _showCompactActionsSheet(context, groupLabel),
                )
              else ...[
                if (!isTv && onEdit != null)
                  _RuleCardActionButton(
                    tooltip: '编辑规则',
                    icon: Icon(Icons.edit_outlined, size: 17.5, color: theme.hintColor),
                    onPressed: onEdit!,
                  ),
                  _RuleCardActionButton(
                    tooltip: '切换执行引擎（Rhino / QuickJS）',
                    icon: Icon(Icons.memory_rounded, size: 17.5, color: theme.hintColor),
                    onPressed: () => showRuleEngineOverrideSheet(context, rule),
                  ),
                _RuleCardActionButton(
                  tooltip: '调整分组',
                  icon: Icon(Icons.drive_file_move_outlined, size: 18, color: theme.hintColor),
                  onPressed: onChangeGroup,
                ),
                if (!isTv)
                  _RuleCardActionButton(
                    tooltip: '分享口令 / 导出 .hkzip 小程序包',
                    icon: isCopying
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : Icon(Icons.ios_share_rounded, size: 17.5, color: theme.hintColor),
                    onPressed: isCopying ? null : onCopyShortCommand,
                  ),
                _RuleCardActionButton(
                    tooltip: '删除规则',
                    icon: const Icon(Icons.delete_outline_rounded, color: Colors.redAccent, size: 18),
                    focusBorderColor: Colors.redAccent,
                    onPressed: onDelete,
                  ),
                ],
              ],
            ],
          ),
        ),
      );
      },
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
