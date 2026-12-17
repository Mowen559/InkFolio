import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_atomic_and_cards.dart';

/// 净版轻盈竖版海报卡（`MediaCard(variant: "clean-poster")`）：
/// 3:4 圆角海报 + 右上角精致半透明胶囊角标 + 底部单行片名，无左上繁重丝带与冗余副标题。
class DslCleanPosterCard extends StatefulWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final Map<String, dynamic> record;
  final int index;
  final DslActionCallback onTrigger;

  const DslCleanPosterCard({
    super.key,
    required this.node,
    required this.props,
    required this.record,
    required this.index,
    required this.onTrigger,
  });

  @override
  State<DslCleanPosterCard> createState() => _DslCleanPosterCardState();
}

class _DslCleanPosterCardState extends State<DslCleanPosterCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final rec = widget.record;
    final title = '${widget.props['title'] ?? rec['title'] ?? rec['name'] ?? '未命名'}';
    final cover = HikerImageUrl.promoteToUltraHd(
      '${widget.props['cover'] ?? rec['cover'] ?? rec['pic'] ?? ''}',
    );
    final badge = '${widget.props['badge'] ?? rec['badge'] ?? ''}'.trim();
    final referer = '${widget.props['referer'] ?? rec['referer'] ?? ''}'.trim();

    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: TvFocusable(
          scaleMultiplier: 1.035,
          borderRadius: BorderRadius.circular(12),
          showFocusBorder: false,
          onTap: () => widget.onTrigger(widget.node.onClick, item: rec, index: widget.index),
          builder: (_, isFocused) {
            final active = _hovered || isFocused;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    decoration: BoxDecoration(
                      color: theme.cardColor,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isFocused
                            ? theme.colorScheme.primary
                            : (active
                                ? theme.colorScheme.primary.withOpacity(0.5)
                                : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05))),
                        width: isFocused ? 2.0 : 0.7,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(active ? (isDark ? 0.36 : 0.12) : (isDark ? 0.18 : 0.04)),
                          blurRadius: active ? 14 : 6,
                          offset: Offset(0, active ? 5 : 2),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        DslAtomicAndCards.buildNetworkOrPlaceholderImage(
                          cover,
                          ratio: 0.75,
                          fallbackReferer: referer.isNotEmpty ? referer : null,
                        ),
                        if (badge.isNotEmpty)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 88),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                decoration: BoxDecoration(
                                  color: Colors.black.withOpacity(0.54),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  badge,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 10,
                                    fontWeight: FontWeight.w600,
                                    height: 1.15,
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                    color: active ? theme.colorScheme.primary : theme.colorScheme.onSurface,
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
