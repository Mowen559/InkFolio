import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';
import '../theme/deep_ui_tokens.dart';
import 'dsl_action_types.dart';
import 'dsl_media_network_image.dart';
import 'dsl_poster_template_runtime.dart';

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
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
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
    final cfg = DslPosterStyleConfig.resolve(
      tokens: tokens,
      node: widget.node,
      props: widget.props,
      defaultRatio: 0.70,
      defaultRadius: isReflective ? tokens.radiusLg : tokens.radiusCard,
    );

    final card = RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: TvFocusable(
          scaleMultiplier: 1.045,
          borderRadius: BorderRadius.circular(cfg.radius),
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
                    duration: const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    transform: Matrix4.translationValues(0, active ? -2.5 : 0, 0),
                    decoration: BoxDecoration(
                      color: tokens.surfaceSubtle,
                      borderRadius: BorderRadius.circular(cfg.radius),
                      border: cfg.showBorder
                          ? Border.all(
                              color: isFocused
                                  ? tokens.accent
                                  : (active
                                      ? tokens.borderStrong
                                      : tokens.borderSubtle.withOpacity(isDark ? 0.65 : 0.7)),
                              width: isFocused ? 2.0 : (active ? 1.0 : 0.6),
                            )
                          : null,
                      boxShadow: [
                        BoxShadow(
                          color: tokens.shadowColor.withOpacity(active
                              ? (isDark ? 0.50 : 0.16)
                              : (isDark ? 0.26 : 0.06)),
                          blurRadius: active ? tokens.shadowElevatedBlur : tokens.shadowCardBlur,
                          offset: Offset(0, active ? 8 : 3),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedScale(
                          scale: active ? 1.035 : 1.0,
                          duration: const Duration(milliseconds: 280),
                          curve: Curves.easeOutCubic,
                          child: buildDslNetworkOrPlaceholderImage(
                            cover,
                            ratio: cfg.aspectRatio,
                            fallbackReferer:
                                referer.isNotEmpty ? referer : null,
                          ),
                        ),
                        if (rating > 0)
                          Positioned(
                            top: 7,
                            right: 7,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5.5, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.black.withOpacity(0.56),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: Colors.white.withOpacity(0.16),
                                  width: 0.5,
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.star_rounded,
                                      size: 10.5, color: Color(0xFFFBBF24)),
                                  const SizedBox(width: 2),
                                  Text(
                                    rating.toStringAsFixed(1),
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        if (badge.isNotEmpty)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            child: Container(
                              padding: const EdgeInsets.fromLTRB(8, 26, 8, 7),
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [
                                    Colors.black.withOpacity(0.84),
                                    Colors.black.withOpacity(0.28),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                              alignment: Alignment.bottomLeft,
                              child: Text(
                                badge,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withOpacity(0.92),
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ),
                        AnimatedOpacity(
                          opacity: active ? 1.0 : 0.0,
                          duration: const Duration(milliseconds: 180),
                          child: Container(
                            color: Colors.black.withOpacity(0.18),
                            alignment: Alignment.center,
                            child: Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.22),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: Colors.white.withOpacity(0.45),
                                  width: 1.0,
                                ),
                              ),
                              child: const Icon(Icons.play_arrow_rounded,
                                  color: Colors.white, size: 22),
                            ),
                          ),
                        ),
                        if (isReflective)
                          IgnorePointer(
                            child: Align(
                              alignment: Alignment.topCenter,
                              child: Container(
                                height: 1,
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [
                                      Colors.transparent,
                                      Colors.white.withOpacity(0.45),
                                      Colors.transparent,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(2, 7, 2, 1),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 13,
                          letterSpacing: -0.1,
                          fontWeight:
                              active ? FontWeight.w600 : FontWeight.w500,
                          color: active
                              ? (isDark ? Colors.white : tokens.accent)
                              : tokens.textPrimary,
                        ),
                      ),
                      if (subtitle.isNotEmpty) ...[
                        const SizedBox(height: 1.5),
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: tokens.textMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
    return DslPosterTemplateRuntime.wrapCardEffects(
      child: card,
      style: cfg,
      index: widget.index,
    );
  }
}
