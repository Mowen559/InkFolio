import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';
import '../theme/deep_ui_tokens.dart';
import 'dsl_atomic_and_cards.dart';
import 'dsl_poster_template_runtime.dart';
import 'dsl_v3_style_tokens.dart';

/// 2:3 媒体海报卡；沉浸版将标题与统计覆盖在图片底部，并支持 L1/L2 样式令牌与动效覆写。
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
    final tokens = DeepUiTokens.of(context);
    final isDark = tokens.brightness == Brightness.dark;
    final rec = widget.record;
    final title =
        '${widget.props['title'] ?? rec['title'] ?? rec['name'] ?? '未命名'}';
    final cover = HikerImageUrl.promoteToUltraHd(
      '${widget.props['cover'] ?? rec['cover'] ?? rec['pic'] ?? ''}',
    );
    final badge = '${widget.props['badge'] ?? rec['badge'] ?? ''}'.trim();
    final referer = '${widget.props['referer'] ?? rec['referer'] ?? ''}'.trim();
    final immersive = widget.variant == 'immersive-poster';

    final cfg = DslPosterStyleConfig.resolve(
      tokens: tokens,
      node: widget.node,
      props: widget.props,
      defaultRatio: 2 / 3,
      defaultRadius: immersive ? tokens.radiusLg : tokens.radiusCard,
      defaultMaskHeight: immersive ? 112.0 : 44.0,
    );

    final card = RepaintBoundary(
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: TvFocusable(
          scaleMultiplier: 1.035,
          borderRadius: BorderRadius.circular(cfg.radius),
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
                  aspectRatio: cfg.aspectRatio,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    transform: Matrix4.translationValues(0, active ? -3.0 : 0.0, 0),
                    decoration: BoxDecoration(
                      color: tokens.surface,
                      borderRadius: BorderRadius.circular(cfg.radius),
                      border: cfg.showBorder
                          ? Border.all(
                              color: isFocused
                                  ? tokens.accent
                                  : (active
                                      ? tokens.borderStrong
                                      : (isDark ? tokens.specularHighlight : tokens.borderSubtle)),
                              width: isFocused ? 2.0 : (active ? 1.2 : 0.75),
                            )
                          : null,
                      boxShadow: [
                        BoxShadow(
                          color: tokens.shadowColor.withOpacity(
                            active ? (isDark ? 0.56 : 0.16) : (isDark ? 0.30 : 0.06),
                          ),
                          blurRadius: active ? tokens.shadowElevatedBlur : tokens.shadowCardBlur,
                          offset: Offset(0, active ? 7 : 3),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        AnimatedScale(
                          scale: active ? 1.04 : 1.0,
                          duration: const Duration(milliseconds: 220),
                          curve: Curves.easeOutCubic,
                          child: DslAtomicAndCards.buildNetworkOrPlaceholderImage(
                            cover,
                            ratio: cfg.aspectRatio,
                            fallbackReferer: referer.isNotEmpty ? referer : null,
                          ),
                        ),
                        if (!immersive)
                          IgnorePointer(
                            child: AnimatedOpacity(
                              opacity: active ? 1.0 : 0.0,
                              duration: const Duration(milliseconds: 170),
                              child: Container(
                                color: Colors.black.withOpacity(0.16),
                                alignment: Alignment.center,
                                child: Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.22),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: Colors.white.withOpacity(0.45),
                                      width: 1.0,
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.play_arrow_rounded,
                                    color: Colors.white,
                                    size: 22,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        if (cfg.maskHeight > 0)
                          Align(
                            alignment: Alignment.bottomCenter,
                            child: Container(
                              height: cfg.maskHeight,
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Color(0x3A000000),
                                    Color(0xCE000000),
                                  ],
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
                                    height: 1.18,
                                  ),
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
                                      height: 1.1,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          )
                        else if (badge.isNotEmpty)
                          Align(
                            alignment: DslV3StyleTokens.resolveStackAlignment(cfg.badgeAnchor),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                              child: _buildBadgeOverlay(badge, cfg.badgeAnchor),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (!immersive) ...[
                  SizedBox(height: tokens.spaceXs + 1),
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.left,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                      color: active ? tokens.accent : tokens.textPrimary,
                    ),
                  ),
                ],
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

  Widget _buildBadgeOverlay(String badge, String anchor) {
    if (anchor == 'bottomLeft' || anchor == 'bottomOverlay') {
      return Text(
        badge,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.left,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w500,
        ),
      );
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.56),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withOpacity(0.24), width: 0.6),
      ),
      child: Text(
        badge,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
