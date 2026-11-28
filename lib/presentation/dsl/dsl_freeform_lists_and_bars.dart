import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_atomic_and_cards.dart';

/// 设置分组列表卡片容器 & 行条目
class DslListGroup extends StatelessWidget {
  final List<Widget> children;

  const DslListGroup({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: theme.dividerColor, width: 0.8),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, indent: 58, color: theme.dividerColor),
            children[i],
          ],
        ],
      ),
    );
  }
}

class DslListRow extends StatelessWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final DslActionCallback onTrigger;

  const DslListRow({super.key, required this.node, required this.props, required this.onTrigger});

  static Color _badgeColor(String? name) {
    switch (name) {
      case 'amber':
        return const Color(0xFFF59E0B);
      case 'emerald':
        return const Color(0xFF10B981);
      case 'blue':
        return const Color(0xFF3B82F6);
      case 'rose':
        return const Color(0xFFF43F5E);
      case 'purple':
        return const Color(0xFFA855F7);
      default:
        return const Color(0xFF6366F1);
    }
  }

  static IconData _rowIcon(String? key) {
    switch (key) {
      case 'palette':
        return Icons.palette_rounded;
      case 'home':
        return Icons.home_rounded;
      case 'widgets':
        return Icons.grid_view_rounded;
      case 'search':
        return Icons.search_rounded;
      case 'play':
        return Icons.play_arrow_rounded;
      case 'badge':
        return Icons.verified_rounded;
      case 'account':
        return Icons.person_rounded;
      case 'tv':
        return Icons.tv_rounded;
      case 'link':
        return Icons.link_rounded;
      case 'swap':
        return Icons.swap_horiz_rounded;
      default:
        return Icons.tune_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final trailing = '${props['trailing'] ?? ''}'.trim();
    final subtitle = '${props['subtitle'] ?? ''}'.trim();
    return TvFocusable(
      scaleMultiplier: 1.0,
      borderRadius: BorderRadius.circular(10),
      showFocusBorder: true,
      focusBorderColor: theme.colorScheme.primary,
      onTap: node.onClick.isEmpty ? null : () => onTrigger(node.onClick),
      builder: (_, focused) => Container(
        color: focused ? theme.dividerColor.withOpacity(0.45) : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 30,
              height: 30,
              decoration: BoxDecoration(color: _badgeColor(props['iconColor']?.toString()), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: Icon(_rowIcon(props['icon']?.toString()), size: 16, color: Colors.white),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('${props['title'] ?? ''}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface)),
                  if (subtitle.isNotEmpty) Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                ],
              ),
            ),
            if (trailing.isNotEmpty) ...[
              Text(trailing, style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
              const SizedBox(width: 4),
            ],
            Icon(Icons.chevron_right_rounded, size: 18, color: theme.hintColor),
          ],
        ),
      ),
    );
  }
}

/// 源状态卡片（对齐 BieCuiLe「资源」页卡片布局）
class DslSourceCard extends StatelessWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final Map<String, dynamic> record;
  final int index;
  final DslActionCallback onTrigger;

  const DslSourceCard({super.key, required this.node, required this.props, required this.record, required this.index, required this.onTrigger});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final active = props['active'] == true || record['active'] == true;
    final title = '${props['title'] ?? record['title'] ?? '未命名源'}';
    final badge = '${props['badge'] ?? record['badge'] ?? ''}'.trim();
    final statusText = '${props['statusText'] ?? record['statusText'] ?? '未检测'}';
    final mLeft = '${props['metricLeft'] ?? record['metricLeft'] ?? '-'}';
    final mRight = '${props['metricRight'] ?? record['metricRight'] ?? '-'}';

    return TvFocusable(
      scaleMultiplier: 1.02,
      borderRadius: BorderRadius.circular(16),
      showFocusBorder: true,
      focusBorderColor: theme.colorScheme.primary,
      onTap: node.onClick.isEmpty ? null : () => onTrigger(node.onClick, item: record, index: index),
      builder: (_, focused) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: (active || focused) ? const Color(0xFF3B82F6) : theme.dividerColor,
            width: (active || focused) ? 1.5 : 0.8,
          ),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 10, offset: const Offset(0, 3))],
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
                  decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest, borderRadius: BorderRadius.circular(8)),
                  alignment: Alignment.center,
                  child: Icon(Icons.code_rounded, size: 15, color: theme.hintColor),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
                      Text(active ? '当前使用' : badge, maxLines: 1, style: TextStyle(fontSize: 11, fontWeight: active ? FontWeight.w600 : FontWeight.w400, color: active ? const Color(0xFF3B82F6) : theme.hintColor)),
                    ],
                  ),
                ),
                Icon(Icons.more_horiz_rounded, size: 16, color: theme.hintColor),
              ],
            ),
            const SizedBox(height: 12),
            Text(statusText, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: theme.hintColor)),
            const SizedBox(height: 10),
            Row(
              children: [
                Icon(Icons.layers_outlined, size: 13, color: theme.hintColor),
                const SizedBox(width: 4),
                Text(mLeft, style: TextStyle(fontSize: 11, color: theme.hintColor)),
                const Spacer(),
                Icon(Icons.search_rounded, size: 13, color: theme.hintColor),
                const SizedBox(width: 4),
                Text(mRight, style: TextStyle(fontSize: 11, color: theme.hintColor)),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 浮动胶囊下拉选择器（支持桌面弹窗菜单与 TV 选择）
class DslSelectPill extends StatelessWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final DslActionCallback onTrigger;

  const DslSelectPill({super.key, required this.node, required this.props, required this.onTrigger});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final opts = props['options'] is List ? (props['options'] as List).whereType<Map>().toList() : const <Map>[];
    final curVal = '${props['value'] ?? ''}';
    var displayLabel = '${props['label'] ?? '选择'}';
    for (final o in opts) {
      if ('${o['value'] ?? o['id'] ?? ''}' == curVal) {
        displayLabel = '${o['label'] ?? o['title'] ?? displayLabel}';
        break;
      }
    }
    final iconData = props['icon'] == 'layers' ? Icons.layers_outlined : Icons.code_rounded;

    return PopupMenuButton<Map>(
      tooltip: displayLabel,
      onSelected: (opt) => onTrigger(node.onChange, event: {
        'value': '${opt['value'] ?? opt['id'] ?? ''}',
        'label': '${opt['label'] ?? opt['title'] ?? ''}',
        'url': '${opt['url'] ?? opt['value'] ?? ''}',
      }),
      itemBuilder: (_) => opts
          .map((o) => PopupMenuItem<Map>(
                value: o,
                child: Text('${o['label'] ?? o['title'] ?? o['value'] ?? ''}'),
              ))
          .toList(),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: theme.dividerColor, width: 0.8),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 8, offset: const Offset(0, 2))],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(iconData, size: 14, color: theme.hintColor),
            const SizedBox(width: 6),
            Text(displayLabel, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface)),
            const SizedBox(width: 4),
            Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: theme.hintColor),
          ],
        ),
      ),
    );
  }
}

/// 浮动白色胶囊工具条
class DslFloatingBar extends StatelessWidget {
  final List<Widget> children;

  const DslFloatingBar({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: theme.cardColor,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: theme.dividerColor, width: 0.8),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 12, offset: const Offset(0, 3))],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}
