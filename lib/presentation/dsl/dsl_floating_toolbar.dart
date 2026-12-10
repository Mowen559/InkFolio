import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/tv_focusable_card.dart';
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

  static DslStageFocusController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<DslStageFocusScope>()?.controller;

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

    return FocusScope(
      node: _barScope,
      onKeyEvent: _handleKey,
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: theme.dividerColor, width: 0.8),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(0.06),
                blurRadius: 12,
                offset: const Offset(0, 3),
              ),
            ],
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

  static IconData _resolveIcon(String raw, String? label) {
    switch (raw) {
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
      case 'tv':
        return Icons.tv_rounded;
      case 'movie':
        return Icons.movie_rounded;
      case 'folder':
        return Icons.folder_rounded;
      case 'settings':
        return Icons.settings_rounded;
      case 'cloud':
        return Icons.cloud_queue_rounded;
      case 'list':
        return Icons.checklist_rounded;
      case 'sort':
        return Icons.sort_rounded;
      case 'back':
        return Icons.arrow_back_rounded;
      case 'delete':
      case 'delete_outline':
      case 'clear':
      case 'trash':
        return Icons.delete_outline_rounded;
      default:
        return (label != null && label.contains('返回'))
            ? Icons.arrow_back_rounded
            : Icons.refresh_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final iconOnly = props['iconOnly'] == true || variant == 'icon';
    final isGhost = variant == 'ghost';
    final isActive = props['active'] == true || props['checked'] == true;
    final label = props['label']?.toString() ?? '';
    final rawIcon = '${props['icon'] ?? ''}';
    final iconData = (isActive && rawIcon == 'favorite')
        ? Icons.favorite_rounded
        : _resolveIcon(rawIcon, label);
    final accent = theme.colorScheme.primary;

    return Tooltip(
      message: label,
      child: TvFocusable(
        scaleMultiplier: 1.06,
        borderRadius: BorderRadius.circular(999),
        showFocusBorder: true,
        focusBorderColor: accent,
        onTap: () => onTrigger(node.onClick, item: item, index: index),
        builder: (_, focused) {
          final idleBg = isGhost
              ? Colors.transparent
              : (isActive
                  ? accent.withOpacity(isDark ? 0.24 : 0.12)
                  : (isDark ? const Color(0xFF1E293B) : theme.cardColor));
          final bg = focused ? accent.withOpacity(isDark ? 0.28 : 0.14) : idleBg;
          final fg = (focused || isActive)
              ? accent
              : (isGhost ? theme.colorScheme.onSurface.withOpacity(0.82) : accent);
          return AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: EdgeInsets.symmetric(
              horizontal: iconOnly ? 9.5 : 15,
              vertical: iconOnly ? 9.5 : 7.5,
            ),
            decoration: isGhost
                ? BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999))
                : BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: (focused || isActive) ? accent : theme.dividerColor,
                      width: (focused || isActive) ? 1.1 : 0.8,
                    ),
                  ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DslIconOrImage(rawIcon: rawIcon, fallbackIcon: iconData, size: 17, color: fg),
                if (!iconOnly) ...[
                  const SizedBox(width: 6),
                  Text(
                    label.isNotEmpty ? label : '执行',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: focused ? accent : theme.colorScheme.onSurface,
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
