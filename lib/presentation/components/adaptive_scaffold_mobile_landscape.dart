import 'package:flutter/material.dart';
import 'adaptive_scaffold.dart';
import 'deep_cloud_title_bar.dart';
import 'tv_focus_viewport.dart';
import 'tv_focusable_card.dart';

/// 手机横屏紧凑视口下的全局脚手架：将底部导航转为左侧窄导航轨，释放宝贵纵向空间
Widget buildPhoneLandscapeScaffold({
  required BuildContext context,
  required int currentIndex,
  required ValueChanged<int> onNavigationChanged,
  required List<AdaptiveNavigationItem> destinations,
  required Widget body,
  required PreferredSizeWidget? appBar,
  required Widget? floatingActionButton,
  required Widget? drawer,
  required VoidCallback? onBrandTap,
  required VoidCallback? onMenuTap,
  required VoidCallback? onSearchTap,
  required String? brandTooltip,
  required String? searchPlaceholder,
  required String? title,
  required VoidCallback? onBackTap,
  required bool showSearch,
  required bool showMenuButton,
  required bool showTitleBar,
  required bool extendBodyBehindTitleBar,
  required bool isScrolledOverHero,
  required bool showNavigationBar,
}) {
  final theme = Theme.of(context);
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
              immersiveOverlay: extendBodyBehindTitleBar,
              isScrolledOverHero: isScrolledOverHero,
            )
          : null);

  final Widget contentArea = extendBodyBehindTitleBar && effectiveTitleBar != null
      ? TvFocusOverlay(body: body, overlay: effectiveTitleBar)
      : Column(
          children: [
            if (effectiveTitleBar != null) effectiveTitleBar,
            Expanded(child: body),
          ],
        );

  if (!showNavigationBar || destinations.isEmpty) {
    return Scaffold(
      extendBodyBehindAppBar: extendBodyBehindTitleBar,
      appBar: appBar,
      drawer: drawer,
      floatingActionButton: floatingActionButton,
      body: contentArea,
    );
  }

  return Scaffold(
    drawer: drawer,
    floatingActionButton: floatingActionButton,
    body: SafeArea(
      top: !extendBodyBehindTitleBar,
      bottom: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxHeight < 60) {
            return const SizedBox.shrink();
          }
          final compactLabels = constraints.maxHeight >= 340;
          return Row(
            children: [
              _CompactLandscapeRail(
                theme: theme,
                currentIndex: currentIndex,
                onNavigationChanged: onNavigationChanged,
                destinations: destinations,
                compactLabels: compactLabels,
                onBrandTap: onBrandTap,
                brandTooltip: brandTooltip,
              ),
              const VerticalDivider(width: 1, thickness: 1),
              Expanded(child: contentArea),
            ],
          );
        },
      ),
    ),
  );
}

class _CompactLandscapeRail extends StatelessWidget {
  final ThemeData theme;
  final int currentIndex;
  final ValueChanged<int> onNavigationChanged;
  final List<AdaptiveNavigationItem> destinations;
  final bool compactLabels;
  final VoidCallback? onBrandTap;
  final String? brandTooltip;

  const _CompactLandscapeRail({
    required this.theme,
    required this.currentIndex,
    required this.onNavigationChanged,
    required this.destinations,
    required this.compactLabels,
    this.onBrandTap,
    this.brandTooltip,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 64,
      child: Material(
        color: theme.colorScheme.surface,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final minHeight = constraints.maxHeight.isFinite ? constraints.maxHeight : 0.0;
            return SingleChildScrollView(
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: minHeight),
                child: IntrinsicHeight(
                  child: NavigationRail(
                    selectedIndex: currentIndex.clamp(0, destinations.length - 1),
                    onDestinationSelected: onNavigationChanged,
                    minWidth: 64,
                    labelType: compactLabels
                        ? NavigationRailLabelType.all
                        : NavigationRailLabelType.none,
                    backgroundColor: theme.colorScheme.surface,
                    leading: Padding(
                      padding: const EdgeInsets.only(top: 6, bottom: 6),
                      child: Tooltip(
                        message: brandTooltip ?? '小程序负一屏',
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: onBrandTap,
                          child: Container(
                            width: 34,
                            height: 34,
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
                              size: 17,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    destinations: destinations
                        .map(
                          (item) => NavigationRailDestination(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            icon: Icon(item.icon, size: 20),
                            selectedIcon: Icon(item.selectedIcon, size: 20),
                            label: Text(item.label, style: const TextStyle(fontSize: 10.5)),
                          ),
                        )
                        .toList(growable: false),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

/// 构建专为电视遥控器设计的侧边栏
Widget buildAdaptiveTvSideBar({
  required BuildContext context,
  required int currentIndex,
  required ValueChanged<int> onNavigationChanged,
  required List<AdaptiveNavigationItem> destinations,
  VoidCallback? onBrandTap,
  String? brandTooltip,
}) {
  final theme = Theme.of(context);
  return Container(
    width: 100,
    color: theme.colorScheme.surface,
    padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 10),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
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
                    color: isSelected ? theme.colorScheme.primaryContainer : Colors.transparent,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Icon(
                        isSelected ? item.selectedIcon : item.icon,
                        color: isSelected ? theme.colorScheme.onPrimaryContainer : theme.colorScheme.onSurfaceVariant,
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
                          color: isSelected ? theme.colorScheme.onPrimaryContainer : theme.colorScheme.onSurfaceVariant,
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
