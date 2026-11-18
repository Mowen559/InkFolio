import 'package:flutter/material.dart';
import '../../core/device/device_profile.dart';
import 'tv_focusable_card.dart';
import 'global_audio_bar.dart';
import 'deep_cloud_title_bar.dart';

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
  });

  @override
  Widget build(BuildContext context) {
    final formFactor = DeviceProfile.getFormFactor(context);
    final isDesktop = formFactor == DeviceFormFactor.desktop;
    final isTv = formFactor == DeviceFormFactor.tv;
    final isTablet = formFactor == DeviceFormFactor.tablet;
    final isCompact = DeviceProfile.isCompact(context);

    // 1. 手机紧凑屏：标准原生移动沉浸体验 (纯主页保留红框顶栏；其余子页面/二级页面完全不占位)
    if (!isDesktop && !isTv && !isTablet && (formFactor == DeviceFormFactor.phone || isCompact)) {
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
                )
              : null);
      return Scaffold(
        appBar: phoneTitleBar,
        drawer: drawer,
        body: body,
        floatingActionButton: floatingActionButton,
        bottomNavigationBar: LayoutBuilder(
          builder: (context, constraints) {
            // 极端紧凑高度与软键盘挤压保护：若可用垂直高度极度受限，优雅降级，彻底杜绝 RenderFlex overflow
            if (constraints.maxHeight < 50) {
              return const SizedBox.shrink();
            }
            return SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const GlobalAudioBar(),
                  Container(
                    decoration: BoxDecoration(
                      border: Border(
                        top: BorderSide(
                          color: Theme.of(context).dividerColor.withOpacity(0.08),
                          width: 0.8,
                        ),
                      ),
                    ),
                    child: NavigationBar(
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
                  ),
                ],
              ),
            );
          },
        ),
      );
    }

    // 2. TV 端：全景大屏沉浸顶栏 + 左侧遥控器焦点栏
    if (isTv) {
      final effectiveTitleBar = appBar ??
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
                child: SizedBox(height: 60, child: effectiveTitleBar ?? const SizedBox.shrink()),
              );
            }
            return Column(
              children: [
                if (effectiveTitleBar != null) effectiveTitleBar,
                Expanded(
                  child: Row(
                    children: [
                      _buildTvSideBar(context),
                      const VerticalDivider(width: 1, thickness: 1),
                      Expanded(
                        child: Column(
                          children: [
                            Expanded(child: body),
                            const GlobalAudioBar(),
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

    // 3. 平板电脑 (Pad / Tablet)：现代化大屏触控交互 (左侧 NavigationRail + 右侧主内容视口)
    // 严格规范：Pad 属于移动触控设备形态，绝不横贯 PC 桌面无边框标题栏与窗口控制按钮
    final theme = Theme.of(context);
    if (isTablet) {
      final tabletTitleBar = appBar ??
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
                )
              : null);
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
                    const GlobalAudioBar(),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 4. PC 桌面端 (Windows / macOS / Linux)：全宽通栏沉浸式顶栏 + NavigationRail 侧边栏
    // 仅在真正的 PC 桌面窗口形态下展示无边框顶栏 (提供窗口拖拽、双击最大化与无边框控制按钮)
    final effectiveTitleBar = appBar ??
        DeepCloudTitleBar(
          onMenuTap: onMenuTap ?? onBrandTap,
          onBrandTap: onBrandTap,
          brandTooltip: brandTooltip,
          title: title,
          onBackTap: onBackTap,
          showSearch: showSearch,
          showMenuButton: showMenuButton,
          searchPlaceholder: searchPlaceholder,
          onSearchTap: onSearchTap,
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
              child: SizedBox(
                height: 60,
                child: effectiveTitleBar,
              ),
            );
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
                          const GlobalAudioBar(),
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
    return NavigationRail(
      selectedIndex: currentIndex,
      onDestinationSelected: onNavigationChanged,
      labelType: NavigationRailLabelType.all,
      backgroundColor: theme.colorScheme.surface,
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
  }

  /// 构建专为电视遥控器设计的侧边栏
  Widget _buildTvSideBar(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 100,
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          // DeepCloud Logo / 徽标（支持遥控器焦点与点击呼出负一屏）
          TvFocusable(
            onTap: onBrandTap,
            borderRadius: BorderRadius.circular(11),
            scaleMultiplier: 1.08,
            child: Tooltip(
              message: brandTooltip ?? '小程序负一屏',
              child: ClipRRect(
                borderRadius: BorderRadius.circular(11),
                child: Image.asset(
                  'assets/images/brand_icon.png',
                  width: 42,
                  height: 42,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Icon(
                    Icons.cloud_sync_outlined,
                    size: 36,
                    color: theme.colorScheme.primary,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 28),
          // 导航按钮列表 (显式 padding: EdgeInsets.zero 防止继承 TV 端 MediaQuery.padding 导致横向挤压歪斜)
          Expanded(
            child: ListView.separated(
              padding: EdgeInsets.zero,
              itemCount: destinations.length,
              separatorBuilder: (_, __) => const SizedBox(height: 14),
              itemBuilder: (ctx, index) {
                final item = destinations[index];
                final isSelected = index == currentIndex;
                return TvFocusable(
                  onTap: () => onNavigationChanged(index),
                  borderRadius: BorderRadius.circular(16),
                  scaleMultiplier: 1.06,
                  child: Container(
                    width: double.infinity,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? theme.colorScheme.primaryContainer
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Icon(
                          isSelected ? item.selectedIcon : item.icon,
                          color: isSelected
                              ? theme.colorScheme.onPrimaryContainer
                              : theme.colorScheme.onSurfaceVariant,
                          size: 26,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          item.label,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                            color: isSelected
                                ? theme.colorScheme.onPrimaryContainer
                                : theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
