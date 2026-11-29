import 'dart:ui' show ImageFilter;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/config/appearance_config_service.dart';
import '../../core/device/device_profile.dart';
import '../../core/window/window_service.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_floating_toolbar.dart';
export 'dsl_editorial_theme_scope.dart';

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
    switch (key) {
      case 'search':
        return Icons.search_rounded;
      case 'home':
        return Icons.smart_display_rounded;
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
    final val = '${item['value'] ?? ''}';
    final label = '${item['label'] ?? val}';
    final selected = val == widget.activeValue;
    final accent = theme.colorScheme.primary;
    final activeBg = isDark ? accent.withOpacity(0.20) : const Color(0xFFFDE8EC);
    final icon = _resolveIcon(item['icon']?.toString());

    return TvFocusable(
      focusNode: flatIdx < _navNodes.length ? _navNodes[flatIdx] : null,
      autoFocus: selected || flatIdx == 0,
      scaleMultiplier: compact ? 1.0 : 1.02,
      borderRadius: BorderRadius.circular(12),
      showFocusBorder: true,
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
        final highlight = selected || focused;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: EdgeInsets.symmetric(horizontal: compact ? 10 : 12, vertical: compact ? 7 : 9),
          decoration: BoxDecoration(
            color: selected ? activeBg : (focused ? theme.dividerColor.withOpacity(0.5) : Colors.transparent),
            borderRadius: BorderRadius.circular(12),
          ),
          child: compact
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 19, color: highlight ? accent : theme.hintColor),
                    const SizedBox(height: 2),
                    Text(label, style: TextStyle(fontSize: 10.5, fontWeight: selected ? FontWeight.w700 : FontWeight.w500, color: highlight ? accent : theme.colorScheme.onSurface)),
                  ],
                )
              : Row(
                  children: [
                    Icon(icon, size: 18, color: selected ? accent : theme.colorScheme.onSurface.withOpacity(0.8)),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected ? accent : theme.colorScheme.onSurface.withOpacity(0.88),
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
      decoration: BoxDecoration(color: glass ? theme.cardColor.withOpacity(0.72) : theme.cardColor, border: border),
      child: child,
    );
    return glass ? ClipRect(child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16), child: box)) : box;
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
    final isWide = MediaQuery.sizeOf(context).width >= 720 || DeviceProfile.isTv(context);
    final topPad = isWide
        ? ((DeviceProfile.isDesktop(context) && WindowService.isWindows && !DeviceProfile.isTv(context)) ? 38.0 : 22.0)
        : 12.0;
    final items = _flatItems;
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

/// 独立 App-Shell 桌面顶部极简窗口控制浮条（仅 Windows 桌面呈现 - □ × 与轻量切规则开关；TV/手机严格隐藏窗口按钮）
class DslShellWindowBar extends StatelessWidget {
  final VoidCallback? onOpenRuleDrawer;

  const DslShellWindowBar({super.key, this.onOpenRuleDrawer});

  @override
  Widget build(BuildContext context) {
    final isDesktop = DeviceProfile.isDesktop(context);
    final isTv = DeviceProfile.isTv(context);
    final isWin = isDesktop && WindowService.isWindows;
    if (!isWin && onOpenRuleDrawer == null) return const SizedBox.shrink();
    if (isTv && onOpenRuleDrawer == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: 36,
      child: Row(
        children: [
          if (isWin)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanStart: (_) => WindowService.startDragging(),
                onDoubleTap: WindowService.maximize,
                child: const SizedBox.expand(),
              ),
            )
          else
            const Spacer(),
          if (onOpenRuleDrawer != null)
            Tooltip(
              message: '切换墨海其他小程序',
              child: Padding(
                padding: const EdgeInsets.only(right: 4),
                child: TvFocusable(
                  scaleMultiplier: 1.05,
                  borderRadius: BorderRadius.circular(999),
                  onTap: onOpenRuleDrawer,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: theme.cardColor.withOpacity(0.72),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: theme.dividerColor, width: 0.8),
                    ),
                    child: Icon(Icons.apps_rounded, size: 15, color: theme.colorScheme.onSurface.withOpacity(0.72)),
                  ),
                ),
              ),
            ),
          if (isWin) ...[
            const _ShellCaptionBtn(icon: Icons.remove_rounded, tooltip: '最小化', onTap: WindowService.minimize),
            const _ShellCaptionBtn(icon: Icons.crop_square_rounded, tooltip: '最大化', onTap: WindowService.maximize),
            const _ShellCaptionBtn(icon: Icons.close_rounded, tooltip: '关闭', isClose: true, onTap: WindowService.close),
          ],
        ],
      ),
    );
  }
}

class _ShellCaptionBtn extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool isClose;

  const _ShellCaptionBtn({required this.icon, required this.tooltip, required this.onTap, this.isClose = false});

  @override
  State<_ShellCaptionBtn> createState() => _ShellCaptionBtnState();
}

class _ShellCaptionBtnState extends State<_ShellCaptionBtn> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bg = _hovered ? (widget.isClose ? const Color(0xFFE81123) : theme.dividerColor) : Colors.transparent;
    final fg = _hovered && widget.isClose ? Colors.white : theme.colorScheme.onSurface.withOpacity(0.78);
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(width: 38, height: 34, color: bg, alignment: Alignment.center, child: Icon(widget.icon, size: 15, color: fg)),
      ),
    );
  }
}
