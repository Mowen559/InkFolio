import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_action_types.dart';
import 'dsl_hero_overlays.dart';
import 'dsl_media_network_image.dart';

/// 旗舰高定海报卡（对齐 MovieCardTile 细腻 0.8px 描边 + HikerImage 超清直连防裂图 + 悬停/TV寻焦微动效）
class DslModernMediaCard extends StatefulWidget {
  final DeepNodeDefinition node;
  final Map<String, dynamic> props;
  final Map<String, dynamic> record;
  final int index;
  final String variant;
  final DslActionCallback onTrigger;

  const DslModernMediaCard({
    super.key,
    required this.node,
    required this.props,
    required this.record,
    required this.index,
    required this.variant,
    required this.onTrigger,
  });

  @override
  State<DslModernMediaCard> createState() => _DslModernMediaCardState();
}

class _DslModernMediaCardState extends State<DslModernMediaCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final rec = widget.record;
    final title =
        (widget.props['title'] ?? rec['title'] ?? rec['name'] ?? '未命名')
            .toString();
    final cover = HikerImageUrl.promoteToUltraHd(
        (widget.props['cover'] ?? rec['cover'] ?? rec['pic'] ?? '').toString());
    final badge = (widget.props['badge'] ?? rec['badge'] ?? '').toString();
    final subtitle =
        (widget.props['subtitle'] ?? rec['subtitle'] ?? '').toString();
    final isReflective = widget.variant == 'glass-reflective';
    final rating =
        double.tryParse('${widget.props['rating'] ?? rec['rating'] ?? 0}') ?? 0;
    final referer = '${widget.props['referer'] ?? rec['referer'] ?? ''}'.trim();
    final (rTop, rSub, rColors) =
        DslHeroShowcaseDock.resolveCornerRibbon(rec, widget.index);

    return RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: TvFocusable(
          scaleMultiplier: 1.045,
          borderRadius: BorderRadius.circular(12),
          showFocusBorder: false,
          onTap: () => widget.onTrigger(widget.node.onClick,
              item: rec, index: widget.index),
          builder: (_, isFocused) {
            final active = _hovered || isFocused;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    transform: Matrix4.translationValues(0, active ? -4 : 0, 0),
                    decoration: BoxDecoration(
                      color: theme.cardColor,
                      borderRadius:
                          BorderRadius.circular(isReflective ? 18 : 11),
                      border: Border.all(
                        color: isFocused
                            ? theme.colorScheme.primary
                            : (_hovered
                                ? theme.colorScheme.primary.withOpacity(0.6)
                                : (isReflective
                                    ? theme.colorScheme.onSurface
                                        .withOpacity(0.18)
                                    : (isDark
                                        ? Colors.white.withOpacity(0.10)
                                        : Colors.black.withOpacity(0.06)))),
                        width: isFocused ? 2.2 : (_hovered ? 1.4 : 0.8),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(active
                              ? (isDark ? 0.45 : 0.14)
                              : (isDark ? 0.24 : 0.05)),
                          blurRadius: active ? 18 : 8,
                          offset: Offset(0, active ? 7 : 2.5),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedScale(
                          scale: active ? 1.05 : 1.0,
                          duration: const Duration(milliseconds: 240),
                          curve: Curves.easeOutCubic,
                          child: buildDslNetworkOrPlaceholderImage(
                            cover,
                            ratio: 0.72,
                            fallbackReferer:
                                referer.isNotEmpty ? referer : null,
                          ),
                        ),
                        // 左上角优酷式热度/高分角标
                        Positioned(
                          top: 0,
                          left: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6.5, vertical: 3),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                  colors: rColors,
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight),
                              borderRadius: const BorderRadius.only(
                                  bottomRight: Radius.circular(8)),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(rTop,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w700,
                                        height: 1.1)),
                                if (rSub != null)
                                  Text(rSub,
                                      style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w900,
                                          height: 1.1)),
                              ],
                            ),
                          ),
                        ),
                        if (rating > 0 && rating < 8.0)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5.5, vertical: 2),
                              decoration: BoxDecoration(
                                  color: Colors.black.withOpacity(0.55),
                                  borderRadius: BorderRadius.circular(5)),
                              child: Text(rating.toStringAsFixed(1),
                                  style: const TextStyle(
                                      color: Color(0xFFFBBF24),
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800)),
                            ),
                          ),
                        if (badge.isNotEmpty)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(8, 22, 8, 6),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [
                                    Colors.black.withOpacity(0.86),
                                    Colors.black.withOpacity(0.35),
                                    Colors.transparent
                                  ],
                                ),
                              ),
                              alignment: Alignment.bottomLeft,
                              child: Text(
                                badge,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Color(0xFFE5E7EB),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600),
                              ),
                            ),
                          ),
                        AnimatedOpacity(
                          opacity: active ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 160),
                          child: Container(
                            color: Colors.black.withOpacity(0.18),
                            alignment: Alignment.center,
                            child: Container(
                              width: 42,
                              height: 42,
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.92),
                                shape: BoxShape.circle,
                                boxShadow: const [
                                  BoxShadow(
                                      color: Colors.black26, blurRadius: 12)
                                ],
                              ),
                              child: const Icon(Icons.play_arrow_rounded,
                                  color: Color(0xFF0E111B), size: 25),
                            ),
                          ),
                        ),
                        if (isReflective)
                          IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [
                                    theme.colorScheme.onSurface
                                        .withOpacity(0.14),
                                    Colors.transparent,
                                    theme.colorScheme.onSurface
                                        .withOpacity(0.05)
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 8, 2, 2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight:
                              active ? FontWeight.w700 : FontWeight.w600,
                          color: active
                              ? (isDark
                                  ? Colors.white
                                  : theme.colorScheme.primary)
                              : theme.colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle.isNotEmpty
                            ? subtitle
                            : (badge.isNotEmpty ? badge : '精选热映'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(fontSize: 11.5, color: theme.hintColor),
                      ),
                    ],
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
