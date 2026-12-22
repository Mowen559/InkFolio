import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/deep_breakpoints.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/tv_focusable_card.dart';
import '../theme/deep_ui_tokens.dart';
import '../toolkits/dsl_source_card_actions.dart';
import 'dsl_atomic_and_cards.dart';
import 'dsl_editorial_theme_scope.dart';
import 'dsl_floating_toolbar.dart';
import 'dsl_select_pill_sheet.dart';
export 'dsl_list_row.dart';

/// 设置分组列表卡片容器 & 行条目
class DslListGroup extends StatelessWidget {
  final List<Widget> children;

  const DslListGroup({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DslGlassSurface(
      borderRadius: BorderRadius.circular(20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(height: 1, indent: 60, color: theme.dividerColor.withOpacity(0.32)),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// 源状态卡片（支持 TV 遥控器上键自动跳回右上角浮动工具栏、左键返回侧边栏）
class DslSourceCard extends StatefulWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final Map<String, dynamic> record;
  final int index;
  final DslActionCallback onTrigger;

  const DslSourceCard(
      {super.key,
      required this.node,
      required this.props,
      required this.record,
      required this.index,
      required this.onTrigger});

  @override
  State<DslSourceCard> createState() => _DslSourceCardState();
}

class _DslSourceCardState extends State<DslSourceCard> {
  final FocusNode _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ctrl = DslStageFocusScope.maybeOf(context);
    if (widget.index == 0 && ctrl != null) {
      ctrl.focusGrid = () {
        if (mounted && _focusNode.canRequestFocus) _focusNode.requestFocus();
      };
    }

    final theme = Theme.of(context);
    final active =
        widget.props['active'] == true || widget.record['active'] == true;
    final title =
        '${widget.props['title'] ?? widget.record['title'] ?? '未命名源'}';
    final badge =
        '${widget.props['badge'] ?? widget.record['badge'] ?? ''}'.trim();
    final statusText =
        '${widget.props['statusText'] ?? widget.record['statusText'] ?? '未检测'}';
    final mLeft =
        '${widget.props['metricLeft'] ?? widget.record['metricLeft'] ?? '-'}';
    final mRight =
        '${widget.props['metricRight'] ?? widget.record['metricRight'] ?? '-'}';

    return TvFocusable(
      focusNode: _focusNode,
      scaleMultiplier: 1.02,
      borderRadius: BorderRadius.circular(16),
      showFocusBorder: true,
      focusBorderColor: theme.colorScheme.primary,
      onTap: widget.node.onClick.isEmpty
          ? null
          : () => widget.onTrigger(widget.node.onClick,
              item: widget.record, index: widget.index),
      onLongPress: () => DslSourceCardActions.showMenu(
        context,
        record: widget.record,
        onActivate: widget.node.onClick.isEmpty
            ? null
            : () => widget.onTrigger(widget.node.onClick,
                item: widget.record, index: widget.index),
      ),
      onCustomKeyEvent: (node, event) {
        if (event is! KeyDownEvent || !node.hasPrimaryFocus) {
          return KeyEventResult.ignored;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
          if (!node.focusInDirection(TraversalDirection.up) &&
              ctrl?.focusToolbar != null) {
            ctrl!.focusToolbar!();
            return KeyEventResult.handled;
          }
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
            widget.index == 0) {
          if (!node.focusInDirection(TraversalDirection.left) &&
              ctrl?.focusSidebar != null) {
            ctrl!.focusSidebar!();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      builder: (ctx, focused) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: DeepUiTokens.of(ctx).surface,
          borderRadius: BorderRadius.circular(DeepUiTokens.of(ctx).radiusCard + 2),
          border: Border.all(
            color: (active || focused)
                ? DeepUiTokens.of(ctx).accent
                : DeepUiTokens.of(ctx).borderSubtle,
            width: (active || focused) ? 1.5 : 0.8,
          ),
          boxShadow: [
            BoxShadow(
                color: DeepUiTokens.of(ctx).shadowColor,
                blurRadius: DeepUiTokens.of(ctx).shadowCardBlur,
                offset: const Offset(0, 3))
          ],
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(8)),
                  alignment: Alignment.center,
                  child: Icon(Icons.code_rounded,
                      size: 15, color: theme.hintColor),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: theme.colorScheme.onSurface)),
                      Text(active ? '当前使用' : badge,
                          maxLines: 1,
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight:
                                  active ? FontWeight.w600 : FontWeight.w400,
                              color: active
                                  ? const Color(0xFF3B82F6)
                                  : theme.hintColor)),
                    ],
                  ),
                ),
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => DslSourceCardActions.showMenu(
                      context,
                      record: widget.record,
                      onActivate: widget.node.onClick.isEmpty
                          ? null
                          : () => widget.onTrigger(widget.node.onClick,
                              item: widget.record, index: widget.index),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(Icons.more_horiz_rounded,
                          size: 16, color: theme.hintColor),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(statusText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12, color: theme.hintColor)),
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(Icons.layers_outlined, size: 13, color: theme.hintColor),
                const SizedBox(width: 4),
                Text(mLeft,
                    style: TextStyle(fontSize: 11, color: theme.hintColor)),
                const Spacer(),
                Icon(Icons.search_rounded, size: 13, color: theme.hintColor),
                const SizedBox(width: 4),
                Text(mRight,
                    style: TextStyle(fontSize: 11, color: theme.hintColor)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 浮动胶囊下拉选择器（支持桌面弹窗菜单与 TV 遥控器 OK 唤起）
class DslSelectPill extends StatefulWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final DslActionCallback onTrigger;

  const DslSelectPill(
      {super.key,
      required this.node,
      required this.props,
      required this.onTrigger});

  @override
  State<DslSelectPill> createState() => _DslSelectPillState();
}

class _DslSelectPillState extends State<DslSelectPill> {
  final GlobalKey<PopupMenuButtonState<Map>> _menuKey =
      GlobalKey<PopupMenuButtonState<Map>>();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final opts = widget.props['options'] is List
        ? (widget.props['options'] as List).whereType<Map>().toList()
        : const <Map>[];
    final curVal = '${widget.props['value'] ?? ''}';
    var displayLabel = '${widget.props['label'] ?? '选择'}';
    for (final o in opts) {
      if ('${o['value'] ?? o['id'] ?? ''}' == curVal) {
        displayLabel = '${o['label'] ?? o['title'] ?? displayLabel}';
        break;
      }
    }
    final iconData = widget.props['icon'] == 'layers'
        ? Icons.layers_outlined
        : Icons.code_rounded;
    final accent = theme.colorScheme.primary;
    final isNarrow = DeepBreakpoints.isCompactWidth(MediaQuery.sizeOf(context).width);
    final sheetTitle =
        '${widget.props['sheetTitle'] ?? widget.props['label'] ?? '切换'}'.trim();
    final useSheet = isNarrow ||
        opts.length > 6 ||
        '${widget.props['sheetTitle'] ?? ''}'.trim().isNotEmpty;

    void emitSelected(Map opt) {
      widget.onTrigger(widget.node.onChange, event: {
        'value': '${opt['value'] ?? opt['id'] ?? ''}',
        'label': '${opt['label'] ?? opt['title'] ?? ''}',
        'url': '${opt['url'] ?? opt['value'] ?? ''}',
        'targetView': '${opt['targetView'] ?? ''}',
      });
    }

    Future<void> openSheet() async {
      final picked = await DslSelectPillSheet.show(
        context,
        title: sheetTitle.isNotEmpty ? sheetTitle : '切换平台',
        options: opts,
        currentValue: curVal,
      );
      if (picked != null && mounted) emitSelected(picked);
    }

    Widget buildPill(bool focused) => DslGlassSurface(
          borderRadius: BorderRadius.circular(999),
          tintColor: focused ? accent.withOpacity(0.14) : null,
          borderColor: focused ? accent : null,
          borderWidth: focused ? 1.2 : 0.9,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(iconData,
                  size: 14, color: focused ? accent : theme.hintColor),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: isNarrow ? 132 : 210),
                child: Text(
                  displayLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: focused ? accent : theme.colorScheme.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Icon(Icons.keyboard_arrow_down_rounded,
                  size: 15, color: focused ? accent : theme.hintColor),
            ],
          ),
        );

    return TvFocusable(
      scaleMultiplier: 1.04,
      borderRadius: BorderRadius.circular(999),
      showFocusBorder: true,
      focusBorderColor: accent,
      onTap: () =>
          useSheet ? openSheet() : _menuKey.currentState?.showButtonMenu(),
      builder: (_, focused) {
        if (useSheet) {
          return InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: openSheet,
            child: buildPill(focused),
          );
        }
        return PopupMenuButton<Map>(
          key: _menuKey,
          tooltip: displayLabel,
          onSelected: emitSelected,
          itemBuilder: (_) {
            final menuItems = <PopupMenuEntry<Map>>[];
            String? lastGroup;
            for (final o in opts) {
              final g = '${o['group'] ?? ''}'.trim();
              if (g.isNotEmpty && g != lastGroup) {
                if (menuItems.isNotEmpty) {
                  menuItems.add(const PopupMenuDivider(height: 8));
                }
                menuItems.add(PopupMenuItem<Map>(
                  enabled: false,
                  height: 26,
                  child: Text(g,
                      style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: accent)),
                ));
                lastGroup = g;
              }
              menuItems.add(PopupMenuItem<Map>(
                value: o,
                child: Text('${o['label'] ?? o['title'] ?? o['value'] ?? ''}'),
              ));
            }
            return menuItems;
          },
          child: buildPill(focused),
        );
      },
    );
  }
}
