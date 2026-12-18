import 'package:flutter/material.dart';
import '../../core/device/device_profile.dart';
import 'tv_focusable_card.dart';

/// Compact labeled destinations for the Hiker minus-one sidebar.
class HikerSidebarQuickActions extends StatelessWidget {
  final VoidCallback onOpenRuleManager;
  final VoidCallback onOpenHistory;
  final VoidCallback onOpenSettings;
  final VoidCallback onOpenDownloads;
  final List<FocusNode>? focusNodes;

  const HikerSidebarQuickActions({
    super.key,
    required this.onOpenRuleManager,
    required this.onOpenHistory,
    required this.onOpenSettings,
    required this.onOpenDownloads,
    this.focusNodes,
  });

  @override
  Widget build(BuildContext context) {
    final actions =
        <({String label, IconData icon, VoidCallback onTap, bool primary})>[
      (
        label: '小程序管理',
        icon: Icons.dashboard_customize_outlined,
        onTap: onOpenRuleManager,
        primary: true
      ),
      (
        label: '最近浏览',
        icon: Icons.history_rounded,
        onTap: onOpenHistory,
        primary: false
      ),
      (
        label: '系统设置',
        icon: Icons.settings_outlined,
        onTap: onOpenSettings,
        primary: false
      ),
      (
        label: '离线缓存',
        icon: Icons.download_for_offline_outlined,
        onTap: onOpenDownloads,
        primary: false
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < actions.length; index++) ...[
          if (index > 0) SizedBox(height: DeviceProfile.isTv(context) ? 8 : 6),
          _buildAction(
            context,
            actions[index],
            focusNode: focusNodes != null && index < focusNodes!.length
                ? focusNodes![index]
                : null,
          ),
        ],
      ],
    );
  }

  Widget _buildAction(
    BuildContext context,
    ({String label, IconData icon, VoidCallback onTap, bool primary}) action, {
    FocusNode? focusNode,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isTv = DeviceProfile.isTv(context);

    return TvFocusable(
      onTap: action.onTap,
      focusNode: focusNode,
      borderRadius: BorderRadius.circular(9),
      scaleMultiplier: isTv ? 1.05 : 1.02,
      builder: (context, focused) {
        final background = action.primary
            ? colors.primaryContainer.withOpacity(
                isTv ? (focused ? 0.98 : 0.86) : (focused ? 0.9 : 0.58))
            : colors.surfaceContainerHighest.withOpacity(
                isTv ? (focused ? 0.98 : 0.84) : (focused ? 0.85 : 0.4));
        return Semantics(
          button: true,
          label: action.label,
          child: Container(
            height: isTv ? 50 : 36,
            padding: EdgeInsets.symmetric(horizontal: isTv ? 14 : 8),
            decoration: BoxDecoration(
              color: background,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: action.primary
                    ? colors.primary.withOpacity(0.2)
                    : colors.outlineVariant.withOpacity(0.5),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(action.icon,
                    size: isTv ? 21 : 16,
                    color: action.primary
                        ? colors.primary
                        : colors.onSurfaceVariant),
                SizedBox(width: isTv ? 10 : 6),
                Flexible(
                  child: Text(
                    action.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isTv ? 15 : 12,
                      fontWeight:
                          action.primary ? FontWeight.w600 : FontWeight.w500,
                      color: action.primary
                          ? colors.onPrimaryContainer
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
