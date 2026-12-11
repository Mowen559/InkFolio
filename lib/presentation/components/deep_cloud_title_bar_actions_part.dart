part of 'deep_cloud_title_bar.dart';

extension _DeepCloudTitleBarActionsPart on _DeepCloudTitleBarState {
  /// 构建 PC / TV 统一顶栏全局导航胶囊组（主页 / 收藏 / 设置；隐藏搜索栏时包含搜索）
  Widget _buildTopNavGroup(BuildContext context, bool isTv, bool isCompact, bool onHero) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final visibleItems = widget.navItems
        .where((item) => !(widget.showSearch && item.label == '搜索'))
        .toList();
    if (visibleItems.isEmpty) return const SizedBox.shrink();

    return Container(
      height: isTv ? 38 : 32,
      padding: const EdgeInsets.all(2.5),
      decoration: BoxDecoration(
        color: onHero
            ? Colors.black.withOpacity(0.32)
            : (isDark
                ? Colors.white.withOpacity(0.07)
                : Colors.black.withOpacity(0.045)),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: onHero
              ? Colors.white.withOpacity(0.18)
              : (isDark
                  ? Colors.white.withOpacity(0.10)
                  : Colors.black.withOpacity(0.06)),
          width: 0.8,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: visibleItems.map((item) {
          final selected = item.index == widget.selectedNavIndex;
          final fgColor = onHero
              ? (selected ? Colors.white : Colors.white.withOpacity(0.78))
              : (selected
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant);

          final pill = AnimatedContainer(
            duration: const Duration(milliseconds: 180),
            padding: EdgeInsets.symmetric(
              horizontal: isTv ? 14 : (isCompact ? 8 : 11),
              vertical: isTv ? 5 : 3,
            ),
            decoration: BoxDecoration(
              color: selected
                  ? (onHero
                      ? Colors.white.withOpacity(0.22)
                      : theme.colorScheme.primary.withOpacity(0.13))
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  selected ? item.selectedIcon : item.icon,
                  size: isTv ? 17 : 15,
                  color: fgColor,
                ),
                if (!isCompact) ...[
                  SizedBox(width: isTv ? 6 : 4),
                  Text(
                    item.label,
                    style: TextStyle(
                      fontSize: isTv ? 13 : 12,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: fgColor,
                    ),
                  ),
                ],
              ],
            ),
          );

          void handleTap() => widget.onNavSelected?.call(item.index);
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1),
            child: TvFocusable(
              onTap: handleTap,
              borderRadius: BorderRadius.circular(16),
              scaleMultiplier: isTv ? 1.06 : 1.02,
              showFocusBorder: true,
              child: pill,
            ),
          );
        }).toList(),
      ),
    );
  }

  /// 构建右侧通用功能按钮组 (刷新、历史、账号)
  Widget _buildActionButtons(BuildContext context, bool isTv, bool isCompact, [bool isWindows = false, bool onHero = false]) {
    final showExtraButtons = !isCompact || !isWindows;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TitleBarMediaActions(isTv: isTv, onHero: onHero),
        _buildIconButton(
          context: context,
          icon: Icons.refresh_rounded,
          tooltip: '刷新',
          isTv: isTv,
          onHero: onHero,
          onTap: widget.onRefresh ?? () {},
        ),
        if (showExtraButtons && !isCompact)
          _buildIconButton(
            context: context,
            icon: Icons.history_rounded,
            tooltip: '历史与足迹',
            isTv: isTv,
            onHero: onHero,
            onTap: widget.onHistoryTap ?? () {
              Navigator.of(context).pushNamed('/favorites');
            },
          ),
        if (showExtraButtons)
          _buildIconButton(
            context: context,
            icon: Icons.account_circle_outlined,
            tooltip: '云端同步与账号',
            isTv: isTv,
            onHero: onHero,
            onTap: widget.onAccountTap ?? () {
              Navigator.of(context).pushNamed('/sync');
            },
          ),
      ],
    );
  }

  /// 构建单项交互小图标
  Widget _buildIconButton({
    required BuildContext context,
    required IconData icon,
    required String tooltip,
    required bool isTv,
    required VoidCallback onTap,
    bool onHero = false,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconColor = onHero
        ? Colors.white.withOpacity(0.95)
        : (isDark
            ? Colors.white.withOpacity(0.85)
            : const Color(0xFF334155));

    final btn = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Tooltip(
        message: tooltip,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Icon(
            icon,
            size: 16,
            color: iconColor,
          ),
        ),
      ),
    );

    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      scaleMultiplier: isTv ? 1.15 : 1.05,
      showFocusBorder: isTv,
      child: btn,
    );
  }

  /// 构建 Windows 专属无边框窗口控制按钮组 (置顶小窗、最小化、最大化/还原、关闭)
  Widget _buildWindowsControlButtons(BuildContext context, bool isCompact, [bool onHero = false]) {
    return DesktopWindowControls(
      lightForeground: onHero,
      compact: isCompact,
    );
  }
}
