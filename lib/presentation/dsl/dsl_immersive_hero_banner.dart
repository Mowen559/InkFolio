import 'dart:async';
import 'package:flutter/material.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_atomic_and_cards.dart';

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
    final isWide = MediaQuery.sizeOf(context).width >= 720;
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
    final cover = HikerImageUrl.promoteToUltraHd('${cur['backdrop'] ?? cur['banner'] ?? cur['cover'] ?? cur['pic'] ?? ''}');
    final referer = '${cur['referer'] ?? ''}'.trim();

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
          borderRadius: BorderRadius.zero,
          onTap: () => widget.onTrigger(
            widget.node.onClick,
            item: cur,
            index: safeIdx,
            event: {'__siblingItems': items},
          ),
          builder: (_, focused) => Container(
            width: double.infinity,
            height: height,
            decoration: BoxDecoration(
              color: canvas,
              border: focused ? Border.all(color: theme.colorScheme.primary, width: 2.0) : null,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 420),
                  child: SizedBox.expand(
                    key: ValueKey('immersive_hero_${safeIdx}_$cover'),
                    child: cover.isNotEmpty
                        ? HikerImage(
                            imageUrl: cover,
                            fit: BoxFit.cover,
                            fallbackReferer: referer.isNotEmpty ? referer : null,
                          )
                        : Container(color: theme.colorScheme.primary.withOpacity(0.12)),
                  ),
                ),
                // 顶部柔和暗角：保证悬浮切源胶囊在亮海报上依旧清晰可读
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.center,
                      colors: [Colors.black.withOpacity(0.32), Colors.transparent],
                    ),
                  ),
                ),
                // 底部多段融色渐变：自然衔接页面背景色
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
                Positioned(
                  left: 22,
                  right: 22,
                  bottom: 16,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (badge.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.onSurface.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            badge,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.onSurface.withOpacity(0.76),
                            ),
                          ),
                        ),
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
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: List.generate(items.length, (i) {
                            final active = i == safeIdx;
                            return GestureDetector(
                              onTap: () => setState(() => _idx = i),
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 180),
                                margin: const EdgeInsets.symmetric(horizontal: 3),
                                width: active ? 18 : 6,
                                height: 5,
                                decoration: BoxDecoration(
                                  color: active
                                      ? theme.colorScheme.onSurface
                                      : theme.colorScheme.onSurface.withOpacity(0.28),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                              ),
                            );
                          }),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
