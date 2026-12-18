import 'dart:ui';
import 'package:flutter/material.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';

/// 高定剧集瓷砖（悬停微透高亮 + 聚焦主色渐变发光 + 播放微标）
class DslEpisodeTile extends StatefulWidget {
  final String label;
  final String? tooltip;
  final bool autoFocus;
  final bool selected;
  final bool isPlaying;
  final VoidCallback onTap;

  const DslEpisodeTile({
    super.key,
    required this.label,
    this.tooltip,
    required this.autoFocus,
    this.selected = false,
    this.isPlaying = false,
    required this.onTap,
  });

  @override
  State<DslEpisodeTile> createState() => _DslEpisodeTileState();
}

class _DslEpisodeTileState extends State<DslEpisodeTile> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;

    final isCompact = MediaQuery.sizeOf(context).width < 480;
    final rawTooltip = widget.tooltip?.trim();
    final tile = MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: TvFocusable(
        autoFocus: widget.autoFocus,
        scaleMultiplier: 1.03,
        borderRadius: BorderRadius.circular(12),
        onTap: widget.onTap,
        builder: (_, isFocused) {
          final isHighlighted = widget.selected || widget.isPlaying;
          final active = isFocused || _hovered || isHighlighted;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            width: double.infinity,
            height: double.infinity,
            alignment: Alignment.center,
            padding: EdgeInsets.symmetric(horizontal: isCompact ? 6 : 10, vertical: 5),
            decoration: BoxDecoration(
              gradient: isFocused
                  ? LinearGradient(colors: [accent, accent.withOpacity(0.82)])
                  : ((_hovered || isHighlighted)
                      ? LinearGradient(
                          colors: [
                            accent.withOpacity(isDark ? 0.24 : 0.14),
                            accent.withOpacity(isDark ? 0.13 : 0.06),
                          ],
                        )
                      : null),
              color: active ? null : (isDark ? Colors.white.withOpacity(0.08) : Colors.white.withOpacity(0.68)),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isFocused
                    ? accent
                    : (isHighlighted
                        ? accent.withOpacity(0.82)
                        : (_hovered
                            ? accent.withOpacity(0.55)
                            : (isDark ? Colors.white.withOpacity(0.12) : Colors.black.withOpacity(0.06)))),
                width: (isFocused || isHighlighted) ? 1.25 : (_hovered ? 1.1 : 0.8),
              ),
              boxShadow: isFocused
                  ? [BoxShadow(color: accent.withOpacity(0.28), blurRadius: 10, offset: const Offset(0, 3))]
                  : null,
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    widget.label,
                    maxLines: 2,
                    textAlign: TextAlign.center,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: isCompact ? 11.5 : 12,
                      height: 1.24,
                      fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                      color: isFocused
                          ? Colors.white
                          : (active ? accent : theme.colorScheme.onSurface.withOpacity(0.88)),
                    ),
                  ),
                ),
                if (active) ...[
                  const SizedBox(width: 4),
                  Icon(
                    widget.isPlaying
                        ? Icons.equalizer_rounded
                        : (widget.selected && !isFocused && !_hovered
                            ? Icons.history_rounded
                            : Icons.play_arrow_rounded),
                    size: 14,
                    color: isFocused ? Colors.white : accent,
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
    if (rawTooltip != null && rawTooltip.isNotEmpty && rawTooltip != widget.label) {
      return Tooltip(
        message: rawTooltip,
        waitDuration: const Duration(milliseconds: 400),
        child: tile,
      );
    }
    return tile;
  }
}

/// 旗舰横版 16:9 分集剧照卡片（带悬浮高光框、分集标题与副标题/时长）
class DslEpisodeStillCard extends StatefulWidget {
  final String title;
  final String subtitle;
  final String imageUrl;
  final String fallbackImageUrl;
  final bool isPosterFallback;
  final String referer;
  final bool selected;
  final bool autoFocus;
  final VoidCallback onTap;

  const DslEpisodeStillCard({
    super.key,
    required this.title,
    this.subtitle = '',
    this.imageUrl = '',
    this.fallbackImageUrl = '',
    this.isPosterFallback = false,
    this.referer = '',
    this.selected = false,
    this.autoFocus = false,
    required this.onTap,
  });

  @override
  State<DslEpisodeStillCard> createState() => _DslEpisodeStillCardState();
}

class _DslEpisodeStillCardState extends State<DslEpisodeStillCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = theme.colorScheme.primary;
    final img = HikerImageUrl.promoteToUltraHd(widget.imageUrl);
    final fbImg = HikerImageUrl.promoteToUltraHd(widget.fallbackImageUrl);
    final ref = widget.referer.trim().isNotEmpty ? widget.referer.trim() : null;

    Widget buildPlaceholder() => DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                accent.withOpacity(isDark ? 0.28 : 0.16),
                isDark ? const Color(0xFF151D2F) : const Color(0xFFE2E8F0),
              ],
            ),
          ),
          child: Center(
            child: Icon(Icons.play_circle_outline_rounded, size: 32, color: accent.withOpacity(0.75)),
          ),
        );

    Widget buildFallbackArtwork() {
      if (fbImg.isEmpty) return buildPlaceholder();
      if (!widget.isPosterFallback) {
        return HikerImage(imageUrl: fbImg, fit: BoxFit.cover, fallbackReferer: ref, errorWidget: buildPlaceholder());
      }
      return Stack(
        fit: StackFit.expand,
        children: [
          ImageFiltered(
            imageFilter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: Transform.scale(
              scale: 1.15,
              child: HikerImage(imageUrl: fbImg, fit: BoxFit.cover, fallbackReferer: ref, errorWidget: buildPlaceholder()),
            ),
          ),
          DecoratedBox(decoration: BoxDecoration(color: Colors.black.withOpacity(0.24))),
          Center(
            child: HikerImage(
              imageUrl: fbImg,
              fit: BoxFit.contain,
              fallbackReferer: ref,
              errorWidget: buildPlaceholder(),
            ),
          ),
        ],
      );
    }

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: TvFocusable(
        autoFocus: widget.autoFocus,
        scaleMultiplier: 1.03,
        borderRadius: BorderRadius.circular(14),
        onTap: widget.onTap,
        builder: (_, isFocused) {
          final active = widget.selected || isFocused || _hovered;
          return SizedBox(
            width: 214,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: active
                          ? accent
                          : (isDark ? Colors.white.withOpacity(0.12) : Colors.black.withOpacity(0.08)),
                      width: active ? 2.0 : 0.8,
                    ),
                    boxShadow: active
                        ? [BoxShadow(color: accent.withOpacity(0.24), blurRadius: 12, offset: const Offset(0, 4))]
                        : null,
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: AspectRatio(
                    aspectRatio: 16 / 9,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (img.isNotEmpty)
                          HikerImage(
                            imageUrl: img,
                            fit: BoxFit.cover,
                            fallbackReferer: ref,
                            errorWidget: buildFallbackArtwork(),
                          )
                        else
                          buildFallbackArtwork(),
                        Positioned(
                          right: 8,
                          bottom: 8,
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: Colors.black.withOpacity(0.55),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.play_arrow_rounded, size: 16, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 7),
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                    color: active ? accent : theme.colorScheme.onSurface,
                  ),
                ),
                if (widget.subtitle.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    widget.subtitle.trim(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: theme.hintColor),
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
