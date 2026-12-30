import 'dart:io';
import 'dart:ui';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../../core/config/appearance_config_service.dart';
import '../../core/device/device_profile.dart';
import '../../core/guide/feature_guide_anchor_registry.dart';
import '../../core/navigation/safe_navigator.dart';
import '../../core/window/window_service.dart';
import '../kernel/kernel_slot_bar.dart';
import '../theme/deep_ui_tokens.dart';
import '../theme/liquid_glass_style.dart';
import 'desktop_window_controls.dart';
import 'managed_proxy_status_pill.dart';
import 'title_bar_media_actions.dart';
import 'tv_focusable_card.dart';

part 'deep_cloud_title_bar_actions_part.dart';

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
  @override
  Widget build(BuildContext context) {
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final isCompact = DeviceProfile.isCompact(context);
    final isTv = DeviceProfile.isTv(context);
    final isDesktop = DeviceProfile.isDesktop(context);

    // 工业级全端自适应铁律：窗口控制按钮组、窗口拖拽与双击最大化，仅在真正的 PC 桌面窗口形态下生效
    // 手机端 (Phone)、平板端 (Pad/Tablet) 与电视端 (TV) 绝对禁止展示任何 Windows 窗口控制按钮 (— □ ✕)
    final isWindowsDesktop = isDesktop && !kIsWeb && Platform.isWindows;
    final isMacDesktop = isDesktop && !kIsWeb && Platform.isMacOS;

    // 计算状态栏与各端高度
    final topPadding = MediaQuery.of(context).padding.top;
    final barHeight = isTv ? 58.0 : (isCompact ? 50.0 : 46.0);
    final isTransparentHero = widget.immersiveOverlay && !widget.isScrolledOverHero;
    final glass = AppearanceConfigService.instance.liquidGlassEnabled;
    final bottomHairline = Border(
      bottom: BorderSide(
        color: isTransparentHero
            ? Colors.transparent
            : (glass
                ? tokens.specularHighlight
                : tokens.borderSubtle.withOpacity(isDark ? 0.75 : 0.85)),
        width: glass ? 0.9 : 0.75,
      ),
    );

    final barContent = AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
      height: barHeight + (isCompact && !isTv ? topPadding : 0),
      padding: EdgeInsets.only(
        top: (isCompact && !isTv) ? topPadding : 0,
      ),
      decoration: isTransparentHero
          ? const BoxDecoration(color: Colors.transparent)
          : LiquidGlassStyle.chromeDecoration(
              brightness: tokens.brightness,
              accent: tokens.accent,
              fallbackColor: tokens.surface.withOpacity(0.88),
              fallbackBorder: bottomHairline,
              liquidGlass: glass,
            ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (isWindowsDesktop)
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onPanStart: (_) => WindowService.startDragging(),
                onDoubleTap: () => WindowService.maximize(),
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
                    ] else if (isWindowsDesktop && isUltraNarrow)
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerRight,
                            child: _buildWindowsControlButtons(context, true, isTransparentHero),
                          ),
                        ),
                      )
                    else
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
                    if (isWindowsDesktop && !isUltraNarrow) ...[
                      _buildWindowsControlButtons(context, isCompact, isTransparentHero),
                    ] else if (!isWindowsDesktop && (isTv || isCompact || isUltraNarrow))
                      const SizedBox(width: 6)
                    else if (!isWindowsDesktop)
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

    final sigma = glass ? LiquidGlassStyle.barBlurSigma : 16.0;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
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

    return FeatureGuideAnchor(
      anchorId: FeatureGuideAnchors.titleBarMenu,
      child: Tooltip(
        message: widget.brandTooltip ?? '负一屏 · 小程序列表',
        child: TvFocusable(
          onTap: tapHandler,
          borderRadius: BorderRadius.circular(8),
          scaleMultiplier: isTv ? 1.15 : 1.05,
          showFocusBorder: true,
          child: btn,
        ),
      ),
    );
  }

  /// 构建中间流媒体级半透明胶囊搜索框
  Widget _buildCenterSearchBar(BuildContext context, bool isTv, bool isCompact, [bool onHero = false]) {
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final placeholder = widget.searchPlaceholder ?? '搜索小程序、影片、全网资源...';

    final searchBox = Container(
      height: isTv ? 38 : 34,
      constraints: const BoxConstraints(maxWidth: 440),
      padding: EdgeInsets.symmetric(horizontal: isCompact ? 10 : 12),
      decoration: BoxDecoration(
        color: onHero
            ? Colors.black.withOpacity(0.36)
            : (isDark ? tokens.surfaceSubtle.withOpacity(0.85) : tokens.surface),
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        border: Border.all(
          color: onHero
              ? Colors.white.withOpacity(0.24)
              : tokens.borderSubtle,
          width: 0.9,
        ),
        boxShadow: onHero
            ? null
            : [
                BoxShadow(
                  color: tokens.shadowColor.withOpacity(isDark ? 0.25 : 0.04),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Row(
        children: [
          Icon(
            Icons.search_rounded,
            size: 15,
            color: onHero ? Colors.white.withOpacity(0.92) : tokens.textMuted,
          ),
          SizedBox(width: isCompact ? 6 : 8),
          Expanded(
            child: Text(
              placeholder,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: isCompact ? 11.5 : 12.5,
                fontWeight: FontWeight.w400,
                color: onHero ? Colors.white.withOpacity(0.88) : tokens.textMuted,
              ),
            ),
          ),
          if (!isCompact && !isTv)
            Container(
              margin: const EdgeInsets.only(left: 8),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: onHero
                    ? Colors.white.withOpacity(0.14)
                    : tokens.surfaceSubtle,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(
                  color: onHero
                      ? Colors.white.withOpacity(0.22)
                      : tokens.borderSubtle,
                  width: 0.6,
                ),
              ),
              child: Text(
                (!kIsWeb && Platform.isMacOS) ? '⌘K' : 'Ctrl K',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                  color: onHero ? Colors.white.withOpacity(0.9) : tokens.textSecondary,
                ),
              ),
            ),
        ],
      ),
    );

    final tapHandler = widget.onSearchTap ?? () {
      Navigator.of(context).pushNamed('/search');
    };

    return FeatureGuideAnchor(
      anchorId: FeatureGuideAnchors.titleBarSearch,
      child: Align(
        alignment: Alignment.centerLeft,
        child: TvFocusable(
          onTap: tapHandler,
          borderRadius: BorderRadius.circular(16),
          scaleMultiplier: isTv ? 1.05 : 1.02,
          showFocusBorder: true,
          child: searchBox,
        ),
      ),
    );
  }
}
