import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import '../../core/config/appearance_config_service.dart';
import '../../core/device/device_profile.dart';
import '../theme/liquid_glass_style.dart';
import 'adaptive_scaffold_mobile_landscape.dart';
import 'deep_cloud_title_bar.dart';
import 'tv_focus_viewport.dart';

/// 自适应跨端导航项目
class AdaptiveNavigationItem {
  final IconData icon;
  final IconData selectedIcon;
  final String label;

  const AdaptiveNavigationItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });
}

/// 全端自适应脚手架 (手机底部导航栏 / 平板侧边栏 / TV 遥控器大屏侧栏)
class AdaptiveScaffold extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onNavigationChanged;
  final List<AdaptiveNavigationItem> destinations;
  final Widget body;
  final PreferredSizeWidget? appBar;
  final Widget? floatingActionButton;
  final Widget? drawer;
  final VoidCallback? onBrandTap;
  final VoidCallback? onMenuTap;
  final VoidCallback? onSearchTap;
  final String? brandTooltip;
  final String? searchPlaceholder;
  final String? title;
  final VoidCallback? onBackTap;
  final bool showSearch;
  final bool showMenuButton;
  final bool showTitleBar;

  /// 是否开启全通顶沉浸巨幕（让 body 延伸至顶栏后方，顶栏透明悬浮叠盖）
  final bool extendBodyBehindTitleBar;

  /// 通顶巨幕模式下，当前滚动位置是否已越过顶部安全区
  final bool isScrolledOverHero;

  /// PC / TV 端启用统一顶栏导航（方案 A：取消左侧独立白柱，将全局导航收编至顶栏，100% 释放巨幕宽度）
  final bool useTopBarNavigation;

  /// 是否显示底部/侧边导航栏（子页面或全屏沉浸播放器时可关闭）
  final bool showNavigationBar;

  const AdaptiveScaffold({
    super.key,
    required this.currentIndex,
    required this.onNavigationChanged,
    required this.destinations,
    required this.body,
    this.appBar,
    this.floatingActionButton,
    this.drawer,
    this.onBrandTap,
    this.onMenuTap,
    this.onSearchTap,
    this.brandTooltip,
    this.searchPlaceholder,
    this.title,
    this.onBackTap,
    this.showSearch = true,
    this.showMenuButton = true,
    this.showTitleBar = true,
    this.extendBodyBehindTitleBar = false,
    this.isScrolledOverHero = false,
    this.useTopBarNavigation = false,
    this.showNavigationBar = true,
  });

  List<TitleBarNavItem> _toTitleBarNavItems() {
    return List.generate(destinations.length, (i) {
      final d = destinations[i];
      return TitleBarNavItem(
        index: i,
        icon: d.icon,
        selectedIcon: d.selectedIcon,
        label: d.label,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final formFactor = DeviceProfile.getFormFactor(context);
    final isDesktop = formFactor == DeviceFormFactor.desktop;
    final isTv = formFactor == DeviceFormFactor.tv;
    final isTablet = formFactor == DeviceFormFactor.tablet;
    final isCompact = DeviceProfile.isCompact(context);

    // 1. 手机紧凑屏：横屏切换紧凑侧边导航轨以释放纵向高度；竖屏保留原生底栏
    if (!isDesktop && !isTv && !isTablet && (formFactor == DeviceFormFactor.phone || isCompact)) {
      final mediaSize = MediaQuery.sizeOf(context);
      if (mediaSize.width > mediaSize.height && mediaSize.height < 500) {
        return buildPhoneLandscapeScaffold(
          context: context, currentIndex: currentIndex, onNavigationChanged: onNavigationChanged,
          destinations: destinations, body: body, appBar: appBar, floatingActionButton: floatingActionButton,
          drawer: drawer, onBrandTap: onBrandTap, onMenuTap: onMenuTap, onSearchTap: onSearchTap,
          brandTooltip: brandTooltip, searchPlaceholder: searchPlaceholder, title: title, onBackTap: onBackTap,
          showSearch: showSearch, showMenuButton: showMenuButton, showTitleBar: showTitleBar,
          extendBodyBehindTitleBar: extendBodyBehindTitleBar, isScrolledOverHero: isScrolledOverHero,
          showNavigationBar: showNavigationBar,
        );
      }
      final phoneTitleBar = appBar ??
          (showTitleBar
              ? DeepCloudTitleBar(
                  onMenuTap: onMenuTap ?? onBrandTap,
                  onBrandTap: onBrandTap,
                  brandTooltip: brandTooltip,
                  title: title,
                  onBackTap: onBackTap,
                  showSearch: showSearch,
                  showMenuButton: showMenuButton,
                  searchPlaceholder: searchPlaceholder,
                  onSearchTap: onSearchTap,
                  immersiveOverlay: extendBodyBehindTitleBar,
                  isScrolledOverHero: isScrolledOverHero,
                )
              : null);
      return Scaffold(
        extendBodyBehindAppBar: extendBodyBehindTitleBar,
        appBar: phoneTitleBar,
        drawer: drawer,
        body: body,
        floatingActionButton: floatingActionButton,
        bottomNavigationBar: showNavigationBar
            ? LayoutBuilder(
                builder: (context, constraints) {
                  // 极端紧凑高度与软键盘挤压保护：若可用垂直高度极度受限，优雅降级，彻底杜绝 RenderFlex overflow
                  if (constraints.maxHeight < 50) {
                    return const SizedBox.shrink();
                  }
                  final glass = AppearanceConfigService.instance.liquidGlassEnabled;
                  final isDark = Theme.of(context).brightness == Brightness.dark;
                  final navChrome = Container(
                    decoration: LiquidGlassStyle.chromeDecoration(
                      brightness: Theme.of(context).brightness,
                      accent: Theme.of(context).colorScheme.primary,
                      fallbackColor: Colors.transparent,
                      fallbackBorder: Border(
                        top: BorderSide(
                          color: glass
                              ? (isDark ? Colors.white.withOpacity(0.18) : Colors.white.withOpacity(0.78))
                              : Theme.of(context).dividerColor.withOpacity(0.08),
                          width: 0.8,
                        ),
                      ),
                      liquidGlass: glass,
                    ),
                    child: NavigationBar(
                      backgroundColor: glass ? Colors.transparent : null,
                      selectedIndex: currentIndex,
                      onDestinationSelected: onNavigationChanged,
                      destinations: destinations.map((item) {
                        return NavigationDestination(
                          icon: Icon(item.icon),
                          selectedIcon: Icon(item.selectedIcon),
                          label: item.label,
                        );
                      }).toList(),
                    ),
                  );
                  return SingleChildScrollView(
                    physics: const NeverScrollableScrollPhysics(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        glass
                            ? ClipRect(
                                child: BackdropFilter(
                                  filter: ImageFilter.blur(
                                    sigmaX: LiquidGlassStyle.barBlurSigma,
                                    sigmaY: LiquidGlassStyle.barBlurSigma,
                                  ),
                                  child: navChrome,
                                ),
                              )
                            : navChrome,
                      ],
                    ),
                  );
                },
              )
            : null,
      );
    }

    // 2. TV 端：方案 A 启用时使用统一通顶顶栏（无左侧白柱，100% 全宽巨幕）；默认保留经典遥控器侧栏
    if (isTv) {
      final useTopNav = useTopBarNavigation || extendBodyBehindTitleBar;
      final effectiveTitleBar = appBar ??
          ((showTitleBar || useTopNav || onBackTap != null)
              ? DeepCloudTitleBar(
                  onMenuTap: onMenuTap ?? onBrandTap,
                  onBrandTap: onBrandTap,
                  brandTooltip: brandTooltip,
                  title: title,
                  onBackTap: onBackTap,
                  showSearch: showSearch,
                  showMenuButton: showMenuButton || (useTopNav && showNavigationBar),
                  searchPlaceholder: searchPlaceholder,
                  onSearchTap: onSearchTap,
                  immersiveOverlay: extendBodyBehindTitleBar,
                  isScrolledOverHero: isScrolledOverHero,
                  navItems: (useTopNav && showNavigationBar) ? _toTitleBarNavItems() : const [],
                  selectedNavIndex: currentIndex,
                  onNavSelected: (useTopNav && showNavigationBar) ? onNavigationChanged : null,
                )
              : null);
      return Scaffold(
        drawer: drawer,
        floatingActionButton: floatingActionButton,
        body: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxHeight < 60) {
              return SingleChildScrollView(
                physics: const NeverScrollableScrollPhysics(),
                child: SizedBox(
                    height: 60,
                    child: effectiveTitleBar ?? const SizedBox.shrink()),
              );
            }
            if (useTopNav) {
              if (extendBodyBehindTitleBar && effectiveTitleBar != null) {
                return TvFocusOverlay(body: body, overlay: effectiveTitleBar);
              }
              return Column(children: [
                if (effectiveTitleBar != null) effectiveTitleBar,
                Expanded(child: body),
              ]);
            }
            return Column(
              children: [
                if (effectiveTitleBar != null) effectiveTitleBar,
                Expanded(
                  child: Row(
                    children: [
                      buildAdaptiveTvSideBar(
                        context: context,
                        currentIndex: currentIndex,
                        onNavigationChanged: onNavigationChanged,
                        destinations: destinations,
                        onBrandTap: onBrandTap,
                        brandTooltip: brandTooltip,
                      ),
                      const VerticalDivider(width: 1, thickness: 1),
                      Expanded(
                        child: Column(
                          children: [
                            Expanded(child: body),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      );
    }

    // 3. 平板电脑 (Pad / Tablet)：方案 A 启用时使用统一通顶顶栏（无左侧纯白立柱，绝不展示 Windows 窗口按钮）
    final theme = Theme.of(context);
    if (isTablet) {
      final useTopNav = useTopBarNavigation || extendBodyBehindTitleBar;
      final tabletTitleBar = appBar ??
          ((showTitleBar ||
                  (useTopNav && showNavigationBar) ||
                  onBackTap != null)
              ? DeepCloudTitleBar(
                  onMenuTap: onMenuTap ?? onBrandTap,
                  onBrandTap: onBrandTap,
                  brandTooltip: brandTooltip,
                  title: title,
                  onBackTap: onBackTap,
                  showSearch: showSearch,
                  showMenuButton: showMenuButton || (useTopNav && showNavigationBar),
                  searchPlaceholder: searchPlaceholder,
                  onSearchTap: onSearchTap,
                  immersiveOverlay: extendBodyBehindTitleBar,
                  isScrolledOverHero: isScrolledOverHero,
                  navItems: (useTopNav && showNavigationBar) ? _toTitleBarNavItems() : const [],
                  selectedNavIndex: currentIndex,
                  onNavSelected: (useTopNav && showNavigationBar) ? onNavigationChanged : null,
                )
              : null);
      if (useTopNav) {
        return Scaffold(
          drawer: drawer,
          floatingActionButton: floatingActionButton,
          body: SafeArea(
            top: !extendBodyBehindTitleBar,
            left: !extendBodyBehindTitleBar,
            right: !extendBodyBehindTitleBar,
            bottom: false,
            child: Column(
              children: [
                if (extendBodyBehindTitleBar && tabletTitleBar != null)
                  Expanded(
                    child: TvFocusOverlay(body: body, overlay: tabletTitleBar),
                  )
                else ...[
                  if (tabletTitleBar != null) tabletTitleBar,
                  Expanded(child: body),
                ],
              ],
            ),
          ),
        );
      }
      return Scaffold(
        drawer: drawer,
        floatingActionButton: floatingActionButton,
        body: SafeArea(
          bottom: false,
          child: Row(
            children: [
              _buildNavigationRail(context, theme),
              const VerticalDivider(width: 1, thickness: 1),
              Expanded(
                child: Column(
                  children: [
                    if (tabletTitleBar != null) tabletTitleBar,
                    Expanded(child: body),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (!showTitleBar &&
        !showNavigationBar &&
        onBackTap == null &&
        appBar == null) {
      return Scaffold(
          drawer: drawer,
          floatingActionButton: floatingActionButton,
          body: body);
    }
    final shouldOverlayTitleBar = showTitleBar && extendBodyBehindTitleBar;
    final useTopNavDesktop = useTopBarNavigation || shouldOverlayTitleBar;
    final effectiveTitleBar = appBar ??
        DeepCloudTitleBar(
          onMenuTap: onMenuTap ?? onBrandTap,
          onBrandTap: onBrandTap,
          brandTooltip: brandTooltip,
          title: title,
          onBackTap: onBackTap,
          showSearch: showSearch,
          showMenuButton:
              showMenuButton || (useTopNavDesktop && showNavigationBar),
          searchPlaceholder: searchPlaceholder,
          onSearchTap: onSearchTap,
          immersiveOverlay: shouldOverlayTitleBar,
          isScrolledOverHero: isScrolledOverHero,
          navItems: (useTopNavDesktop && showNavigationBar)
              ? _toTitleBarNavItems()
              : const [],
          selectedNavIndex: currentIndex,
          onNavSelected: (useTopNavDesktop && showNavigationBar)
              ? onNavigationChanged
              : null,
        );
    return Scaffold(
      drawer: drawer,
      floatingActionButton: floatingActionButton,
      body: LayoutBuilder(
        builder: (context, constraints) {
          // 极端高度保护：当桌面窗口处于刚拉起初始化、极度压扁或超小视口 (如高度不足 60px) 时，
          // 使用零滚动容器安全承载，杜绝任何 RenderFlex 溢出断言崩溃
          if (constraints.maxHeight < 60) {
            return SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              child: SizedBox(height: 60, child: effectiveTitleBar),
            );
          }
          if (useTopNavDesktop) {
            if (shouldOverlayTitleBar) {
              return TvFocusOverlay(body: body, overlay: effectiveTitleBar);
            }
            return Column(children: [effectiveTitleBar, Expanded(child: body)]);
          }
          return Column(
            children: [
              effectiveTitleBar,
              Expanded(
                child: Row(
                  children: [
                    _buildNavigationRail(context, theme),
                    const VerticalDivider(width: 1, thickness: 1),
                    Expanded(
                      child: Column(
                        children: [
                          Expanded(child: body),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 构建侧边 NavigationRail 导航栏
  Widget _buildNavigationRail(BuildContext context, ThemeData theme) {
    final glass = AppearanceConfigService.instance.liquidGlassEnabled;
    final rail = NavigationRail(
      selectedIndex: currentIndex,
      onDestinationSelected: onNavigationChanged,
      labelType: NavigationRailLabelType.all,
      backgroundColor: glass ? Colors.transparent : theme.colorScheme.surface,
      leading: Padding(
        padding: const EdgeInsets.only(top: 8, bottom: 12),
        child: Tooltip(
          message: brandTooltip ?? '小程序负一屏',
          child: Material(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(11),
            child: InkWell(
              borderRadius: BorderRadius.circular(11),
              onTap: onBrandTap,
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: theme.colorScheme.primary.withOpacity(0.25),
                    width: 0.8,
                  ),
                ),
                child: Icon(
                  Icons.dashboard_customize_rounded,
                  size: 18,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ),
        ),
      ),
      destinations: destinations.map((item) {
        return NavigationRailDestination(
          icon: Icon(item.icon),
          selectedIcon: Icon(item.selectedIcon),
          label: Text(item.label),
        );
      }).toList(),
    );
    if (!glass) return rail;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(
          sigmaX: LiquidGlassStyle.barBlurSigma,
          sigmaY: LiquidGlassStyle.barBlurSigma,
        ),
        child: DecoratedBox(
          decoration: LiquidGlassStyle.chromeDecoration(
            brightness: theme.brightness,
            accent: theme.colorScheme.primary,
            fallbackColor: Colors.transparent,
            liquidGlass: true,
          ),
          child: rail,
        ),
      ),
    );
  }
}
