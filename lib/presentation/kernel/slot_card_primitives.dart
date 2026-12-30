import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/kernel/contribution_models.dart';
import '../../core/kernel/contribution_registry.dart';
import '../../core/kernel/slot_mount_models.dart';
import 'slot_appearance_dialog.dart';
import 'slot_icon_view.dart';
import 'slot_live_preview_dialog.dart';
import 'slot_management_dialogs.dart';
import 'slot_remount_dialog.dart';

/// 共享的插槽卡片元数据模型
class SlotCardMeta {
  final ContributedSlotDescriptor desc;
  final SlotCarrier carrier;
  final bool canRemove;
  final bool canReorder;
  final String displayTitle;
  final String activeBadgeText;
  final String sourceLabel;
  final String subtitleText;
  final String? shortcut;
  final String? effectiveIcon;
  final bool showPresentationBadge;

  const SlotCardMeta({
    required this.desc,
    required this.carrier,
    required this.canRemove,
    required this.canReorder,
    required this.displayTitle,
    required this.activeBadgeText,
    required this.sourceLabel,
    required this.subtitleText,
    required this.shortcut,
    required this.effectiveIcon,
    required this.showPresentationBadge,
  });

  factory SlotCardMeta.from({
    required String slotName,
    required List<ContributedSlotDescriptor> items,
    required int index,
    required bool isExclusive,
    required bool showDevDetails,
  }) {
    final desc = items[index];
    final ext = ContributionRegistry.instance.extensions;
    final rawLabel = desc.label.isNotEmpty ? desc.label : desc.providerId;
    final hasTemplateLabel = rawLabel.contains(r'${');
    final friendlySubtitle = switch (desc.source) {
      'user' => '已手动添加',
      'bundle' => '独立扩展包',
      _ => '规则自带',
    };
    final subtitleText = showDevDetails
        ? [
            '来源：${desc.providerId}',
            if (hasTemplateLabel) '模板：$rawLabel',
            if (desc.when != null && desc.when!.trim().isNotEmpty) '条件：${desc.when}',
          ].join(' · ')
        : [
            friendlySubtitle,
            if (desc.when != null && desc.when!.contains('video')) '仅视频',
            if (desc.when != null && desc.when!.contains('audio')) '仅音频',
          ].join(' · ');

    return SlotCardMeta(
      desc: desc,
      carrier: SlotCarrier.fromKey(desc.carrier),
      canRemove: desc.source != 'author',
      canReorder: !isExclusive && items.length > 1,
      displayTitle: hasTemplateLabel ? '动态标题项' : rawLabel,
      activeBadgeText: slotName == 'home.surface' ? '当前主页' : '当前背景',
      sourceLabel: switch (desc.source) {
        'user' => '用户挂载',
        'bundle' => '前端包',
        _ => '规则声明',
      },
      subtitleText: subtitleText,
      shortcut: ext.effectiveShortcutOf(desc.uniqueKey, authorDefault: desc.shortcut),
      effectiveIcon: ext.effectiveIconOf(desc),
      showPresentationBadge:
          slotName == 'player.sidePanel' || slotName.startsWith('player.bottomBar.'),
    );
  }
}

/// 苹果风毛玻璃悬停容器（纯半透层次 + 内高光描边 + 漫射阴影 + 启用态角光）
class FrostedSlotCardShell extends StatefulWidget {
  final bool enabled;
  final VoidCallback? onTap;
  final Widget Function(BuildContext context, bool hovered) builder;

  const FrostedSlotCardShell({
    super.key,
    required this.enabled,
    this.onTap,
    required this.builder,
  });

  @override
  State<FrostedSlotCardShell> createState() => _FrostedSlotCardShellState();
}

class _FrostedSlotCardShellState extends State<FrostedSlotCardShell> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final baseSurface = isDark
        ? cs.surfaceContainer.withOpacity(_hovered ? 0.80 : 0.66)
        : Colors.white.withOpacity(_hovered ? 0.88 : 0.72);
    final borderColor = widget.enabled
        ? cs.primary.withOpacity(_hovered ? 0.55 : 0.36)
        : (isDark
            ? Colors.white.withOpacity(_hovered ? 0.16 : 0.08)
            : Colors.white.withOpacity(_hovered ? 0.95 : 0.78));

    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        transform: Matrix4.translationValues(0, _hovered ? -2.5 : 0, 0),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          color: baseSurface,
          gradient: widget.enabled
              ? RadialGradient(
                  center: const Alignment(-0.85, -0.9),
                  radius: 1.35,
                  colors: [
                    cs.primary.withOpacity(isDark ? 0.16 : 0.09),
                    baseSurface,
                  ],
                )
              : null,
          border: Border.all(color: borderColor, width: widget.enabled ? 1.2 : 1),
          boxShadow: [
            BoxShadow(
              color: (widget.enabled ? cs.primary : Colors.black)
                  .withOpacity(isDark ? (_hovered ? 0.24 : 0.14) : (_hovered ? 0.10 : 0.045)),
              blurRadius: _hovered ? 22 : 14,
              offset: Offset(0, _hovered ? 8 : 4),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: widget.onTap,
            child: widget.builder(context, _hovered),
          ),
        ),
      ),
    );
  }
}

class SlotSquircleIconBadge extends StatelessWidget {
  final String? icon;
  final bool enabled;
  final double size;

  const SlotSquircleIconBadge({
    super.key,
    required this.icon,
    required this.enabled,
    required this.size,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final theme = Theme.of(context);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: enabled
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [cs.primaryContainer, cs.primary.withOpacity(0.22)],
              )
            : null,
        color: enabled ? null : cs.surfaceContainerHighest.withOpacity(0.75),
        borderRadius: BorderRadius.circular(size * 0.30),
        boxShadow: enabled
            ? [BoxShadow(color: cs.primary.withOpacity(0.16), blurRadius: 8, offset: const Offset(0, 3))]
            : null,
      ),
      alignment: Alignment.center,
      child: SlotIconView(
        icon: icon,
        size: size * 0.48,
        color: enabled ? cs.primary : theme.hintColor,
      ),
    );
  }
}

class SlotCardFooter extends StatelessWidget {
  final String slotName;
  final List<ContributedSlotDescriptor> items;
  final int index;
  final SlotCardMeta meta;
  final bool showDevDetails;
  final bool hovered;

  const SlotCardFooter({
    super.key,
    required this.slotName,
    required this.items,
    required this.index,
    required this.meta,
    required this.showDevDetails,
    required this.hovered,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final showOverflow = meta.canReorder || showDevDetails;
    final canPreview = !slotName.startsWith('media.pipeline.');
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Divider(height: 1, color: cs.outlineVariant.withOpacity(0.28)),
        AnimatedOpacity(
          duration: const Duration(milliseconds: 160),
          opacity: hovered ? 1.0 : 0.80,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Row(
              children: [
                if (canPreview)
                  TextButton.icon(
                    key: ValueKey('slot_preview_btn_${meta.desc.uniqueKey}'),
                    icon: const Icon(Icons.visibility_outlined, size: 14),
                    label: const Text('预览', style: TextStyle(fontSize: 11.5)),
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
                    ),
                    onPressed: () => SlotLivePreviewDialog.show(context, meta.desc),
                  ),
                TextButton.icon(
                  key: ValueKey('slot_customize_btn_${meta.desc.uniqueKey}'),
                  icon: const Icon(Icons.palette_outlined, size: 14),
                  label: const Text('外观', style: TextStyle(fontSize: 11.5)),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 6),
                  ),
                  onPressed: () => showSlotAppearanceDialog(context, meta.desc),
                ),
                const Spacer(),
                if (meta.carrier == SlotCarrier.webBundle)
                  IconButton(
                    key: ValueKey('slot_bundle_perms_${meta.desc.providerId}'),
                    icon: const Icon(Icons.admin_panel_settings_outlined, size: 16),
                    tooltip: '权限管理',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => showWebBundlePermissionsDialog(context, meta.desc),
                  ),
                if (meta.canRemove) ...[
                  IconButton(
                    key: ValueKey('slot_remount_btn_${meta.desc.uniqueKey}'),
                    icon: const Icon(Icons.drive_file_move_outlined, size: 16),
                    tooltip: '调整挂载位置 / 样式',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => showRemountSlotDialog(context, meta.desc),
                  ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 16),
                    tooltip: '移除挂载',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => UserSlotMountStore.instance.removeMount(meta.desc.uniqueKey),
                  ),
                ],
                if (showOverflow)
                  PopupMenuButton<String>(
                    tooltip: '排序与更多',
                    icon: const Icon(Icons.more_horiz_rounded, size: 16),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
                    onSelected: (val) async {
                      if (val == 'up') {
                        await UserSlotMountStore.instance.moveSlotItem(slotName, items, index, index - 1);
                      } else if (val == 'down') {
                        await UserSlotMountStore.instance.moveSlotItem(slotName, items, index, index + 1);
                      } else if (val == 'copy_id') {
                        await Clipboard.setData(ClipboardData(text: meta.desc.providerId));
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('已复制来源 ID：${meta.desc.providerId}')),
                          );
                        }
                      }
                    },
                    itemBuilder: (_) => [
                      if (meta.canReorder) ...[
                        PopupMenuItem(value: 'up', enabled: index > 0, child: const Text('向前移')),
                        PopupMenuItem(value: 'down', enabled: index < items.length - 1, child: const Text('向后移')),
                      ],
                      const PopupMenuItem(value: 'copy_id', child: Text('复制来源 ID')),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class SlotStatusDotChip extends StatelessWidget {
  final String text;
  final Color color;
  final bool frostedBg;

  const SlotStatusDotChip(
    this.text,
    this.color, {
    super.key,
    this.frostedBg = false,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(
          color: frostedBg ? Colors.white.withOpacity(0.75) : color.withOpacity(0.12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 5.5,
              height: 5.5,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 4),
            Text(
              text,
              style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color),
            ),
          ],
        ),
      );
}

class SlotMiniTag extends StatelessWidget {
  final String text;
  final Color bg;
  final Color? fg;

  const SlotMiniTag(this.text, this.bg, {super.key, this.fg});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
        child: Text(
          text,
          style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: fg),
        ),
      );
}
