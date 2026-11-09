import 'package:flutter/material.dart';
import '../../core/device/device_profile.dart';
import 'tv_focusable_card.dart';
import 'global_audio_bar.dart';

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

  const AdaptiveScaffold({
    super.key,
    required this.currentIndex,
    required this.onNavigationChanged,
    required this.destinations,
    required this.body,
    this.appBar,
    this.floatingActionButton,
    this.drawer,
  });

  @override
  Widget build(BuildContext context) {
    final isCompact = DeviceProfile.isCompact(context);
    final isTv = DeviceProfile.isTv(context);

    // 1. 手机紧凑屏：标准 Material 3 底部导航栏 (带常驻音频条与精致顶部微边框)
    if (isCompact && !isTv) {
      return Scaffold(
        appBar: appBar,
        drawer: drawer,
        body: body,
        floatingActionButton: floatingActionButton,
        bottomNavigationBar: Column(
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
    }

    // 2. TV 端：左侧常驻大图标遥控器焦点栏
    if (isTv) {
      return Scaffold(
        appBar: appBar,
        drawer: drawer,
        body: Row(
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
      );
    }

    // 3. 平板 / 折叠屏 / 桌面端：标准 NavigationRail 侧边栏
    return Scaffold(
      appBar: appBar,
      drawer: drawer,
      floatingActionButton: floatingActionButton,
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: currentIndex,
            onDestinationSelected: onNavigationChanged,
            labelType: NavigationRailLabelType.all,
            destinations: destinations.map((item) {
              return NavigationRailDestination(
                icon: Icon(item.icon),
                selectedIcon: Icon(item.selectedIcon),
                label: Text(item.label),
              );
            }).toList(),
          ),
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
    );
  }

  /// 构建专为电视遥控器设计的侧边栏
  Widget _buildTvSideBar(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 108,
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 8),
      child: Column(
        children: [
          // DeepCloud Logo / 徽标
          Icon(
            Icons.cloud_sync_outlined,
            size: 36,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(height: 32),
          // 导航按钮列表
          Expanded(
            child: ListView.separated(
              itemCount: destinations.length,
              separatorBuilder: (_, __) => const SizedBox(height: 16),
              itemBuilder: (ctx, index) {
                final item = destinations[index];
                final isSelected = index == currentIndex;
                return TvFocusable(
                  onTap: () => onNavigationChanged(index),
                  borderRadius: BorderRadius.circular(16),
                  scaleMultiplier: 1.08,
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? theme.colorScheme.primaryContainer
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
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
