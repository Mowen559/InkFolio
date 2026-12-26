import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/config/appearance_config_service.dart';
import '../../core/device/deep_breakpoints.dart';
import '../../core/device/device_profile.dart';
import '../../core/window/window_service.dart';
import '../components/tv_focusable_card.dart';
import '../theme/deep_ui_tokens.dart';
import '../theme/liquid_glass_style.dart';
import 'dsl_floating_capsule_shell.dart';
import 'dsl_floating_toolbar.dart';
import 'dsl_icon_or_image.dart';
export 'dsl_editorial_theme_scope.dart';
export 'dsl_shell_window_bar.dart';

/// 自由可复用应用外壳容器（左侧分组导航 + 底部固定入口 + 右侧自由画布 + 移动端底栏降级 + TV 遥控器接力寻焦）
class DslSidebarShell extends StatefulWidget {
  final String brandTitle;
  final String activeValue;
  final List<Map<String, dynamic>> sections;
  final List<Map<String, dynamic>> footerItems;
  final double sidebarWidth;
  final bool loading;
  final ScrollController? scrollController;
  final Widget child;
  final FocusNode stageFocusNode;
  final void Function(String value, String label) onSelect;
  final String variant;

  const DslSidebarShell({
    super.key,
    required this.brandTitle,
    required this.activeValue,
    required this.sections,
    required this.footerItems,
    required this.sidebarWidth,
    required this.loading,
    required this.child,
    required this.stageFocusNode,
    required this.onSelect,
    this.scrollController,
    this.variant = 'standard',
  });

  @override
  State<DslSidebarShell> createState() => _DslSidebarShellState();
}

class _DslSidebarShellState extends State<DslSidebarShell> {
  final List<FocusNode> _navNodes = [];
  final DslStageFocusController _stageFocusCtrl = DslStageFocusController();

  void _focusSelectedNav() {
    final items = _flatItems;
    final idx = items.indexWhere((e) => '${e['value'] ?? ''}' == widget.activeValue);
    final safeIdx = (idx >= 0 && idx < _navNodes.length) ? idx : 0;
    if (_navNodes.isNotEmpty) _navNodes[safeIdx].requestFocus();
  }

  List<Map<String, dynamic>> get _flatItems {
    final all = <Map<String, dynamic>>[];
    for (final s in widget.sections) {
      final items = s['items'];
      if (items is List) {
        all.addAll(items.whereType<Map>().map((e) => Map<String, dynamic>.from(e)));
      }
    }
    all.addAll(widget.footerItems);
    return all;
  }

  @override
  void initState() {
    super.initState();
    _syncNodes(_flatItems.length);
  }

  @override
  void didUpdateWidget(covariant DslSidebarShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncNodes(_flatItems.length);
  }

  void _syncNodes(int count) {
    while (_navNodes.length < count) {
      _navNodes.add(FocusNode());
    }
    while (_navNodes.length > count) {
      _navNodes.removeLast().dispose();
    }
  }

  @override
  void dispose() {
    for (final n in _navNodes) {
      n.dispose();
    }
    super.dispose();
  }

  static IconData _resolveIcon(String? key) {
    switch (key?.trim()) {
      case 'search':
        return Icons.search_rounded;
      case 'home':
        return Icons.smart_display_rounded;
      case 'tune':
        return Icons.tune_rounded;
      case 'local_fire_department':
        return Icons.local_fire_department_rounded;
      case 'favorite':
        return Icons.favorite_rounded;
      case 'tracking':
        return Icons.bookmark_added_rounded;
      case 'history':
        return Icons.watch_later_rounded;
      case 'source':
        return Icons.inbox_rounded;
      case 'settings':
        return Icons.settings_rounded;
      case 'cloud':
        return Icons.cloud_queue_rounded;
      case 'widgets':
        return Icons.widgets_rounded;
      case 'badge':
        return Icons.emoji_events_rounded;
      case 'layers':
        return Icons.layers_rounded;
      case 'network':
        return Icons.hub_rounded;
      case 'live':
        return Icons.live_tv_rounded;
      case 'movie':
        return Icons.movie_rounded;
      case 'tv':
        return Icons.tv_rounded;
      case 'folder':
        return Icons.folder_rounded;
      case 'auto_awesome':
      case 'tmdb':
        return Icons.auto_awesome_rounded;
      case 'key':
        return Icons.vpn_key_rounded;
      case 'list':
        return Icons.playlist_play_rounded;
      case 'palette':
        return Icons.palette_rounded;
      case 'play':
        return Icons.play_circle_rounded;
      case 'chart':
      case 'dashboard':
        return Icons.bar_chart_rounded;
      case 'nav':
      case 'breadcrumb':
        return Icons.alt_route_rounded;
      default:
        return Icons.circle_outlined;
    }
  }

  void _focusStageFirstTarget() {
    if (_stageFocusCtrl.focusToolbar != null) {
      _stageFocusCtrl.focusToolbar!();
      return;
    }
    if (_stageFocusCtrl.focusGrid != null) {
      _stageFocusCtrl.focusGrid!();
      return;
    }
    for (final desc in widget.stageFocusNode.descendants) {
      if (desc != widget.stageFocusNode && desc.canRequestFocus && !desc.skipTraversal) {
        desc.requestFocus();
        return;
      }
    }
    widget.stageFocusNode.requestFocus();
  }

  Widget _buildNavItem(BuildContext context, Map<String, dynamic> item, int flatIdx, {bool compact = false}) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);
    final val = '${item['value'] ?? ''}';
    final label = '${item['label'] ?? val}';
    final selected = val == widget.activeValue;
    final accent = theme.colorScheme.primary;
    final activeBg = accent.withOpacity(isDark ? 0.20 : 0.11);
    final rawIconStr = item['icon']?.toString();
    final icon = _resolveIcon(rawIconStr);

    return TvFocusable(
      focusNode: flatIdx < _navNodes.length ? _navNodes[flatIdx] : null,
      autoFocus: isTv && (selected || flatIdx == 0),
      scaleMultiplier: (!isTv || compact) ? 1.0 : 1.02,
      borderRadius: BorderRadius.circular(12),
      showFocusBorder: isTv,
      showFocusShadow: isTv,
      focusBorderColor: accent,
      onTap: () {
        if (flatIdx < _navNodes.length) _navNodes[flatIdx].requestFocus();
        widget.onSelect(val, label);
      },
      onCustomKeyEvent: (node, event) {
        if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
          _focusStageFirstTarget();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowUp && flatIdx > 0) {
          _navNodes[flatIdx - 1].requestFocus();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowDown && flatIdx + 1 < _navNodes.length) {
          _navNodes[flatIdx + 1].requestFocus();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      builder: (_, focused) {
        final tvFocused = isTv && focused;
        final highlight = selected || tvFocused;
        if (compact) {
          return Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 4),
            alignment: Alignment.center,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
                  decoration: BoxDecoration(
                    color: selected ? activeBg : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: DslIconOrImage(rawIcon: rawIconStr, fallbackIcon: icon, size: 19, color: highlight ? accent : theme.hintColor),
                ),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: highlight ? accent : theme.hintColor,
                  ),
                ),
              ],
            ),
          );
        }
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? activeBg : (tvFocused ? theme.dividerColor.withOpacity(0.5) : Colors.transparent),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              DslIconOrImage(
                rawIcon: rawIconStr,
                fallbackIcon: icon,
                size: 18,
                color: selected ? accent : theme.colorScheme.onSurface.withOpacity(0.76),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected ? accent : theme.colorScheme.onSurface.withOpacity(0.86),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _glassChrome(
    ThemeData theme, {
    double? width,
    double? height,
    EdgeInsetsGeometry? padding,
    AlignmentGeometry? alignment,
    required Border border,
    required Widget child,
  }) {
    final glass = AppearanceConfigService.instance.liquidGlassEnabled;
    final box = Container(
      width: width,
      height: height,
      padding: padding,
      alignment: alignment,
      decoration: LiquidGlassStyle.chromeDecoration(
        brightness: theme.brightness,
        accent: theme.colorScheme.primary,
        fallbackColor: DeepUiTokens.of(context).surface,
        fallbackBorder: border,
        liquidGlass: glass,
      ),
      child: child,
    );
    return glass
        ? ClipRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: LiquidGlassStyle.barBlurSigma, sigmaY: LiquidGlassStyle.barBlurSigma),
              child: box,
            ),
          )
        : box;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppearanceConfigService.instance,
      builder: (context, _) => _buildShell(context),
    );
  }

  Widget _buildShell(BuildContext context) {
    _stageFocusCtrl.focusSidebar = _focusSelectedNav;
    final theme = Theme.of(context);
    final mediaSize = MediaQuery.sizeOf(context);
    final isPhoneLandscape = !DeviceProfile.isTv(context) &&
        !DeviceProfile.isDesktop(context) &&
        mediaSize.shortestSide < 600 &&
        mediaSize.width > mediaSize.height;
    final isWide = !isPhoneLandscape && (DeepBreakpoints.canSplitColumns(mediaSize.width) || DeviceProfile.isTv(context));
    final topPad = isWide
        ? ((DeviceProfile.isDesktop(context) && WindowService.isWindows && !DeviceProfile.isTv(context)) ? 38.0 : 22.0)
        : 12.0;
    final items = _flatItems;
    if (!isWide && widget.variant == 'floating-capsule') {
      return DslFloatingCapsuleMobileShell(
        items: items,
        activeValue: widget.activeValue,
        loading: widget.loading,
        scrollController: widget.scrollController,
        stageFocusNode: widget.stageFocusNode,
        resolveIcon: _resolveIcon,
        onSelect: widget.onSelect,
        child: widget.child,
      );
    }
    var cursor = 0;

    final stageBody = DslStageFocusScope(
      controller: _stageFocusCtrl,
      child: Stack(
        children: [
          Focus(
            focusNode: widget.stageFocusNode,
            skipTraversal: true,
            child: SingleChildScrollView(
              controller: widget.scrollController,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.fromLTRB(isWide ? 28 : 14, topPad, isWide ? 28 : 14, 36),
              child: widget.child,
            ),
          ),
          if (widget.loading)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: LinearProgressIndicator(minHeight: 2, backgroundColor: Colors.transparent, color: theme.colorScheme.primary),
            ),
        ],
      ),
    );

    if (!isWide) {
      return Column(
        children: [
          _glassChrome(
            theme,
            height: 46,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            border: Border(bottom: BorderSide(color: theme.dividerColor, width: 0.8)),
            alignment: Alignment.centerLeft,
            child: Text(widget.brandTitle, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
          ),
          Expanded(child: stageBody),
          if (items.length > 1)
            _glassChrome(
              theme,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              border: Border(top: BorderSide(color: theme.dividerColor, width: 0.8)),
              child: SafeArea(
              top: false,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  if (items.length <= 5) {
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: [
                        for (var i = 0; i < items.length; i++) Expanded(child: _buildNavItem(context, items[i], i, compact: true)),
                      ],
                    );
                  }
                  final itemW = (constraints.maxWidth / items.length).clamp(56.0, 88.0);
                  return SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (var i = 0; i < items.length; i++) SizedBox(width: itemW, child: _buildNavItem(context, items[i], i, compact: true)),
                      ],
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _glassChrome(
          theme,
          width: widget.sidebarWidth,
          border: Border(right: BorderSide(color: theme.dividerColor, width: 0.8)),
          padding: const EdgeInsets.fromLTRB(12, 20, 12, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 10, 18),
                child: Text(
                  widget.brandTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: theme.colorScheme.onSurface),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final sec in widget.sections) ...[
                        if ((sec['title']?.toString() ?? '').isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 14, 12, 6),
                            child: Text(
                              sec['title'].toString(),
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: theme.hintColor),
                            ),
                          ),
                        if (sec['items'] is List)
                          for (final raw in (sec['items'] as List).whereType<Map>())
                            Padding(
                              padding: const EdgeInsets.only(bottom: 3),
                              child: _buildNavItem(context, Map<String, dynamic>.from(raw), cursor++),
                            ),
                      ],
                    ],
                  ),
                ),
              ),
              if (widget.footerItems.isNotEmpty) ...[
                Divider(height: 16, color: theme.dividerColor),
                for (final f in widget.footerItems) _buildNavItem(context, f, cursor++),
              ],
            ],
          ),
        ),
        Expanded(child: stageBody),
      ],
    );
  }
}
