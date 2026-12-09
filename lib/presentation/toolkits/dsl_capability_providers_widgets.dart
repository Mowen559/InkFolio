import 'package:flutter/material.dart';
import '../../core/toolkits/dsl_capability_install_helper.dart';
import '../components/tv_focusable_card.dart';

/// 第一部分：当前宿主小程序自身对外提供能力的单条展示卡
class CapabilityExportTile extends StatelessWidget {
  final ExportedCapabilityItem item;
  final bool allowToggle;
  final bool busy;
  final ValueChanged<bool> onToggle;

  const CapabilityExportTile({
    super.key,
    required this.item,
    required this.allowToggle,
    required this.busy,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = item.enabled ? const Color(0xFF10B981) : theme.hintColor;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 30,
            height: 30,
            decoration: BoxDecoration(color: accent.withOpacity(0.14), shape: BoxShape.circle),
            alignment: Alignment.center,
            child: Icon(Icons.upload_rounded, size: 16, color: accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface),
                ),
                Text(
                  '${item.role} · 导出管道 ${item.pipeline}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                ),
              ],
            ),
          ),
          if (allowToggle)
            Transform.scale(
              scale: 0.82,
              child: Switch.adaptive(value: item.enabled, onChanged: busy ? null : onToggle),
            ),
        ],
      ),
    );
  }
}

/// 第二部分：外部依赖 DSL 小程序/插件的单卡（按独立插件划分）
class CapabilityPluginCard extends StatelessWidget {
  final DependencyPluginItem plugin;
  final bool allowToggle;
  final bool allowQuickInstall;
  final bool busy;
  final VoidCallback onInstall;
  final VoidCallback onOpen;
  final ValueChanged<bool> onToggle;

  const CapabilityPluginCard({
    super.key,
    required this.plugin,
    required this.allowToggle,
    required this.allowQuickInstall,
    required this.busy,
    required this.onInstall,
    required this.onOpen,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final req = plugin.requirement;
    final active = plugin.isActiveForHost;
    final statusColor = active
        ? const Color(0xFF10B981)
        : (plugin.installed ? theme.hintColor : (req.required ? const Color(0xFFF59E0B) : theme.colorScheme.primary));
    final statusText = active ? '已启用' : (plugin.installed ? '已停用' : '未安装');

    return TvFocusable(
      scaleMultiplier: 1.0,
      borderRadius: BorderRadius.circular(12),
      showFocusBorder: true,
      focusBorderColor: theme.colorScheme.primary,
      onTap: plugin.installed ? onOpen : (allowQuickInstall && !busy ? onInstall : null),
      builder: (_, focused) => Container(
        color: focused ? theme.dividerColor.withOpacity(0.35) : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(color: statusColor.withOpacity(0.14), borderRadius: BorderRadius.circular(10)),
              alignment: Alignment.center,
              child: Icon(
                active ? Icons.extension_rounded : (plugin.installed ? Icons.extension_off_rounded : Icons.download_rounded),
                size: 18,
                color: statusColor,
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
                          plugin.displayTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface),
                        ),
                      ),
                      const SizedBox(width: 8),
                      CapabilityStatusBadge(text: statusText, color: statusColor),
                      if (plugin.installed && plugin.packageVersion.isNotEmpty) ...[
                        const SizedBox(width: 6),
                        Text('v${plugin.packageVersion}', style: TextStyle(fontSize: 11, color: theme.hintColor)),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    req.description.isNotEmpty ? req.description : plugin.resolvedAppId,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: theme.hintColor),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    [
                      if (plugin.resolvedAppId.isNotEmpty) plugin.resolvedAppId,
                      if (plugin.rolesProvided.isNotEmpty) plugin.rolesProvided.join(' · '),
                    ].join('  |  '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11, color: theme.hintColor.withOpacity(0.8)),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (plugin.installed) ...[
              if (allowToggle)
                ExcludeFocus(
                  child: Transform.scale(
                    scale: 0.82,
                    child: Switch.adaptive(value: plugin.isActiveForHost, onChanged: busy ? null : onToggle),
                  ),
                ),
              Icon(Icons.chevron_right_rounded, size: 18, color: theme.hintColor),
            ] else if (allowQuickInstall)
              ExcludeFocus(
                child: CapabilityActionChip(
                  icon: Icons.bolt_rounded,
                  label: busy ? '安装中...' : '立即安装',
                  primary: true,
                  onTap: busy ? null : onInstall,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class CapabilityStatusBadge extends StatelessWidget {
  final String text;
  final Color color;

  const CapabilityStatusBadge({super.key, required this.text, required this.color});

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: color.withOpacity(0.14), borderRadius: BorderRadius.circular(999)),
        child: Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
      );
}

class CapabilityActionChip extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool primary;
  final VoidCallback? onTap;

  const CapabilityActionChip({
    super.key,
    required this.icon,
    required this.label,
    this.primary = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    return TvFocusable(
      scaleMultiplier: 1.03,
      borderRadius: BorderRadius.circular(999),
      showFocusBorder: true,
      focusBorderColor: accent,
      onTap: onTap,
      builder: (_, focused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: primary
              ? accent
              : (focused ? theme.dividerColor.withOpacity(0.55) : theme.cardColor.withOpacity(0.85)),
          border: primary ? null : Border.all(color: focused ? accent : theme.dividerColor.withOpacity(0.8), width: focused ? 1.2 : 0.8),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 14, color: primary ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface),
            const SizedBox(width: 5),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: primary ? theme.colorScheme.onPrimary : theme.colorScheme.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
