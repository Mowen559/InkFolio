import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_atomic_and_cards.dart';

/// 2:3 媒体海报卡；沉浸版将标题与统计覆盖在图片底部。
class DslCleanPosterCard extends StatefulWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final Map<String, dynamic> record;
  final int index;
  final String variant;
  final DslActionCallback onTrigger;

  const DslCleanPosterCard({
    super.key,
    required this.node,
    required this.props,
    required this.record,
    required this.index,
    this.variant = 'clean-poster',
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
    final title =
        '${widget.props['title'] ?? rec['title'] ?? rec['name'] ?? '未命名'}';
    final cover = HikerImageUrl.promoteToUltraHd(
      '${widget.props['cover'] ?? rec['cover'] ?? rec['pic'] ?? ''}',
    );
    final badge = '${widget.props['badge'] ?? rec['badge'] ?? ''}'.trim();
    final referer = '${widget.props['referer'] ?? rec['referer'] ?? ''}'.trim();
    final immersive = widget.variant == 'immersive-poster';

    final cardRadius = immersive ? 18.0 : 13.0;

    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: TvFocusable(
          scaleMultiplier: 1.035,
          borderRadius: BorderRadius.circular(cardRadius),
          showFocusBorder: false,
          onTap: () => widget.onTrigger(widget.node.onClick,
              item: rec, index: widget.index),
          builder: (_, isFocused) {
            final active = _hovered || isFocused;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                AspectRatio(
                  aspectRatio: 2 / 3,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    decoration: BoxDecoration(
                      color: theme.cardColor,
                      borderRadius: BorderRadius.circular(cardRadius),
                      border: Border.all(
                        color: isFocused
                            ? theme.colorScheme.primary
                            : (active
                                ? theme.colorScheme.primary.withOpacity(0.5)
                                : (isDark
                                    ? Colors.white.withOpacity(0.08)
                                    : Colors.black.withOpacity(0.05))),
                        width: isFocused ? 2.0 : 0.7,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(active
                              ? (isDark ? 0.36 : 0.12)
                              : (isDark ? 0.18 : 0.05)),
                          blurRadius: active ? 14 : 8,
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
                          ratio: 2 / 3,
                          fallbackReferer: referer.isNotEmpty ? referer : null,
                        ),
                        Align(
                          alignment: Alignment.bottomCenter,
                          child: Container(
                            height: immersive ? 112 : 44,
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [Colors.transparent, Color(0xDE000000)],
                              ),
                            ),
                          ),
                        ),
                        if (immersive)
                          Positioned(
                            left: 11,
                            right: 11,
                            bottom: 10,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      height: 1.18),
                                ),
                                if (badge.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    badge,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: Colors.white.withOpacity(0.92),
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w500,
                                        height: 1.1),
                                  ),
                                ],
                              ],
                            ),
                          )
                        else if (badge.isNotEmpty)
                          Positioned(
                            left: 8,
                            right: 8,
                            bottom: 7,
                            child: Text(
                              badge,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.left,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w500),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (!immersive) ...[
                  const SizedBox(height: 5),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.left,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active
                          ? theme.colorScheme.primary
                          : theme.colorScheme.onSurface,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}
