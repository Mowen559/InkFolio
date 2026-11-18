import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../core/device/device_profile.dart';
import '../../core/window/window_service.dart';
import 'tv_focusable_card.dart';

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

    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          height: barHeight + (isCompact && !isTv ? topPadding : 0),
          padding: EdgeInsets.only(
            top: (isCompact && !isTv) ? topPadding : 0,
          ),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface.withOpacity(0.85),
            border: Border(
              bottom: BorderSide(
                color: theme.dividerColor.withOpacity(isDark ? 0.08 : 0.12),
                width: 0.8,
              ),
            ),
          ),
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onPanStart: (_) {
              if (isWindowsDesktop) WindowService.startDragging();
            },
            onDoubleTap: () async {
              if (isWindowsDesktop) {
                final max = await WindowService.maximize();
                if (mounted) setState(() => _isMaximized = max);
              }
            },
            child: LayoutBuilder(
              builder: (context, constraints) {
                final double availableWidth = constraints.maxWidth;
                final bool isUltraNarrow = availableWidth < 220;

                return Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // 1. 左侧区域: Mac 桌面端交通灯避让间距 + 返回按钮 / 三条杠负一屏呼出按钮 + DeepCloud 品牌徽标
                    if (isMacDesktop) const SizedBox(width: 76),
                    if (widget.onBackTap != null) ...[
                      Padding(
                        padding: EdgeInsets.only(left: isCompact ? 6 : 10),
                        child: _buildBackButton(context, isTv, isCompact),
                      ),
                      SizedBox(width: isCompact ? 2 : 4),
                    ] else if (widget.showMenuButton) ...[
                      Padding(
                        padding: EdgeInsets.only(left: isCompact ? 6 : 10),
                        child: _buildMenuButton(context, isTv, isCompact),
                      ),
                      SizedBox(width: isCompact ? 2 : 4),
                    ],
                    _buildBrandLogo(context, isTv, isCompact || isUltraNarrow, hideText: isCompact || isUltraNarrow),

                    // 2. 中间区域: 全局固定搜索栏 (仅主页开启) / 页面文本标题
                    if (widget.showSearch && !isUltraNarrow) ...[
                      SizedBox(width: isCompact ? 4 : 10),
                      Expanded(
                        child: _buildCenterSearchBar(context, isTv, isCompact),
                      ),
                      SizedBox(width: isCompact ? 4 : 10),
                    ] else if (widget.title != null && !isUltraNarrow) ...[
                      SizedBox(width: isCompact ? 8 : 12),
                      Expanded(
                        child: _buildTitleText(context, widget.title!, isCompact),
                      ),
                      SizedBox(width: isCompact ? 8 : 12),
                    ] else
                      const Expanded(child: SizedBox.shrink()),

                    // 3. 右侧功能操作按钮组 (仅在非超窄视口且显式开启时呈现)
                    if (widget.showActions && !isUltraNarrow) ...[
                      _buildActionButtons(context, isTv, isCompact, isWindowsDesktop),
                      if (isWindowsDesktop)
                        Container(
                          width: 1,
                          height: 16,
                          margin: EdgeInsets.symmetric(horizontal: isCompact ? 2 : 4),
                          color: isDark
                              ? Colors.white.withOpacity(0.12)
                              : Colors.black.withOpacity(0.12),
                        ),
                    ],

                    // 4. Windows PC 桌面专属无边框窗口控制按钮组 (仅在 PC 桌面端呈现；手机、Pad、TV 严禁出现)
                    if (isWindowsDesktop) ...[
                      _buildWindowsControlButtons(context, isCompact, isUltraNarrow),
                    ] else if (isTv || isCompact || isUltraNarrow)
                      const SizedBox(width: 6)
                    else
                      const SizedBox(width: 12),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  /// 构建返回上一级操作按钮 (支持 TV 遥控器焦点与触控)
  Widget _buildBackButton(BuildContext context, bool isTv, bool isCompact) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final btn = Container(
      width: isCompact ? 32 : 36,
      height: isCompact ? 32 : 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDark ? Colors.white.withOpacity(0.12) : Colors.black.withOpacity(0.06),
          width: 0.8,
        ),
      ),
      child: Icon(
        Icons.arrow_back_ios_new_rounded,
        size: isCompact ? 16 : 18,
        color: theme.colorScheme.onSurface,
      ),
    );

    if (isTv) {
      return TvFocusable(
        onTap: widget.onBackTap,
        borderRadius: BorderRadius.circular(8),
        scaleMultiplier: 1.15,
        child: btn,
      );
    }

    return Tooltip(
      message: '返回上一级',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: widget.onBackTap,
          child: btn,
        ),
      ),
    );
  }

  /// 构建页面标题文本 (居中/左靠齐单行截断)
  Widget _buildTitleText(BuildContext context, String title, bool isCompact) {
    final theme = Theme.of(context);
    return Text(
      title,
      style: TextStyle(
        fontSize: isCompact ? 14.5 : 15.5,
        fontWeight: FontWeight.w600,
        color: theme.colorScheme.onSurface,
        letterSpacing: 0.2,
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  /// 构建三条杠负一屏唤起操作按钮 (TV 遥控器与移动端/PC 通用支持)
  Widget _buildMenuButton(BuildContext context, bool isTv, bool isCompact) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final btn = Container(
      width: isCompact ? 32 : 36,
      height: isCompact ? 32 : 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDark ? Colors.white.withOpacity(0.12) : Colors.black.withOpacity(0.06),
          width: 0.8,
        ),
      ),
      child: Icon(
        Icons.menu_rounded,
        size: isCompact ? 18 : 21,
        color: theme.colorScheme.primary,
      ),
    );

    final tapHandler = widget.onMenuTap ?? widget.onBrandTap;

    if (isTv) {
      return TvFocusable(
        onTap: tapHandler,
        borderRadius: BorderRadius.circular(8),
        scaleMultiplier: 1.15,
        child: btn,
      );
    }

    return Tooltip(
      message: widget.brandTooltip ?? '负一屏 · 小程序列表',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: tapHandler,
          child: btn,
        ),
      ),
    );
  }

  /// 构建左侧精美品牌徽标
  Widget _buildBrandLogo(BuildContext context, bool isTv, bool isCompact, {bool hideText = false}) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final logoWidget = Padding(
      padding: EdgeInsets.only(left: isCompact ? 8 : 14),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: isCompact ? 22 : 26,
            height: isCompact ? 22 : 26,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [theme.colorScheme.primary, theme.colorScheme.secondary],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              borderRadius: BorderRadius.circular(isCompact ? 6 : 7),
              boxShadow: [
                BoxShadow(
                  color: theme.colorScheme.primary.withOpacity(0.35),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Icon(
              Icons.cloud_done_rounded,
              color: Colors.white,
              size: isCompact ? 13 : 16,
            ),
          ),
          if (!hideText) ...[
            const SizedBox(width: 6),
            ShaderMask(
              shaderCallback: (bounds) => LinearGradient(
                colors: isDark
                    ? [
                        Colors.white,
                        Colors.white.withOpacity(0.9),
                      ]
                    : [
                        const Color(0xFF0F172A),
                        const Color(0xFF334155),
                      ],
              ).createShader(bounds),
              child: Text(
                'DeepCloud',
                style: TextStyle(
                  fontSize: isTv ? 16 : (isCompact ? 13 : 14),
                  fontWeight: FontWeight.w800,
                  letterSpacing: 0.5,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ),
          ],
        ],
      ),
    );

    if (isTv) {
      return TvFocusable(
        onTap: widget.onBrandTap ?? () => Navigator.of(context).pushNamedAndRemoveUntil('/home', (_) => false),
        borderRadius: BorderRadius.circular(8),
        child: logoWidget,
      );
    }
    return Tooltip(
      message: widget.brandTooltip ?? '负一屏 · 规则与小程序列表',
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: widget.onBrandTap,
          child: logoWidget,
        ),
      ),
    );
  }

  /// 构建中间流媒体级半透明胶囊搜索框
  Widget _buildCenterSearchBar(BuildContext context, bool isTv, bool isCompact) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final placeholder = widget.searchPlaceholder ?? '搜索小程序、影片、全网资源...';

    final searchBox = Container(
      height: 32,
      constraints: const BoxConstraints(maxWidth: 460),
      padding: EdgeInsets.symmetric(horizontal: isCompact ? 8 : 14),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withOpacity(0.08)
            : Colors.black.withOpacity(0.04),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark
              ? Colors.white.withOpacity(0.12)
              : Colors.black.withOpacity(0.08),
          width: 0.8,
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.search_rounded,
            size: 15,
            color: isDark
                ? Colors.white.withOpacity(0.65)
                : const Color(0xFF64748B),
          ),
          SizedBox(width: isCompact ? 5 : 8),
          Expanded(
            child: Text(
              placeholder,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: isCompact ? 11 : 12,
                color: isDark
                    ? Colors.white.withOpacity(0.55)
                    : const Color(0xFF94A3B8),
              ),
            ),
          ),
        ],
      ),
    );

    final tapHandler = widget.onSearchTap ?? () {
      Navigator.of(context).pushNamed('/search');
    };

    if (isTv) {
      return Align(
        alignment: Alignment.centerLeft,
        child: TvFocusable(
          onTap: tapHandler,
          borderRadius: BorderRadius.circular(16),
          child: searchBox,
        ),
      );
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: tapHandler,
          child: searchBox,
        ),
      ),
    );
  }

  /// 构建右侧通用功能按钮组 (刷新、历史、账号)
  Widget _buildActionButtons(BuildContext context, bool isTv, bool isCompact, [bool isWindows = false]) {
    final showExtraButtons = !isCompact || !isWindows;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 1. 刷新按钮
        _buildIconButton(
          context: context,
          icon: Icons.refresh_rounded,
          tooltip: '刷新',
          isTv: isTv,
          onTap: widget.onRefresh ?? () {},
        ),

        // 2. 历史与收藏按钮 (手机端紧凑模式下隐藏避免横向挤压)
        if (showExtraButtons && !isCompact)
          _buildIconButton(
            context: context,
            icon: Icons.history_rounded,
            tooltip: '历史与足迹',
            isTv: isTv,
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
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconColor = isDark
        ? Colors.white.withOpacity(0.85)
        : const Color(0xFF334155);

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

    if (isTv) {
      return TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: btn,
      );
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: btn,
      ),
    );
  }

  /// 构建 Windows 专属无边框窗口控制按钮组 (最小化、最大化/还原、关闭)
  Widget _buildWindowsControlButtons(BuildContext context, bool isCompact, [bool isUltraNarrow = false]) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // 最小化按钮
        _WindowsCaptionButton(
          icon: Icons.remove_rounded,
          tooltip: '最小化',
          isCompact: isCompact,
          isUltraNarrow: isUltraNarrow,
          onTap: WindowService.minimize,
        ),

        // 最大化 / 还原按钮
        _WindowsCaptionButton(
          icon: _isMaximized ? Icons.filter_none_rounded : Icons.crop_square_rounded,
          iconSize: _isMaximized ? 12 : 14,
          tooltip: _isMaximized ? '还原' : '最大化',
          isCompact: isCompact,
          isUltraNarrow: isUltraNarrow,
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
          isUltraNarrow: isUltraNarrow,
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
  final bool isUltraNarrow;

  const _WindowsCaptionButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.isClose = false,
    this.iconSize = 14,
    this.isCompact = false,
    this.isUltraNarrow = false,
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
    Color iconColor = isDark
        ? Colors.white.withOpacity(0.80)
        : const Color(0xFF334155);

    if (_isHovered) {
      if (widget.isClose) {
        bgColor = const Color(0xFFE81123); // Windows 现代标准关闭红色
        iconColor = Colors.white;
      } else {
        bgColor = isDark
            ? Colors.white.withOpacity(0.12)
            : Colors.black.withOpacity(0.06);
        iconColor = isDark ? Colors.white : const Color(0xFF0F172A);
      }
    }

    final btnWidth = widget.isUltraNarrow
        ? 26.0
        : (widget.isCompact ? 36.0 : 44.0);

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
