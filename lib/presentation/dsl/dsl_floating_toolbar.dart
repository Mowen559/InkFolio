import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/tv_focusable_card.dart';
import '../theme/deep_ui_tokens.dart';
import '../theme/liquid_glass_style.dart';
import 'dsl_atomic_and_cards.dart';
import 'dsl_icon_or_image.dart';

/// 自由壳舞台跨区域遥控器寻焦协调器（连接左侧导航 ⇄ 顶部浮动工具栏 ⇄ 下方网格）
class DslStageFocusController {
  VoidCallback? focusToolbar;
  VoidCallback? focusGrid;
  VoidCallback? focusSidebar;
}

class DslStageFocusScope extends InheritedWidget {
  final DslStageFocusController controller;

  const DslStageFocusScope({
    super.key,
    required this.controller,
    required super.child,
  });

  static DslStageFocusController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<DslStageFocusScope>()
      ?.controller;

  @override
  bool updateShouldNotify(covariant DslStageFocusScope oldWidget) =>
      oldWidget.controller != controller;
}

/// 浮动白色胶囊工具条（支持 TV 遥控器左右步进、下跳卡片网格、左键返回侧边栏）
class DslFloatingBar extends StatefulWidget {
  final List<Widget> children;

  const DslFloatingBar({super.key, required this.children});

  @override
  State<DslFloatingBar> createState() => _DslFloatingBarState();
}

class _DslFloatingBarState extends State<DslFloatingBar> {
  final FocusScopeNode _barScope = FocusScopeNode(debugLabel: 'floating_bar');

  @override
  void dispose() {
    _barScope.dispose();
    super.dispose();
  }

  List<FocusNode> _orderedChildNodes() {
    return _barScope.traversalDescendants
        .where((n) => n.canRequestFocus && !n.skipTraversal)
        .toList();
  }

  bool _focusFirst() {
    final nodes = _orderedChildNodes();
    if (nodes.isEmpty) return false;
    nodes.first.requestFocus();
    return true;
  }

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final nodes = _orderedChildNodes();
    if (nodes.isEmpty) return KeyEventResult.ignored;
    final curIdx = nodes.indexWhere((n) => n.hasPrimaryFocus || n.hasFocus);
    if (curIdx < 0) return KeyEventResult.ignored;

    if (key == LogicalKeyboardKey.arrowRight) {
      if (curIdx + 1 < nodes.length) {
        nodes[curIdx + 1].requestFocus();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (curIdx > 0) {
        nodes[curIdx - 1].requestFocus();
        return KeyEventResult.handled;
      }
      final ctrl = DslStageFocusScope.maybeOf(context);
      if (ctrl?.focusSidebar != null) {
        ctrl!.focusSidebar!();
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      final ctrl = DslStageFocusScope.maybeOf(context);
      if (ctrl?.focusGrid != null) {
        ctrl!.focusGrid!();
        return KeyEventResult.handled;
      }
      nodes[curIdx].focusInDirection(TraversalDirection.down);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = DslStageFocusScope.maybeOf(context);
    ctrl?.focusToolbar = _focusFirst;
    final theme = Theme.of(context);
    final tokens = DeepUiTokens.of(context);
    final pillRadius = BorderRadius.circular(999);
    final useGlass = tokens.liquidGlass || tokens.hasWallpaper;

    return FocusScope(
      node: _barScope,
      onKeyEvent: _handleKey,
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: LiquidGlassStyle.wrapFrosted(
          enabled: useGlass,
          borderRadius: pillRadius,
          sigma: LiquidGlassStyle.pillBlurSigma,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: LiquidGlassStyle.chromeDecoration(
            brightness: theme.brightness,
            accent: tokens.accent,
            borderRadius: pillRadius,
            fallbackColor: tokens.surfaceElevated,
            fallbackBorder: Border.all(
              color: tokens.borderSubtle.withOpacity(0.75),
              width: 0.6,
            ),
            liquidGlass: useGlass,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < widget.children.length; i++)
                FocusTraversalOrder(
                  order: NumericFocusOrder(i.toDouble()),
                  child: widget.children[i],
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 浮动工具条 & 操作按钮（聚焦时高亮背景、主色图标与边框轮廓）
class DslActionIconButton extends StatelessWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final String variant;
  final Map<String, dynamic>? item;
  final int? index;
  final DslActionCallback onTrigger;

  const DslActionIconButton({
    super.key,
    required this.node,
    required this.props,
    required this.variant,
    required this.item,
    required this.index,
    required this.onTrigger,
  });

  static IconData? _resolveIcon(String raw, String? label) {
    switch (raw.trim()) {
      case 'tune':
        return Icons.tune_rounded;
      case 'search':
        return Icons.search_rounded;
      case 'add':
        return Icons.add_rounded;
      case 'check':
        return Icons.check_circle_outline_rounded;
      case 'bolt':
        return Icons.monitor_heart_outlined;
      case 'play':
        return Icons.play_arrow_rounded;
      case 'pause':
        return Icons.pause_rounded;
      case 'skip_next':
        return Icons.skip_next_rounded;
      case 'skip_previous':
        return Icons.skip_previous_rounded;
      case 'refresh':
        return Icons.refresh_rounded;
      case 'headphones':
      case 'headset':
        return Icons.headphones_rounded;
      case 'live_tv':
      case 'tv':
        return Icons.live_tv_rounded;
      case 'groups':
      case 'group':
        return Icons.groups_2_outlined;
      case 'key':
      case 'vpn_key':
        return Icons.vpn_key_outlined;
      case 'copy':
      case 'content_copy':
        return Icons.copy_rounded;
      case 'share':
        return Icons.share_rounded;
      case 'sync':
        return Icons.sync_rounded;
      case 'power':
        return Icons.power_settings_new_rounded;
      case 'public':
        return Icons.public_rounded;
      case 'logout':
        return Icons.logout_rounded;
      case 'send':
        return Icons.send_rounded;
      case 'chat':
        return Icons.chat_bubble_outline_rounded;
      case 'favorite':
        return Icons.favorite_border_rounded;
      case 'calendar':
      case 'track':
      case 'schedule':
        return Icons.calendar_month_rounded;
      case 'bookmark':
        return Icons.bookmark_border_rounded;
      case 'download':
        return Icons.download_rounded;
      case 'sparkles':
      case 'tmdb':
      case 'auto_awesome':
        return Icons.auto_awesome_rounded;
      case 'local_fire_department':
        return Icons.local_fire_department_rounded;
      case 'movie':
        return Icons.movie_rounded;
      case 'folder':
        return Icons.folder_rounded;
      case 'settings':
        return Icons.settings_rounded;
      case 'open_in_full':
      case 'fullscreen':
        return Icons.open_in_full_rounded;
      case 'cloud':
        return Icons.cloud_queue_rounded;
      case 'list':
        return Icons.checklist_rounded;
      case 'sort':
        return Icons.sort_rounded;
      case 'more':
      case 'more_vert':
        return Icons.more_vert_rounded;
      case 'history':
        return Icons.history_rounded;
      case 'home':
        return Icons.home_rounded;
      case 'back':
      case 'arrow_back':
        return Icons.arrow_back_rounded;
      case 'forward':
      case 'arrow_forward':
        return Icons.arrow_forward_rounded;
      case 'close':
        return Icons.close_rounded;
      case 'bookmark_add':
        return Icons.bookmark_add_outlined;
      case 'cleaning_services':
        return Icons.cleaning_services_outlined;
      case 'smartphone':
        return Icons.smartphone_rounded;
      case 'desktop_windows':
        return Icons.desktop_windows_rounded;
      case 'star':
        return Icons.star_rounded;
      case 'star_border':
        return Icons.star_border_rounded;
      case 'tab':
        return Icons.tab_rounded;
      case 'delete':
      case 'delete_outline':
      case 'clear':
      case 'trash':
        return Icons.delete_outline_rounded;
      default:
        if (raw.trim().isNotEmpty) return Icons.circle_outlined;
        if (label != null && label.contains('返回')) {
          return Icons.arrow_back_rounded;
        }
        if (label != null && label.contains('刷新')) return Icons.refresh_rounded;
        return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final label = props['label']?.toString() ?? '';
    final tooltipText = props['tooltip']?.toString().trim() ?? '';
    final iconOnly = props['iconOnly'] == true ||
        variant == 'icon' ||
        (node.type == 'IconButton' && props['showLabel'] != true);
    final isPrimary = variant == 'primary';
    final isDanger = variant == 'danger' || props['tone'] == 'danger';
    final isTonal = variant == 'tonal' || variant == 'soft';
    final isGhost = variant == 'ghost';
    final isDisabled = props['disabled'] == true;
    final isActive = props['active'] == true || props['checked'] == true;
    final rawIcon = '${props['icon'] ?? ''}';
    final iconData = (isActive && rawIcon == 'favorite')
        ? Icons.favorite_rounded
        : _resolveIcon(rawIcon, label);
    final hasCustomNetIcon = rawIcon.trim().startsWith('http://') ||
        rawIcon.trim().startsWith('https://');
    final accent =
        isDanger ? theme.colorScheme.error : theme.colorScheme.primary;

    return Opacity(
      opacity: isDisabled ? 0.42 : 1,
      child: Tooltip(
        message: iconOnly ? (tooltipText.isNotEmpty ? tooltipText : label) : tooltipText,
        child: TvFocusable(
          scaleMultiplier: 1.04,
          borderRadius: BorderRadius.circular(999),
          showFocusBorder: true,
          focusBorderColor: accent,
          canRequestFocus: !isDisabled,
          onTap: isDisabled
              ? null
              : () => onTrigger(node.onClick, item: item, index: index),
          builder: (_, focused) {
            final idleBg = isPrimary
                ? accent
                : isTonal
                    ? accent.withOpacity(isDark ? 0.20 : 0.12)
                    : isGhost
                        ? Colors.transparent
                        : (isActive
                            ? accent.withOpacity(isDark ? 0.24 : 0.12)
                            : (isDark
                                ? Colors.white.withOpacity(0.06)
                                : theme.cardColor));
            final bg = isPrimary
                ? (focused ? accent.withOpacity(0.88) : idleBg)
                : (focused ? accent.withOpacity(isDark ? 0.26 : 0.14) : idleBg);
            final fg = isPrimary
                ? theme.colorScheme.onPrimary
                : (focused || isActive || isDanger)
                    ? accent
                    : isTonal
                        ? accent
                        : theme.colorScheme.onSurface.withOpacity(0.88);
            return AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              padding: EdgeInsets.symmetric(
                horizontal: iconOnly ? 9.5 : 14,
                vertical: iconOnly ? 9.5 : 8,
              ),
              decoration: isGhost
                  ? BoxDecoration(
                      color: bg, borderRadius: BorderRadius.circular(999))
                  : BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: isPrimary
                            ? accent
                            : (focused || isActive || isDanger)
                                ? accent.withOpacity(0.75)
                                : (isDark
                                    ? Colors.white.withOpacity(0.14)
                                    : theme.dividerColor),
                        width: (focused || isActive) ? 1.1 : 0.85,
                      ),
                    ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (hasCustomNetIcon || iconData != null || iconOnly)
                    DslIconOrImage(
                      rawIcon: rawIcon,
                      fallbackIcon: iconData ?? Icons.bolt_rounded,
                      size: 16,
                      color: fg,
                    ),
                  if (!iconOnly) ...[
                    if (hasCustomNetIcon || iconData != null)
                      const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label.isNotEmpty ? label : '执行',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: fg,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}
