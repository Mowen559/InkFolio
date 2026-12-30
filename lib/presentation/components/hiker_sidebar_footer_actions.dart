import 'package:flutter/material.dart';
import '../../core/guide/feature_guide_anchor_registry.dart';
import 'hiker_sidebar_community_bar.dart';
import 'unified_import_sheet.dart';

/// 侧边栏底部固定操作区：主按钮「+ 导入」与紧凑辅助栏（帮助 / 设置 / 收起）。
class HikerSidebarFooterActions extends StatelessWidget {
  final bool compact;
  final bool iconOnly;
  final double availHeight;
  final bool isDark;
  final bool helpSelected;
  final VoidCallback onOpenImport;
  final VoidCallback onOpenHelp;
  final VoidCallback? onOpenSettings;
  final VoidCallback? onClose;

  const HikerSidebarFooterActions({
    super.key,
    required this.compact,
    required this.iconOnly,
    required this.availHeight,
    required this.isDark,
    required this.helpSelected,
    required this.onOpenImport,
    required this.onOpenHelp,
    this.onOpenSettings,
    this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final compactHeight = availHeight < 360;
    final hPad = iconOnly ? 4.0 : (compact ? 6.0 : 10.0);

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (availHeight >= 265)
          HikerSidebarCommunityBar(
            compact: compact,
            iconOnly: iconOnly,
            isDark: isDark,
          ),
        if (availHeight >= 220)
          UnifiedImportSidebarButton(
            compact: compact,
            iconOnly: iconOnly,
            compactHeight: compactHeight,
            onTap: onOpenImport,
          ),
        if (availHeight >= 150) ...[
          Container(
            height: 1,
            margin: EdgeInsets.symmetric(
              horizontal: iconOnly ? 6 : (compact ? 8 : 12),
            ),
            color: isDark
                ? Colors.white.withOpacity(0.06)
                : Colors.black.withOpacity(0.05),
          ),
          Padding(
            padding: EdgeInsets.fromLTRB(
              hPad,
              compactHeight ? 4 : 6,
              hPad,
              compactHeight ? 4 : 8,
            ),
            child: iconOnly
                ? _buildVerticalButtons(theme)
                : _buildHorizontalButtons(theme, compactHeight),
          ),
        ],
      ],
    );
  }

  Widget _buildVerticalButtons(ThemeData theme) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FeatureGuideAnchor(
          anchorId: FeatureGuideAnchors.sidebarNavGuide,
          child: _FooterActionTile(
            buttonKey: const ValueKey('sidebar_nav_guide'),
            icon: Icons.help_outline_rounded,
            label: '帮助',
            showLabel: false,
            selected: helpSelected,
            isDark: isDark,
            theme: theme,
            onTap: onOpenHelp,
          ),
        ),
        if (onOpenSettings != null) ...[
          const SizedBox(height: 4),
          FeatureGuideAnchor(
            anchorId: FeatureGuideAnchors.sidebarNavSettings,
            child: _FooterActionTile(
              buttonKey: const ValueKey('sidebar_nav_settings'),
              icon: Icons.settings_outlined,
              label: '设置',
              showLabel: false,
              selected: false,
              isDark: isDark,
              theme: theme,
              onTap: onOpenSettings!,
            ),
          ),
        ],
        if (onClose != null) ...[
          const SizedBox(height: 4),
          _FooterActionTile(
            buttonKey: const ValueKey('sidebar_close_btn'),
            icon: Icons.keyboard_double_arrow_left_rounded,
            label: '收起',
            showLabel: false,
            selected: false,
            isDark: isDark,
            theme: theme,
            onTap: onClose!,
          ),
        ],
      ],
    );
  }

  Widget _buildHorizontalButtons(ThemeData theme, bool compactHeight) {
    final showLabel = !compactHeight;
    return Row(
      children: [
        Expanded(
          child: FeatureGuideAnchor(
            anchorId: FeatureGuideAnchors.sidebarNavGuide,
            child: _FooterActionTile(
              buttonKey: const ValueKey('sidebar_nav_guide'),
              icon: Icons.help_outline_rounded,
              label: '帮助',
              showLabel: showLabel,
              selected: helpSelected,
              isDark: isDark,
              theme: theme,
              onTap: onOpenHelp,
            ),
          ),
        ),
        if (onOpenSettings != null) ...[
          const SizedBox(width: 4),
          Expanded(
            child: FeatureGuideAnchor(
              anchorId: FeatureGuideAnchors.sidebarNavSettings,
              child: _FooterActionTile(
                buttonKey: const ValueKey('sidebar_nav_settings'),
                icon: Icons.settings_outlined,
                label: '设置',
                showLabel: showLabel,
                selected: false,
                isDark: isDark,
                theme: theme,
                onTap: onOpenSettings!,
              ),
            ),
          ),
        ],
        if (onClose != null) ...[
          const SizedBox(width: 4),
          Expanded(
            child: _FooterActionTile(
              buttonKey: const ValueKey('sidebar_close_btn'),
              icon: Icons.keyboard_double_arrow_left_rounded,
              label: '收起',
              showLabel: showLabel,
              selected: false,
              isDark: isDark,
              theme: theme,
              onTap: onClose!,
            ),
          ),
        ],
      ],
    );
  }
}

class _FooterActionTile extends StatelessWidget {
  final Key buttonKey;
  final IconData icon;
  final String label;
  final bool showLabel;
  final bool selected;
  final bool isDark;
  final ThemeData theme;
  final VoidCallback onTap;

  const _FooterActionTile({
    required this.buttonKey,
    required this.icon,
    required this.label,
    required this.showLabel,
    required this.selected,
    required this.isDark,
    required this.theme,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = theme.colorScheme;
    final fg = selected ? colors.primary : theme.hintColor;
    final bg = selected
        ? colors.primaryContainer.withOpacity(isDark ? 0.44 : 0.80)
        : colors.surfaceContainerHighest.withOpacity(isDark ? 0.30 : 0.48);

    return Tooltip(
      message: label,
      child: InkWell(
        key: buttonKey,
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          constraints: BoxConstraints(minHeight: showLabel ? 46 : 30),
          padding: EdgeInsets.symmetric(
            horizontal: showLabel ? 4 : 0,
            vertical: showLabel ? 4 : 0,
          ),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
          ),
          child: showLabel
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 15, color: fg),
                    const SizedBox(height: 1),
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                        color: fg,
                      ),
                    ),
                  ],
                )
              : Icon(icon, size: 16, color: fg),
        ),
      ),
    );
  }
}
