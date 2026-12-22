import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import '../../core/device/deep_breakpoints.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_atomic_and_cards.dart';
import 'dsl_immersive_hero_deck.dart';

/// 沉浸式全幅大海报轮播（`HeroBanner(variant: "immersive-backdrop")`）：
/// 顶出血全幅海报 + 底部渐隐融合页面底色 + 居中片名与细长条/圆点指示器。
class DslImmersiveHeroBanner extends StatefulWidget {
  final DeepNodeDefinition node;
  final List<Map<String, dynamic>> slides;
  final bool fullBleed;
  final DslActionCallback onTrigger;

  const DslImmersiveHeroBanner({
    super.key,
    required this.node,
    required this.slides,
    this.fullBleed = true,
    required this.onTrigger,
  });

  static bool hasDedicatedWideBackdrop(Map<String, dynamic> slide) {
    final backdrop = '${slide['backdrop'] ?? ''}'.trim();
    final banner = '${slide['banner'] ?? ''}'.trim();
    final cover = '${slide['cover'] ?? slide['pic'] ?? ''}'.trim();
    if (backdrop.isNotEmpty && backdrop != cover) return true;
    return banner.isNotEmpty && cover.isNotEmpty && banner != cover;
  }

  @override
  State<DslImmersiveHeroBanner> createState() => _DslImmersiveHeroBannerState();
}

class _DslImmersiveHeroBannerState extends State<DslImmersiveHeroBanner> {
  int _idx = 0;
  Timer? _timer;
  bool _paused = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 6), (_) {
      final len = widget.slides.length.clamp(0, 6);
      if (mounted && !_paused && len > 1) setState(() => _idx = (_idx + 1) % len);
    });
  }

  @override
  void didUpdateWidget(covariant DslImmersiveHeroBanner oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_idx >= widget.slides.length) _idx = 0;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _stepSlide(int delta, int count) {
    if (count <= 1) return;
    setState(() => _idx = (_idx + delta + count) % count);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isWide = DeepBreakpoints.canSplitColumns(MediaQuery.sizeOf(context).width);
    final topSafe = widget.fullBleed ? MediaQuery.viewPaddingOf(context).top : 0.0;
    final height = (isWide ? 400.0 : 356.0) + (isWide ? 0.0 : topSafe * 0.6);
    final items = widget.slides.take(6).toList(growable: false);
    final canvas = theme.scaffoldBackgroundColor == Colors.transparent
        ? theme.colorScheme.surface
        : theme.scaffoldBackgroundColor;

    if (items.isEmpty) {
      return Container(
        height: isWide ? 240 : 220 + topSafe,
        width: double.infinity,
        padding: EdgeInsets.fromLTRB(24, topSafe + 48, 24, 24),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [theme.colorScheme.primary.withOpacity(0.14), canvas],
          ),
        ),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.movie_filter_rounded, size: 30, color: theme.colorScheme.primary),
            const SizedBox(height: 10),
            Text('暂无片单内容', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: theme.colorScheme.onSurface)),
            const SizedBox(height: 4),
            Text('请在上方切换或添加影视源', style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
          ],
        ),
      );
    }

    final safeIdx = _idx.clamp(0, items.length - 1);
    final cur = items[safeIdx];
    final title = '${cur['title'] ?? cur['name'] ?? ''}';
    final badge = '${cur['badge'] ?? cur['subtitle'] ?? ''}'.trim();
    final description = '${cur['description'] ?? ''}'.trim();
    final year = '${cur['year'] ?? ''}'.trim();
    final region = '${cur['region'] ?? ''}'.trim();
    final rawRating = '${cur['rating'] ?? ''}'.trim();
    final rating = (rawRating.isNotEmpty && rawRating != '0' && rawRating != '0.0') ? rawRating : '';
    final cover = HikerImageUrl.promoteToUltraHd('${cur['backdrop'] ?? cur['banner'] ?? cur['cover'] ?? cur['pic'] ?? ''}');
    final referer = '${cur['referer'] ?? ''}'.trim();
    final useWidePortraitShowcase =
        isWide && cover.isNotEmpty && !DslImmersiveHeroBanner.hasDedicatedWideBackdrop(cur);
    final effectiveHeight = useWidePortraitShowcase ? 276.0 : height;
    final metaPieces = <String>[
      if (year.isNotEmpty) year,
      if (region.isNotEmpty) region,
      if (rating.isNotEmpty) '★ $rating',
    ];
    final metaSummary = metaPieces.join(' · ');

    return MouseRegion(
      onEnter: (_) => _paused = true,
      onExit: (_) => _paused = false,
      child: GestureDetector(
        onHorizontalDragEnd: (d) {
          final vx = d.primaryVelocity ?? 0;
          if (vx < -200) _stepSlide(1, items.length);
          if (vx > 200) _stepSlide(-1, items.length);
        },
        child: TvFocusable(
          scaleMultiplier: 1.0,
          borderRadius: BorderRadius.circular(useWidePortraitShowcase ? 20 : 0),
          onTap: () => widget.onTrigger(
            widget.node.onClick,
            item: cur,
            index: safeIdx,
            event: {'__siblingItems': items},
          ),
          builder: (_, focused) => ClipRRect(
            borderRadius: BorderRadius.circular(useWidePortraitShowcase ? 20 : 0),
            child: Container(
              width: double.infinity,
              height: effectiveHeight,
              decoration: BoxDecoration(
                color: useWidePortraitShowcase ? const Color(0xFF151822) : canvas,
                borderRadius: BorderRadius.circular(useWidePortraitShowcase ? 20 : 0),
                border: focused
                    ? Border.all(color: theme.colorScheme.primary, width: 2.0)
                    : (useWidePortraitShowcase
                        ? Border.all(color: Colors.white.withOpacity(0.14), width: 0.9)
                        : null),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  AnimatedSwitcher(
                    duration: const Duration(milliseconds: 420),
                    child: SizedBox.expand(
                      key: ValueKey('immersive_hero_${safeIdx}_$cover'),
                      child: cover.isNotEmpty
                          ? (useWidePortraitShowcase
                              ? ImageFiltered(
                                  imageFilter: ImageFilter.blur(sigmaX: 30, sigmaY: 30),
                                  child: Transform.scale(
                                    scale: 1.16,
                                    child: Opacity(
                                      opacity: 0.85,
                                      child: HikerImage(
                                        imageUrl: cover,
                                        fit: BoxFit.cover,
                                        fallbackReferer: referer.isNotEmpty ? referer : null,
                                      ),
                                    ),
                                  ),
                                )
                              : HikerImage(
                                  imageUrl: cover,
                                  fit: BoxFit.cover,
                                  fallbackReferer: referer.isNotEmpty ? referer : null,
                                ))
                          : Container(color: theme.colorScheme.primary.withOpacity(0.12)),
                    ),
                  ),
                  if (useWidePortraitShowcase)
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomLeft,
                          end: Alignment.topRight,
                          colors: [Color(0xDE10131A), Color(0x9A171B25), Color(0x3D0E1016)],
                        ),
                      ),
                    )
                  else ...[
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.center,
                          colors: [Colors.black.withOpacity(0.32), Colors.transparent],
                        ),
                      ),
                    ),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          stops: const [0.36, 0.72, 0.90, 1.0],
                          colors: [
                            Colors.transparent,
                            canvas.withOpacity(0.56),
                            canvas.withOpacity(0.94),
                            canvas,
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (useWidePortraitShowcase)
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (badge.isNotEmpty || metaSummary.isNotEmpty) ...[
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      children: [
                                        if (badge.isNotEmpty)
                                          _buildBadgePill(badge, darkSurface: true),
                                        if (metaSummary.isNotEmpty)
                                          _buildBadgePill(metaSummary, darkSurface: true),
                                      ],
                                    ),
                                    const SizedBox(height: 10),
                                  ],
                                  Text(
                                    title,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 30,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.2,
                                      height: 1.15,
                                      color: Colors.white,
                                    ),
                                  ),
                                  if (description.isNotEmpty &&
                                      description != badge &&
                                      description != title) ...[
                                    const SizedBox(height: 8),
                                    Text(
                                      description,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13,
                                        height: 1.4,
                                        color: Colors.white.withOpacity(0.76),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 16),
                                  Wrap(
                                    spacing: 14,
                                    runSpacing: 10,
                                    crossAxisAlignment: WrapCrossAlignment.center,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                                        decoration: BoxDecoration(
                                          color: theme.colorScheme.primary,
                                          borderRadius: BorderRadius.circular(999),
                                        ),
                                        child: const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.play_arrow_rounded, size: 17, color: Colors.white),
                                            SizedBox(width: 4),
                                            Text(
                                              '立即观看',
                                              style: TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w700,
                                                color: Colors.white,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (items.length > 1)
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            _buildStepIconButton(Icons.chevron_left_rounded, () => _stepSlide(-1, items.length)),
                                            const SizedBox(width: 6),
                                            _buildIndicators(theme, items.length, safeIdx, MainAxisAlignment.start, darkSurface: true),
                                            const SizedBox(width: 6),
                                            _buildStepIconButton(Icons.chevron_right_rounded, () => _stepSlide(1, items.length)),
                                          ],
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 24),
                            DslImmersiveHeroDeck(
                              items: items,
                              activeIndex: safeIdx,
                              primaryCover: cover,
                              primaryReferer: referer,
                              onSelectSlide: (idx) => setState(() => _idx = idx),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Positioned(
                      left: 22,
                      right: 22,
                      bottom: 16,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (badge.isNotEmpty) ...[
                            _buildBadgePill(badge, theme: theme),
                            const SizedBox(height: 6),
                          ],
                          Text(
                            title,
                            maxLines: 2,
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: isWide ? 28 : 22,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.2,
                              height: 1.18,
                              color: theme.colorScheme.onSurface,
                            ),
                          ),
                          if (items.length > 1) ...[
                            const SizedBox(height: 10),
                            _buildIndicators(theme, items.length, safeIdx, MainAxisAlignment.center),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStepIconButton(IconData icon, VoidCallback onTap) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.14),
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 16, color: Colors.white),
        ),
      );

  Widget _buildBadgePill(String badge, {ThemeData? theme, bool darkSurface = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          color: darkSurface
              ? Colors.white.withOpacity(0.16)
              : (theme?.colorScheme.onSurface.withOpacity(0.08) ?? Colors.black12),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          badge,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: darkSurface
                ? Colors.white.withOpacity(0.92)
                : (theme?.colorScheme.onSurface.withOpacity(0.76) ?? Colors.black87),
          ),
        ),
      );

  Widget _buildIndicators(
    ThemeData theme,
    int count,
    int safeIdx,
    MainAxisAlignment alignment, {
    bool darkSurface = false,
  }) =>
      Row(
        mainAxisAlignment: alignment,
        children: List.generate(count, (i) {
          final active = i == safeIdx;
          return GestureDetector(
            onTap: () => setState(() => _idx = i),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: active ? 18 : 6,
              height: 5,
              decoration: BoxDecoration(
                color: darkSurface
                    ? (active ? Colors.white : Colors.white.withOpacity(0.36))
                    : (active
                        ? theme.colorScheme.onSurface
                        : theme.colorScheme.onSurface.withOpacity(0.28)),
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          );
        }),
      );
}
