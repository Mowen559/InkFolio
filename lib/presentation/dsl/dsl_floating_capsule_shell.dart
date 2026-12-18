import 'package:flutter/material.dart';
import '../../core/config/appearance_config_service.dart';
import '../components/tv_focusable_card.dart';
import '../theme/liquid_glass_style.dart';
import 'dsl_icon_or_image.dart';

/// 移动端悬浮胶囊导览壳（`SidebarShell(variant: "floating-capsule")`）：
/// 全出血视口 + 底部居中悬浮毛玻璃药丸（主导航）+ 右侧独立圆形搜索钮。
class DslFloatingCapsuleMobileShell extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  final String activeValue;
  final bool loading;
  final ScrollController? scrollController;
  final FocusNode stageFocusNode;
  final Widget child;
  final IconData Function(String? icon) resolveIcon;
  final void Function(String value, String label) onSelect;

  const DslFloatingCapsuleMobileShell({
    super.key,
    required this.items,
    required this.activeValue,
    required this.loading,
    required this.scrollController,
    required this.stageFocusNode,
    required this.child,
    required this.resolveIcon,
    required this.onSelect,
  });

  Widget _glassPill({
    required BuildContext context,
    required BorderRadius borderRadius,
    EdgeInsetsGeometry? padding,
    double? width,
    double? height,
    required Widget child,
  }) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final glass = AppearanceConfigService.instance.liquidGlassEnabled;
    final fallbackBg = isDark
        ? const Color(0xFF1A2236).withOpacity(0.94)
        : Colors.white.withOpacity(0.96);
    final fallbackBorder = Border.all(
      color: isDark ? Colors.white.withOpacity(0.14) : Colors.black.withOpacity(0.06),
      width: 0.8,
    );
    return LiquidGlassStyle.wrapFrosted(
      enabled: glass,
      borderRadius: borderRadius,
      sigma: LiquidGlassStyle.pillBlurSigma,
      width: width,
      height: height,
      padding: padding,
      decoration: LiquidGlassStyle.chromeDecoration(
        brightness: theme.brightness,
        accent: theme.colorScheme.primary,
        borderRadius: borderRadius,
        fallbackColor: fallbackBg,
        fallbackBorder: glass ? null : fallbackBorder,
        liquidGlass: glass,
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final accent = theme.colorScheme.primary;
    final searchItem = items.cast<Map<String, dynamic>?>().firstWhere(
          (it) => '${it?['value'] ?? ''}' == 'search',
          orElse: () => null,
        );
    final dockItems = items.where((it) => '${it['value'] ?? ''}' != 'search').toList(growable: false);
    final viewPad = MediaQuery.viewPaddingOf(context);
    final size = MediaQuery.sizeOf(context);
    final isPhoneLandscape = size.shortestSide < 600 && size.width > size.height;
    final bottomSafe = viewPad.bottom;
    final topSafe = viewPad.top;
    final leftSafe = isPhoneLandscape ? viewPad.left : 0.0;
    final rightSafe = isPhoneLandscape ? viewPad.right : 0.0;
    final bottomReserve = isPhoneLandscape ? 78.0 : 96.0;
    final stagePadding = activeValue == 'home'
        ? EdgeInsets.fromLTRB(leftSafe, 0, rightSafe, bottomSafe + bottomReserve)
        : EdgeInsets.fromLTRB(14 + leftSafe, topSafe + (isPhoneLandscape ? 40 : 48), 14 + rightSafe, bottomSafe + bottomReserve);

    return Stack(
      fit: StackFit.expand,
      children: [
        Focus(
          focusNode: stageFocusNode,
          skipTraversal: true,
          child: SingleChildScrollView(
            controller: scrollController,
            physics: const AlwaysScrollableScrollPhysics(),
            padding: stagePadding,
            child: child,
          ),
        ),
        if (loading)
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: LinearProgressIndicator(minHeight: 2, backgroundColor: Colors.transparent),
          ),
        if (items.length > 1)
          Positioned(
            left: 16 + leftSafe,
            right: 16 + rightSafe,
            bottom: bottomSafe + (isPhoneLandscape ? 8 : 12),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (dockItems.isNotEmpty)
                  Flexible(
                    child: _glassPill(
                      context: context,
                      borderRadius: BorderRadius.circular(999),
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          for (final it in dockItems)
                            _buildDockItem(context, it, theme: theme, accent: accent),
                        ],
                      ),
                    ),
                  ),
                if (searchItem != null) ...[
                  const SizedBox(width: 10),
                  _buildSearchCircle(context, searchItem, theme: theme, accent: accent),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildDockItem(
    BuildContext context,
    Map<String, dynamic> it, {
    required ThemeData theme,
    required Color accent,
  }) {
    final val = '${it['value'] ?? ''}';
    final label = '${it['label'] ?? val}';
    final selected = val == activeValue;
    final isDark = theme.brightness == Brightness.dark;
    final rawIcon = it['icon']?.toString();
    final color = selected
        ? accent
        : (isDark ? Colors.white.withOpacity(0.78) : const Color(0xFF1F2937));
    final pillFill = selected
        ? (isDark ? Colors.white.withOpacity(0.14) : Colors.black.withOpacity(0.065))
        : Colors.transparent;

    return TvFocusable(
      scaleMultiplier: 1.04,
      borderRadius: BorderRadius.circular(999),
      onTap: () => onSelect(val, label),
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: pillFill,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DslIconOrImage(rawIcon: rawIcon, fallbackIcon: resolveIcon(rawIcon), size: 20, color: color),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: color,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchCircle(
    BuildContext context,
    Map<String, dynamic> searchItem, {
    required ThemeData theme,
    required Color accent,
  }) {
    final val = '${searchItem['value'] ?? 'search'}';
    final label = '${searchItem['label'] ?? '搜索'}';
    final selected = val == activeValue;
    return TvFocusable(
      scaleMultiplier: 1.05,
      borderRadius: BorderRadius.circular(999),
      onTap: () => onSelect(val, label),
      builder: (_, __) => _glassPill(
        context: context,
        width: 52,
        height: 52,
        borderRadius: BorderRadius.circular(999),
        child: Center(
          child: Icon(
            Icons.search_rounded,
            size: 22,
            color: selected ? accent : theme.colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}

/// 顶部悬浮标识包裹器：供 `Row(floatingTop: true)` 在移动端指示父 `Column` 将其浮层化。
class DslFloatingTopTag extends StatelessWidget {
  final Widget child;
  const DslFloatingTopTag({super.key, required this.child});
  @override
  Widget build(BuildContext context) => child;
}

/// 顶部悬浮操作层（当 `Column` 首节点为 `floatingTop: true` 时在移动端叠放于次节点上方安全区）。
class DslFloatingTopOverlayColumn extends StatelessWidget {
  final Widget floatingTop;
  final Widget body;

  const DslFloatingTopOverlayColumn({
    super.key,
    required this.floatingTop,
    required this.body,
  });

  @override
  Widget build(BuildContext context) {
    final topSafe = MediaQuery.viewPaddingOf(context).top;
    return Stack(
      children: [
        body,
        Positioned(
          top: topSafe + 8,
          left: 14,
          right: 14,
          child: floatingTop,
        ),
      ],
    );
  }
}
