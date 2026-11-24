import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../core/device/device_profile.dart';
import '../../core/window/window_service.dart';
import '../../core/audio/audio_service.dart';
import '../pages/audio_stage_page.dart';
import 'tv_focusable_card.dart';

/// 顶栏全局导航项（PC / TV 统一顶栏方案 A，替代左侧独立白柱）
class TitleBarNavItem {
  final int index;
  final IconData icon;
  final IconData selectedIcon;
  final String label;

  const TitleBarNavItem({
    required this.index,
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });
}

/// 流媒体电影级全端自适应沉浸顶栏 (DeepCloudTitleBar)
/// 参考动漫共和国与顶级现代客户端设计，并精密处理 Windows、Mac、手机端、TV 端多形态差异：
/// 1. Windows: 彻底去除原生白色粗糙标题栏，提供自定义沉浸式顶栏、中间胶囊搜索与右上角无边框窗口按钮；
/// 2. Mac: 左上角遵循苹果 HIG 预留交通灯间距，右侧绝不出现 Windows 的 — □ ✕ 按钮；
/// 3. 手机端: 适配状态栏刘海，绝不展示任何窗口控制按钮，呈现移动端沉浸触控设计；
/// 4. TV端: 适配大屏视距，绝不展示窗口控制按钮，所有交互元素全量支持遥控器焦点高亮。
class DeepCloudTitleBar extends StatefulWidget implements PreferredSizeWidget {
  final VoidCallback? onRefresh;
  final VoidCallback? onSearchTap;
  final VoidCallback? onHistoryTap;
  final VoidCallback? onAccountTap;
  final VoidCallback? onBrandTap;
  final VoidCallback? onMenuTap;
  final String? brandTooltip;
  final String? searchPlaceholder;
  final String? title;
  final VoidCallback? onBackTap;
  final bool showSearch;
  final bool showActions;
  final bool showMenuButton;
  /// 是否处于全通顶巨幕海报透明叠盖态
  final bool immersiveOverlay;
  /// 在通顶巨幕模式下，页面是否已向下滚动越过海报顶部安全区
  final bool isScrolledOverHero;
  /// 顶栏内嵌全局导航项（PC / TV 方案 A：主页 / 收藏 / 设置）
  final List<TitleBarNavItem> navItems;
  final int selectedNavIndex;
  final ValueChanged<int>? onNavSelected;

  const DeepCloudTitleBar({
    super.key,
    this.onRefresh,
    this.onSearchTap,
    this.onHistoryTap,
    this.onAccountTap,
    this.onBrandTap,
    this.onMenuTap,
    this.brandTooltip,
    this.searchPlaceholder,
    this.title,
    this.onBackTap,
    this.showSearch = true,
    this.showActions = false,
    this.showMenuButton = true,
    this.immersiveOverlay = false,
    this.isScrolledOverHero = false,
    this.navItems = const [],
    this.selectedNavIndex = 0,
    this.onNavSelected,
  });

  @override
  Size get preferredSize => const Size.fromHeight(44);

  @override
  State<DeepCloudTitleBar> createState() => _DeepCloudTitleBarState();
}

class _DeepCloudTitleBarState extends State<DeepCloudTitleBar> {
  bool _isMaximized = false;

  @override
  void initState() {
    super.initState();
    _checkMaximizedState();
  }

  void _checkMaximizedState() async {
    if (WindowService.isWindows) {
      final maximized = await WindowService.isMaximized();
      if (mounted) setState(() => _isMaximized = maximized);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isCompact = DeviceProfile.isCompact(context);
    final isTv = DeviceProfile.isTv(context);
    final isDesktop = DeviceProfile.isDesktop(context);

    // 工业级全端自适应铁律：窗口控制按钮组、窗口拖拽与双击最大化，仅在真正的 PC 桌面窗口形态下生效
    // 手机端 (Phone)、平板端 (Pad/Tablet) 与电视端 (TV) 绝对禁止展示任何 Windows 窗口控制按钮 (— □ ✕)
    final isWindowsDesktop = isDesktop && !kIsWeb && Platform.isWindows;
    final isMacDesktop = isDesktop && !kIsWeb && Platform.isMacOS;

    // 计算状态栏与各端高度
    final topPadding = MediaQuery.of(context).padding.top;
    final barHeight = isTv ? 56.0 : (isCompact ? 48.0 : 42.0);
    final isTransparentHero = widget.immersiveOverlay && !widget.isScrolledOverHero;

    final barContent = AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      height: barHeight + (isCompact && !isTv ? topPadding : 0),
      padding: EdgeInsets.only(
        top: (isCompact && !isTv) ? topPadding : 0,
      ),
      decoration: BoxDecoration(
        color: isTransparentHero
            ? Colors.transparent
            : theme.colorScheme.surface.withOpacity(0.85),
        border: Border(
          bottom: BorderSide(
            color: isTransparentHero
                ? Colors.transparent
                : theme.dividerColor.withOpacity(isDark ? 0.08 : 0.12),
            width: 0.8,
          ),
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (isWindowsDesktop)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => WindowService.startDragging(),
                onDoubleTap: () async {
                  final max = await WindowService.maximize();
                  if (mounted) setState(() => _isMaximized = max);
                },
              ),
            ),
          LayoutBuilder(
            builder: (context, constraints) {
              final double availableWidth = constraints.maxWidth;
              final bool isUltraNarrow = availableWidth < 220;

              return Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                    // 1. 左侧区域: Mac 桌面端交通灯避让间距 + 返回按钮 / 三条杠负一屏呼出按钮
                    if (isMacDesktop) const SizedBox(width: 76),
                    if (widget.onBackTap != null) ...[
                      Padding(
                        padding: EdgeInsets.only(left: isCompact ? 6 : 10),
                        child: _buildBackButton(context, isTv, isCompact, isTransparentHero),
                      ),
                      SizedBox(width: isCompact ? 2 : 4),
                    ] else if (widget.showMenuButton) ...[
                      Padding(
                        padding: EdgeInsets.only(left: isCompact ? 6 : 10),
                        child: _buildMenuButton(context, isTv, isCompact, isTransparentHero),
                      ),
                      SizedBox(width: isCompact ? 2 : 4),
                    ] else
                      SizedBox(width: isCompact ? 8 : 12),

                    // 2. 中间区域: 全局固定搜索栏 (仅主页开启) / 页面文本标题
                    if (widget.showSearch && !isUltraNarrow) ...[
                      SizedBox(width: isCompact ? 4 : 10),
                      Expanded(
                        child: _buildCenterSearchBar(context, isTv, isCompact, isTransparentHero),
                      ),
                      SizedBox(width: isCompact ? 4 : 10),
                    ] else if (widget.title != null && !isUltraNarrow) ...[
                      SizedBox(width: isCompact ? 8 : 12),
                      Expanded(
                        child: _buildTitleText(context, widget.title!, isCompact, isTransparentHero),
                      ),
                      SizedBox(width: isCompact ? 8 : 12),
                    ] else
                      const Expanded(child: SizedBox.shrink()),

                    // 2.5 右侧统一全局导航胶囊组 (PC / TV 方案 A：替代左侧独立白柱)
                    if (widget.navItems.isNotEmpty && !isUltraNarrow) ...[
                      _buildTopNavGroup(context, isTv, isCompact, isTransparentHero),
                      if (isWindowsDesktop || widget.showActions)
                        Container(
                          width: 1,
                          height: 16,
                          margin: EdgeInsets.symmetric(horizontal: isCompact ? 4 : 8),
                          color: isTransparentHero
                              ? Colors.white.withOpacity(0.24)
                              : (isDark
                                  ? Colors.white.withOpacity(0.12)
                                  : Colors.black.withOpacity(0.12)),
                        ),
                    ],

                    // 3. 右侧功能操作按钮组 (仅在非超窄视口且显式开启时呈现)
                    if (widget.showActions && !isUltraNarrow) ...[
                      _buildActionButtons(context, isTv, isCompact, isWindowsDesktop, isTransparentHero),
                      if (isWindowsDesktop)
                        Container(
                          width: 1,
                          height: 16,
                          margin: EdgeInsets.symmetric(horizontal: isCompact ? 2 : 4),
                          color: isTransparentHero
                              ? Colors.white.withOpacity(0.25)
                              : (isDark
                                  ? Colors.white.withOpacity(0.12)
                                  : Colors.black.withOpacity(0.12)),
                        ),
                    ],

                    // 4. Windows PC 桌面专属无边框窗口控制按钮组 (仅在 PC 桌面端呈现；手机、Pad、TV 严禁出现)
                    if (isWindowsDesktop) ...[
                      _buildWindowsControlButtons(context, isCompact || isUltraNarrow, isTransparentHero),
                    ] else if (isTv || isCompact || isUltraNarrow)
                      const SizedBox(width: 6)
                    else
                      const SizedBox(width: 12),
                  ],
                );
              },
            ),
        ],
      ),
    );

    if (isTransparentHero) {
      return barContent;
    }

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: barContent,
      ),
    );
  }

  /// 构建返回上一级操作按钮 (全端统一支持 TV 遥控器与键盘焦点、触控)
  Widget _buildBackButton(BuildContext context, bool isTv, bool isCompact, [bool onHero = false]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final btn = Container(
      width: isCompact ? 32 : 36,
      height: isCompact ? 32 : 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: onHero
            ? Colors.black.withOpacity(0.28)
            : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05)),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: onHero
              ? Colors.white.withOpacity(0.24)
              : (isDark ? Colors.white.withOpacity(0.12) : Colors.black.withOpacity(0.06)),
          width: 0.8,
        ),
      ),
      child: Icon(
        Icons.arrow_back_ios_new_rounded,
        size: isCompact ? 16 : 18,
        color: onHero ? Colors.white : theme.colorScheme.onSurface,
      ),
    );

    return Tooltip(
      message: '返回上一级',
      child: TvFocusable(
        onTap: widget.onBackTap,
        borderRadius: BorderRadius.circular(8),
        scaleMultiplier: isTv ? 1.15 : 1.05,
        showFocusBorder: true,
        child: btn,
      ),
    );
  }

  /// 构建页面标题文本 (居中/左靠齐单行截断)
  Widget _buildTitleText(BuildContext context, String title, bool isCompact, [bool onHero = false]) {
    final theme = Theme.of(context);
    return Text(
      title,
      style: TextStyle(
        fontSize: isCompact ? 14.5 : 15.5,
        fontWeight: FontWeight.w600,
        color: onHero ? Colors.white : theme.colorScheme.onSurface,
        letterSpacing: 0.2,
        shadows: onHero
            ? const [Shadow(color: Colors.black54, blurRadius: 6, offset: Offset(0, 1))]
            : null,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  /// 构建三条杠负一屏唤起操作按钮 (TV 遥控器与移动端/PC 通用支持)
  Widget _buildMenuButton(BuildContext context, bool isTv, bool isCompact, [bool onHero = false]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final btn = Container(
      width: isCompact ? 32 : 36,
      height: isCompact ? 32 : 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: onHero
            ? Colors.black.withOpacity(0.36)
            : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05)),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: onHero
              ? Colors.white.withOpacity(0.22)
              : (isDark ? Colors.white.withOpacity(0.12) : Colors.black.withOpacity(0.06)),
          width: 0.8,
        ),
      ),
      child: Icon(
        Icons.menu_rounded,
        size: isCompact ? 18 : 21,
        color: onHero ? Colors.white : theme.colorScheme.primary,
      ),
    );

    final tapHandler = widget.onMenuTap ?? widget.onBrandTap;

    return Tooltip(
      message: widget.brandTooltip ?? '负一屏 · 小程序列表',
      child: TvFocusable(
        onTap: tapHandler,
        borderRadius: BorderRadius.circular(8),
        scaleMultiplier: isTv ? 1.15 : 1.05,
        showFocusBorder: true,
        child: btn,
      ),
    );
  }

  /// 构建中间流媒体级半透明胶囊搜索框
  Widget _buildCenterSearchBar(BuildContext context, bool isTv, bool isCompact, [bool onHero = false]) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final placeholder = widget.searchPlaceholder ?? '搜索小程序、影片、全网资源...';

    final searchBox = Container(
      height: 32,
      constraints: const BoxConstraints(maxWidth: 420),
      padding: EdgeInsets.symmetric(horizontal: isCompact ? 10 : 14),
      decoration: BoxDecoration(
        color: onHero
            ? Colors.black.withOpacity(0.34)
            : (isDark
                ? Colors.white.withOpacity(0.08)
                : Colors.black.withOpacity(0.05)),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: onHero
              ? Colors.white.withOpacity(0.22)
              : (isDark
                  ? Colors.white.withOpacity(0.12)
                  : Colors.black.withOpacity(0.08)),
          width: 0.8,
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.search_rounded,
            size: 15,
            color: onHero
                ? Colors.white.withOpacity(0.92)
                : (isDark
                    ? Colors.white.withOpacity(0.65)
                    : const Color(0xFF64748B)),
          ),
          SizedBox(width: isCompact ? 6 : 8),
          Expanded(
            child: Text(
              placeholder,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: isCompact ? 11.5 : 12,
                color: onHero
                    ? Colors.white.withOpacity(0.88)
                    : (isDark
                        ? Colors.white.withOpacity(0.55)
                        : const Color(0xFF64748B)),
              ),
            ),
          ),
        ],
      ),
    );

    final tapHandler = widget.onSearchTap ?? () {
      Navigator.of(context).pushNamed('/search');
    };

    return Align(
      alignment: Alignment.centerLeft,
      child: TvFocusable(
        onTap: tapHandler,
        borderRadius: BorderRadius.circular(16),
        scaleMultiplier: isTv ? 1.05 : 1.02,
        showFocusBorder: true,
        child: searchBox,
      ),
    );
  }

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
        // 0. 全局后台音频播放律动入口 (随时呼出大舞台，彻底杜绝控制迷失)
        ListenableBuilder(
          listenable: GlobalAudioService.instance,
          builder: (context, _) {
            final audio = GlobalAudioService.instance;
            if (audio.currentTrack == null) return const SizedBox.shrink();
            return _buildIconButton(
              context: context,
              icon: audio.isPlaying ? Icons.music_note_rounded : Icons.graphic_eq_rounded,
              tooltip: '正在播放: ${audio.currentTrack!.title}',
              isTv: isTv,
              onHero: onHero,
              onTap: () {
                audio.isStageOpen = true;
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const AudioStagePage(),
                    fullscreenDialog: true,
                    settings: const RouteSettings(name: '/audio_stage'),
                  ),
                ).whenComplete(() {
                  audio.isStageOpen = false;
                });
              },
            );
          },
        ),

        // 1. 刷新按钮
        _buildIconButton(
          context: context,
          icon: Icons.refresh_rounded,
          tooltip: '刷新',
          isTv: isTv,
          onHero: onHero,
          onTap: widget.onRefresh ?? () {},
        ),

        // 2. 历史与收藏按钮 (手机端紧凑模式下隐藏避免横向挤压)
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

        // 3. 登录与同步中心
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

  /// 构建 Windows 专属无边框窗口控制按钮组 (最小化、最大化/还原、关闭)
  Widget _buildWindowsControlButtons(BuildContext context, bool isCompact, [bool onHero = false]) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 最小化按钮
        _WindowsCaptionButton(
          icon: Icons.remove_rounded,
          tooltip: '最小化',
          isCompact: isCompact,
          onHero: onHero,
          onTap: WindowService.minimize,
        ),

        // 最大化 / 还原按钮
        _WindowsCaptionButton(
          icon: _isMaximized ? Icons.filter_none_rounded : Icons.crop_square_rounded,
          iconSize: _isMaximized ? 12 : 14,
          tooltip: _isMaximized ? '还原' : '最大化',
          isCompact: isCompact,
          onHero: onHero,
          onTap: () async {
            final max = await WindowService.maximize();
            if (mounted) setState(() => _isMaximized = max);
          },
        ),

        // 关闭按钮 (悬停变红)
        _WindowsCaptionButton(
          icon: Icons.close_rounded,
          tooltip: '关闭',
          isClose: true,
          isCompact: isCompact,
          onHero: onHero,
          onTap: WindowService.close,
        ),
      ],
    );
  }
}

/// Windows 专属无边框顶栏按钮 (带精准 hover 反馈与关闭变红)
class _WindowsCaptionButton extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool isClose;
  final double iconSize;
  final bool isCompact;
  final bool onHero;

  const _WindowsCaptionButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isClose = false,
    this.iconSize = 14,
    this.isCompact = false,
    this.onHero = false,
  });

  @override
  State<_WindowsCaptionButton> createState() => _WindowsCaptionButtonState();
}

class _WindowsCaptionButtonState extends State<_WindowsCaptionButton> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    Color bgColor = Colors.transparent;
    Color iconColor = widget.onHero
        ? Colors.white.withOpacity(0.95)
        : (isDark
            ? Colors.white.withOpacity(0.80)
            : const Color(0xFF334155));

    if (_isHovered) {
      if (widget.isClose) {
        bgColor = const Color(0xFFE81123); // Windows 现代标准关闭红色
        iconColor = Colors.white;
      } else {
        bgColor = widget.onHero
            ? Colors.white.withOpacity(0.20)
            : (isDark
                ? Colors.white.withOpacity(0.12)
                : Colors.black.withOpacity(0.06));
        iconColor = (widget.onHero || isDark) ? Colors.white : const Color(0xFF0F172A);
      }
    }

    final btnWidth = widget.isCompact ? 36.0 : 44.0;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Tooltip(
        message: widget.tooltip,
        child: GestureDetector(
          onTap: widget.onTap,
          behavior: HitTestBehavior.opaque,
          child: Container(
            width: btnWidth,
            height: 42,
            color: bgColor,
            alignment: Alignment.center,
            child: Icon(
              widget.icon,
              size: widget.iconSize,
              color: iconColor,
            ),
          ),
        ),
      ),
    );
  }
}
