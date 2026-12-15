import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/toolkits/runtime_env_installer_service.dart';
import '../../core/toolkits/runtime_env_models.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/tv_focusable_card.dart';
import '../toolkits/dsl_source_card_actions.dart';
import 'dsl_atomic_and_cards.dart';
import 'dsl_editorial_theme_scope.dart';
import 'dsl_floating_toolbar.dart';
import 'dsl_icon_or_image.dart';
import 'dsl_select_pill_sheet.dart';

/// 设置分组列表卡片容器 & 行条目
class DslListGroup extends StatelessWidget {
  final List<Widget> children;

  const DslListGroup({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return DslGlassSurface(
      borderRadius: BorderRadius.circular(18),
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
  final Map<String, dynamic>? item;
  final int? index;
  final DslActionCallback onTrigger;

  const DslListRow({
    super.key,
    required this.node,
    required this.props,
    this.item,
    this.index,
    required this.onTrigger,
  });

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
      case 'cyan':
        return const Color(0xFF06B6D4);
      case 'teal':
        return const Color(0xFF14B8A6);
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
      case 'download':
        return Icons.cloud_download_rounded;
      case 'refresh':
        return Icons.refresh_rounded;
      case 'bolt':
        return Icons.bolt_rounded;
      case 'cube':
        return Icons.inventory_2_rounded;
      case 'copy':
        return Icons.content_copy_rounded;
      case 'radar':
        return Icons.track_changes_rounded;
      case 'server':
        return Icons.dns_rounded;
      case 'nas':
        return Icons.storage_rounded;
      case 'layers':
        return Icons.layers_rounded;
      case 'live':
        return Icons.sensors_rounded;
      case 'file':
        return Icons.insert_drive_file_rounded;
      case 'folder':
        return Icons.folder_rounded;
      case 'zip':
        return Icons.folder_zip_rounded;
      case 'cloud':
        return Icons.cloud_queue_rounded;
      default:
        return Icons.tune_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final progressKey = '${props['progressKey'] ?? ''}'.trim();
    if (progressKey.isEmpty) return _buildRowContent(context, null);
    return ValueListenableBuilder<RuntimeDownloadProgress?>(
      valueListenable: RuntimeEnvInstallerService.progressNotifier,
      builder: (ctx, prog, _) => _buildRowContent(ctx, (prog != null && prog.runtimeId == progressKey) ? prog : null),
    );
  }

  Widget _buildRowContent(BuildContext context, RuntimeDownloadProgress? prog) {
    final theme = Theme.of(context);
    final trailing = '${props['trailing'] ?? ''}'.trim();
    final rawSub = '${props['subtitle'] ?? ''}'.trim();
    final pct = prog?.percent;
    final subMb = prog != null
        ? (prog.totalBytes > 0
            ? '${prog.phase} · ${(prog.receivedBytes / (1024 * 1024)).toStringAsFixed(1)} / ${(prog.totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
            : '${prog.phase} · ${(prog.receivedBytes / (1024 * 1024)).toStringAsFixed(1)} MB')
        : rawSub;
    return LayoutBuilder(builder: (ctx, box) {
      final narrow = box.maxWidth < 330;
      final iconSz = narrow ? 26.0 : 30.0;
      return TvFocusable(
        scaleMultiplier: 1.0,
        borderRadius: BorderRadius.circular(10),
        showFocusBorder: true,
        showFocusShadow: true,
        focusBorderColor: theme.colorScheme.primary,
        onTap: (prog != null || node.onClick.isEmpty) ? null : () => onTrigger(node.onClick, item: item, index: index),
        builder: (_, focused) => Container(
          color: focused ? theme.dividerColor.withOpacity(0.45) : Colors.transparent,
          padding: EdgeInsets.symmetric(horizontal: narrow ? 11 : 16, vertical: narrow ? 10 : 13),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  if (DslIconOrImage.isImageSource(props['icon']?.toString()))
                    DslIconOrImage(
                      rawIcon: props['icon']?.toString(),
                      fallbackIcon: _rowIcon(props['icon']?.toString()),
                      size: iconSz,
                      borderRadius: BorderRadius.circular(8),
                    )
                  else
                    Container(
                      width: iconSz,
                      height: iconSz,
                      decoration: BoxDecoration(color: _badgeColor(props['iconColor']?.toString()), shape: BoxShape.circle),
                      alignment: Alignment.center,
                      child: Icon(_rowIcon(props['icon']?.toString()), size: narrow ? 14 : 16, color: Colors.white),
                    ),
                  SizedBox(width: narrow ? 10 : 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${props['title'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: narrow ? 13.5 : 14, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface)),
                        if (subMb.isNotEmpty) Text(subMb, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, color: prog != null ? theme.colorScheme.primary : theme.hintColor)),
                      ],
                    ),
                  ),
                  if (prog != null) ...[
                    const SizedBox(width: 8),
                    SizedBox(width: 14, height: 14, child: CircularProgressIndicator(value: prog.ratio, strokeWidth: 2)),
                    const SizedBox(width: 6),
                    Text(pct != null ? '$pct%' : '进行中', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: theme.colorScheme.primary)),
                  ] else ...[
                    if (trailing.isNotEmpty) ...[
                      SizedBox(width: narrow ? 6 : 8),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxWidth: narrow ? 72 : 96),
                        child: Text(trailing, maxLines: 1, overflow: TextOverflow.ellipsis, textAlign: TextAlign.right, style: TextStyle(fontSize: narrow ? 11.5 : 12.5, color: theme.hintColor)),
                      ),
                      const SizedBox(width: 2),
                    ],
                    Icon(Icons.chevron_right_rounded, size: narrow ? 16 : 18, color: theme.hintColor),
                  ],
                ],
              ),
              if (prog != null) ...[
                const SizedBox(height: 8),
                ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: prog.ratio, minHeight: 3.5)),
              ],
            ],
          ),
        ),
      );
    });
  }
}

/// 源状态卡片（支持 TV 遥控器上键自动跳回右上角浮动工具栏、左键返回侧边栏）
class DslSourceCard extends StatefulWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final Map<String, dynamic> record;
  final int index;
  final DslActionCallback onTrigger;

  const DslSourceCard({super.key, required this.node, required this.props, required this.record, required this.index, required this.onTrigger});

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
    final active = widget.props['active'] == true || widget.record['active'] == true;
    final title = '${widget.props['title'] ?? widget.record['title'] ?? '未命名源'}';
    final badge = '${widget.props['badge'] ?? widget.record['badge'] ?? ''}'.trim();
    final statusText = '${widget.props['statusText'] ?? widget.record['statusText'] ?? '未检测'}';
    final mLeft = '${widget.props['metricLeft'] ?? widget.record['metricLeft'] ?? '-'}';
    final mRight = '${widget.props['metricRight'] ?? widget.record['metricRight'] ?? '-'}';

    return TvFocusable(
      focusNode: _focusNode,
      scaleMultiplier: 1.02,
      borderRadius: BorderRadius.circular(16),
      showFocusBorder: true,
      focusBorderColor: theme.colorScheme.primary,
      onTap: widget.node.onClick.isEmpty ? null : () => widget.onTrigger(widget.node.onClick, item: widget.record, index: widget.index),
      onLongPress: () => DslSourceCardActions.showMenu(
        context,
        record: widget.record,
        onActivate: widget.node.onClick.isEmpty
            ? null
            : () => widget.onTrigger(widget.node.onClick, item: widget.record, index: widget.index),
      ),
      onCustomKeyEvent: (node, event) {
        if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
          if (!node.focusInDirection(TraversalDirection.up) && ctrl?.focusToolbar != null) {
            ctrl!.focusToolbar!();
            return KeyEventResult.handled;
          }
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft && widget.index == 0) {
          if (!node.focusInDirection(TraversalDirection.left) && ctrl?.focusSidebar != null) {
            ctrl!.focusSidebar!();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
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
                MouseRegion(
                  cursor: SystemMouseCursors.click,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => DslSourceCardActions.showMenu(
                      context,
                      record: widget.record,
                      onActivate: widget.node.onClick.isEmpty
                          ? null
                          : () => widget.onTrigger(widget.node.onClick, item: widget.record, index: widget.index),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(Icons.more_horiz_rounded, size: 16, color: theme.hintColor),
                    ),
                  ),
                ),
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

/// 浮动胶囊下拉选择器（支持桌面弹窗菜单与 TV 遥控器 OK 唤起）
class DslSelectPill extends StatefulWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final DslActionCallback onTrigger;

  const DslSelectPill({super.key, required this.node, required this.props, required this.onTrigger});

  @override
  State<DslSelectPill> createState() => _DslSelectPillState();
}

class _DslSelectPillState extends State<DslSelectPill> {
  final GlobalKey<PopupMenuButtonState<Map>> _menuKey = GlobalKey<PopupMenuButtonState<Map>>();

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
    final iconData = widget.props['icon'] == 'layers' ? Icons.layers_outlined : Icons.code_rounded;
    final accent = theme.colorScheme.primary;
    final isNarrow = MediaQuery.sizeOf(context).width < 720;
    final sheetTitle = '${widget.props['sheetTitle'] ?? widget.props['label'] ?? '切换'}'.trim();
    final useSheet = isNarrow || opts.length > 6 || '${widget.props['sheetTitle'] ?? ''}'.trim().isNotEmpty;

    void emitSelected(Map opt) {
      widget.onTrigger(widget.node.onChange, event: {
        'value': '${opt['value'] ?? opt['id'] ?? ''}',
        'label': '${opt['label'] ?? opt['title'] ?? ''}',
        'url': '${opt['url'] ?? opt['value'] ?? ''}',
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
              Icon(iconData, size: 14, color: focused ? accent : theme.hintColor),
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
              Icon(Icons.keyboard_arrow_down_rounded, size: 15, color: focused ? accent : theme.hintColor),
            ],
          ),
        );

    return TvFocusable(
      scaleMultiplier: 1.04,
      borderRadius: BorderRadius.circular(999),
      showFocusBorder: true,
      focusBorderColor: accent,
      onTap: () => useSheet ? openSheet() : _menuKey.currentState?.showButtonMenu(),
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
                if (menuItems.isNotEmpty) menuItems.add(const PopupMenuDivider(height: 8));
                menuItems.add(PopupMenuItem<Map>(
                  enabled: false,
                  height: 26,
                  child: Text(g, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: accent)),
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
