import 'dart:ui' as ui;
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import '../../../domain/models/rule_item.dart';
import '../hiker_rich_text.dart';
import '../tv_focusable_card.dart';
import 'action_button_group.dart';

class _PillStyle {
  final Color bgColor;
  final Color borderColor;
  final Color textColor;
  final List<BoxShadow>? shadows;
  final bool isSelected;
  final bool isTagOnly;
  final bool isSortBtn;
  final bool hasOriginalCheck;
  final String rawTitle;

  const _PillStyle({
    required this.bgColor,
    required this.borderColor,
    required this.textColor,
    required this.shadows,
    required this.isSelected,
    required this.isTagOnly,
    required this.isSortBtn,
    required this.hasOriginalCheck,
    required this.rawTitle,
  });
}

/// 横向平滑滚动分类/线路胶囊栏（支持鼠标滚轮横滑、拖拽与 CJK 字体 Fallback）
class ScrollButtonBar extends StatefulWidget {
  final List<RuleItem> group;
  final void Function(RuleItem item) onItemTap;

  const ScrollButtonBar({super.key, required this.group, required this.onItemTap});

  @visibleForTesting
  static void clearExpandedMemoryForTest() => _ScrollButtonBarState._expandedMemory.clear();

  @override
  State<ScrollButtonBar> createState() => _ScrollButtonBarState();
}

class _ScrollButtonBarState extends State<ScrollButtonBar> {
  static final Map<String, bool> _expandedMemory = {};
  late final ScrollController _controller;
  late bool _expanded;

  String get _groupKey =>
      widget.group.take(6).map((e) => HikerRichText.getPlainText(e.title).trim()).join('|');

  @override
  void initState() {
    super.initState();
    _controller = ScrollController();
    _expanded = _expandedMemory[_groupKey] ?? false;
  }

  @override
  void didUpdateWidget(covariant ScrollButtonBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nextExpanded = _expandedMemory[_groupKey] ?? false;
    if (nextExpanded != _expanded) _expanded = nextExpanded;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  _PillStyle _resolvePillStyle(ThemeData theme, RuleItem it) {
    final rawTitle = HikerRichText.getPlainText(it.title).trim();
    final hasOriginalCheck = it.title.contains('✓') || it.title.contains('✔');
    final isTagOnly = (rawTitle == '线路' || rawTitle == '选集') && (it.url == null || it.url == 'hiker://empty');
    final spec = ActionButtonGroup.resolvePillColors(
      theme: theme,
      item: it,
      isTagOnly: isTagOnly,
    );

    return _PillStyle(
      bgColor: spec.bgColor,
      borderColor: spec.borderColor,
      textColor: spec.textColor,
      shadows: spec.shadows,
      isSelected: spec.isSelected,
      isTagOnly: isTagOnly,
      isSortBtn: rawTitle.contains('正序') || rawTitle.contains('倒序'),
      hasOriginalCheck: hasOriginalCheck,
      rawTitle: rawTitle,
    );
  }

  Widget _buildPillItem(ThemeData theme, RuleItem it, {double maxWidth = 210}) {
    final s = _resolvePillStyle(theme, it);
    final leadingIcon = s.isTagOnly
        ? (s.rawTitle == '线路' ? Icons.alt_route_rounded : Icons.view_list_rounded)
        : (s.isSortBtn ? Icons.sort_rounded : (s.hasOriginalCheck ? Icons.check_rounded : null));

    return TvFocusable(
      onTap: s.isTagOnly ? () {} : () => widget.onItemTap(it),
      borderRadius: BorderRadius.circular(20),
      scaleMultiplier: s.isTagOnly ? 1.0 : 1.04,
      child: Container(
        constraints: BoxConstraints(minHeight: 34, maxWidth: maxWidth),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
        decoration: BoxDecoration(
          color: s.bgColor,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: s.borderColor, width: s.isSelected ? 1.5 : 0.8),
          boxShadow: s.shadows,
        ),
        child: Center(
          widthFactor: 1.0,
          heightFactor: 1.0,
          child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (leadingIcon != null) ...[
              Icon(leadingIcon, size: 14, color: s.textColor),
              const SizedBox(width: 4),
            ],
            Flexible(
              child: Text(
                s.rawTitle.replaceAll(RegExp(r'^[✓✔]\s*'), ''),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: (s.isSelected || s.isTagOnly) ? FontWeight.bold : FontWeight.w500,
                  color: s.textColor,
                  fontFamilyFallback: HikerRichText.cjkSymbolFontFallback,
                ),
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }

  Widget _buildExpandToggle(ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: const ValueKey('scroll-button-expand-toggle'),
        onTap: () => setState(() {
          _expanded = !_expanded;
          _expandedMemory[_groupKey] = _expanded;
        }),
        borderRadius: BorderRadius.circular(18),
        child: Container(
          constraints: const BoxConstraints(minHeight: 34),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: theme.colorScheme.primary.withOpacity(isDark ? 0.18 : 0.10),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: theme.colorScheme.primary.withOpacity(0.35), width: 0.9),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _expanded ? '收起' : '全部(${widget.group.length})',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.primary,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                _expanded ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                size: 15,
                color: theme.colorScheme.primary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final availW = constraints.maxWidth.isFinite ? constraints.maxWidth : MediaQuery.sizeOf(ctx).width;
        final canExpandOnMobile = availW < 600 && widget.group.length >= 6;
        final pillMaxW = (availW * 0.62).clamp(132.0, 220.0);

        if (canExpandOnMobile && _expanded) {
          return Container(
            width: double.infinity,
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: _buildExpandToggle(theme),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 10,
                  children: widget.group.map((it) => _buildPillItem(theme, it, maxWidth: pillMaxW)).toList(),
                ),
              ],
            ),
          );
        }

        return Container(
          width: double.infinity,
          margin: const EdgeInsets.symmetric(vertical: 2),
          height: 40,
          child: Row(
            children: [
              Expanded(
                child: _wrapRightFade(
                  enabled: canExpandOnMobile,
                  child: Listener(
                    onPointerSignal: (pointerSignal) {
                      if (pointerSignal is PointerScrollEvent && pointerSignal.scrollDelta.dy != 0 && _controller.hasClients) {
                        final target = (_controller.offset + pointerSignal.scrollDelta.dy)
                            .clamp(0.0, _controller.position.maxScrollExtent);
                        _controller.jumpTo(target);
                      }
                    },
                    child: ScrollConfiguration(
                      behavior: ScrollConfiguration.of(context).copyWith(
                        dragDevices: {
                          ui.PointerDeviceKind.touch,
                          ui.PointerDeviceKind.mouse,
                          ui.PointerDeviceKind.trackpad,
                          ui.PointerDeviceKind.stylus,
                        },
                      ),
                      child: ListView.separated(
                        controller: _controller,
                        scrollDirection: Axis.horizontal,
                        physics: const BouncingScrollPhysics(),
                        padding: EdgeInsets.fromLTRB(4, 2, canExpandOnMobile ? 20 : 4, 2),
                        itemCount: widget.group.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) => _buildPillItem(theme, widget.group[idx], maxWidth: pillMaxW),
                      ),
                    ),
                  ),
                ),
              ),
              if (canExpandOnMobile) ...[
                const SizedBox(width: 4),
                _buildExpandToggle(theme),
              ],
            ],
          ),
        );
      },
    );
  }

  Widget _wrapRightFade({required bool enabled, required Widget child}) {
    if (!enabled) return child;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => const LinearGradient(
        begin: Alignment.centerLeft,
        end: Alignment.centerRight,
        colors: [Colors.white, Colors.white, Colors.transparent],
        stops: [0.0, 0.90, 1.0],
      ).createShader(bounds),
      child: child,
    );
  }
}
