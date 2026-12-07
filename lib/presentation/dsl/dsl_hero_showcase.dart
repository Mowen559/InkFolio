import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/hiker_image.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_atomic_and_cards.dart';
import 'dsl_hero_overlays.dart';

/// 优酷/爱奇艺旗舰级全景流媒体大舞台（上方通透剧照与播放主按钮 + 下方全宽横跨 8 卡交互式海报坞无缝融合）
class DslHeroShowcase extends StatefulWidget {
  final DeepNodeDefinition node;
  final List<Map<String, dynamic>> slides;
  final String variant;
  final bool fullBleed;
  final bool loading;
  final FocusNode? stageFocusNode;
  final VoidCallback? onJumpLeftSidebar;
  final DslActionCallback onTrigger;

  const DslHeroShowcase({
    super.key,
    required this.node,
    required this.slides,
    required this.variant,
    this.fullBleed = false,
    this.loading = true,
    this.stageFocusNode,
    this.onJumpLeftSidebar,
    required this.onTrigger,
  });

  @override
  State<DslHeroShowcase> createState() => _DslHeroShowcaseState();
}

class _DslHeroShowcaseState extends State<DslHeroShowcase> {
  int _activeIdx = 0;
  bool _paused = false;
  Timer? _autoTimer;
  late FocusNode _internalPlayFocus;
  final List<FocusNode> _dockFocusNodes = [];

  FocusNode get _playFocus => widget.stageFocusNode ?? _internalPlayFocus;

  @override
  void initState() {
    super.initState();
    _internalPlayFocus = FocusNode();
    _syncDockFocusNodes();
    _startAutoPlay();
  }

  @override
  void didUpdateWidget(covariant DslHeroShowcase oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncDockFocusNodes();
    if (_activeIdx >= widget.slides.length) _activeIdx = 0;
  }

  void _syncDockFocusNodes() {
    final target = widget.slides.length.clamp(0, 8);
    while (_dockFocusNodes.length < target) {
      _dockFocusNodes.add(FocusNode());
    }
    while (_dockFocusNodes.length > target) {
      _dockFocusNodes.removeLast().dispose();
    }
  }

  void _startAutoPlay() {
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(const Duration(seconds: 6), (_) {
      final count = widget.slides.length.clamp(0, 8);
      if (!mounted || _paused || count <= 1) return;
      setState(() => _activeIdx = (_activeIdx + 1) % count);
    });
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _internalPlayFocus.dispose();
    for (final n in _dockFocusNodes) {
      n.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isTv = DeviceProfile.isTv(context);
    final screenW = MediaQuery.sizeOf(context).width;
    final isWide = screenW >= 760;
    final topSafe = widget.fullBleed ? MediaQuery.of(context).viewPadding.top + (isTv ? 58.0 : 46.0) : 14.0;
    final items = widget.slides.take(8).toList();
    final stageHeight = isWide ? 536.0 : 320.0;
    const canvasColor = Color(0xFF111319);

    if (items.isEmpty) {
      return Container(
        height: stageHeight,
        color: canvasColor,
        alignment: Alignment.center,
        child: widget.loading
            ? SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.2, color: Theme.of(context).colorScheme.primary))
            : const Text('暂无片单数据', style: TextStyle(color: Colors.white54, fontSize: 13)),
      );
    }

    final safeIdx = _activeIdx.clamp(0, items.length - 1);
    final current = items[safeIdx];
    final title = (current['title'] ?? current['name'] ?? '').toString();
    final cover = HikerImageUrl.promoteToUltraHd((current['banner'] ?? current['cover'] ?? current['pic'] ?? '').toString());
    final referer = '${current['referer'] ?? ''}'.trim();
    final badge = (current['badge'] ?? '').toString();
    final desc = (current['description'] ?? current['subtitle'] ?? '').toString();
    final year = (current['year'] ?? '').toString();
    final region = (current['region'] ?? '').toString();
    final rating = double.tryParse('${current['rating'] ?? 0}') ?? 0;

    return MouseRegion(
      onEnter: (_) => _paused = true,
      onExit: (_) => _paused = false,
      child: Container(
        width: double.infinity,
        color: canvasColor,
        child: Stack(
          children: [
            // 1. 右侧明亮通透超清主视觉画幅 + 左侧色彩光晕衬底
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: isWide ? 420 : stageHeight,
              child: IgnorePointer(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 420),
                  child: Stack(
                    key: ValueKey('cinema_hero_$cover'),
                    fit: StackFit.expand,
                    children: [
                      if (cover.isNotEmpty) ...[
                        ImageFiltered(
                          imageFilter: ImageFilter.blur(sigmaX: 34, sigmaY: 34),
                          child: Transform.scale(
                            scale: 1.18,
                            child: Opacity(opacity: 0.36, child: HikerImage(imageUrl: cover, fit: BoxFit.cover, fallbackReferer: referer.isNotEmpty ? referer : null)),
                          ),
                        ),
                        Align(
                          alignment: isWide ? Alignment.centerRight : Alignment.center,
                          child: FractionallySizedBox(
                            widthFactor: isWide ? 0.72 : 1.0,
                            heightFactor: 1.0,
                            child: ShaderMask(
                              shaderCallback: (rect) => const LinearGradient(
                                begin: Alignment.centerLeft,
                                end: Alignment.centerRight,
                                colors: [Colors.transparent, Colors.white, Colors.white],
                                stops: [0.0, 0.30, 1.0],
                              ).createShader(rect),
                              blendMode: BlendMode.dstIn,
                              child: HikerImage(imageUrl: cover, fit: BoxFit.cover, fallbackReferer: referer.isNotEmpty ? referer : null),
                            ),
                          ),
                        ),
                      ],
                      // 顶部导航可读性渐变
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: topSafe + 54,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.black.withOpacity(0.58), Colors.transparent],
                            ),
                          ),
                        ),
                      ),
                      // 左侧影院暗幕柔和融合
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.centerLeft,
                            end: Alignment.centerRight,
                            stops: const [0.0, 0.32, 0.62, 1.0],
                            colors: [canvasColor, canvasColor.withOpacity(0.76), canvasColor.withOpacity(0.18), Colors.transparent],
                          ),
                        ),
                      ),
                      // 底部向黑曜石画布无缝消融（与下方海报坞融为一体）
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            stops: const [0.0, 0.28, 0.62, 1.0],
                            colors: [canvasColor, canvasColor.withOpacity(0.82), Colors.transparent, Colors.transparent],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // 2. 前景结构层：上方左侧大片信息与「▶ 播放」按钮 + 下方全宽横跨 8 卡交互海报坞
            Padding(
              padding: EdgeInsets.fromLTRB(isWide ? 26 : 16, topSafe + (isWide ? 18 : 64), isWide ? 26 : 16, isWide ? 18 : 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: isWide ? 480 : double.infinity),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: isWide ? 32 : 22,
                            fontWeight: FontWeight.w900,
                            color: Colors.white,
                            letterSpacing: 0.4,
                            shadows: const [Shadow(color: Colors.black87, blurRadius: 12, offset: Offset(0, 2))],
                          ),
                        ),
                        const SizedBox(height: 10),
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF2563EB).withOpacity(0.85),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: const Text('热播', style: TextStyle(color: Colors.white, fontSize: 10.5, fontWeight: FontWeight.w700)),
                            ),
                            if (year.isNotEmpty || region.isNotEmpty || rating > 0) ...[
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  [if (region.isNotEmpty) region, if (year.isNotEmpty) year, if (rating > 0) '${rating.toStringAsFixed(1)}分'].join(' · '),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: Colors.white.withOpacity(0.78), fontSize: 12, fontWeight: FontWeight.w500),
                                ),
                              ),
                            ],
                          ],
                        ),
                        if (desc.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            desc,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.48,
                              color: Colors.white.withOpacity(0.82),
                              shadows: const [Shadow(color: Colors.black87, blurRadius: 4)],
                            ),
                          ),
                        ],
                        if (badge.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                            'NEW  $badge',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: Color(0xFFFBBF24), fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.3),
                          ),
                        ],
                        const SizedBox(height: 14),
                        TvFocusable(
                          focusNode: _playFocus,
                          autoFocus: isTv,
                          scaleMultiplier: 1.05,
                          borderRadius: BorderRadius.circular(10),
                          showFocusBorder: false,
                          onTap: () => widget.onTrigger(
                            widget.node.onClick,
                            item: current,
                            index: safeIdx,
                            event: {'__siblingItems': items},
                          ),
                          onCustomKeyEvent: (node, event) {
                            if (event is! KeyDownEvent || !node.hasPrimaryFocus) return KeyEventResult.ignored;
                            if (event.logicalKey == LogicalKeyboardKey.arrowRight && items.length > 1) {
                              setState(() => _activeIdx = (safeIdx + 1) % items.length);
                              return KeyEventResult.handled;
                            }
                            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                              if (safeIdx > 0) {
                                setState(() => _activeIdx = safeIdx - 1);
                                return KeyEventResult.handled;
                              }
                              if (widget.onJumpLeftSidebar != null) {
                                widget.onJumpLeftSidebar!();
                                return KeyEventResult.handled;
                              }
                            }
                            if (event.logicalKey == LogicalKeyboardKey.arrowDown && isWide && _dockFocusNodes.isNotEmpty) {
                              _dockFocusNodes[safeIdx.clamp(0, _dockFocusNodes.length - 1)].requestFocus();
                              return KeyEventResult.handled;
                            }
                            if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                              if (node.focusInDirection(TraversalDirection.up)) return KeyEventResult.handled;
                            }
                            return KeyEventResult.ignored;
                          },
                          builder: (_, isFocused) {
                            _paused = isFocused;
                            return AnimatedContainer(
                              duration: const Duration(milliseconds: 160),
                              padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 10),
                              decoration: BoxDecoration(
                                color: isFocused ? Colors.white : Colors.white.withOpacity(0.18),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: isFocused ? Colors.white : Colors.white.withOpacity(0.24), width: 1.4),
                                boxShadow: isFocused
                                    ? [BoxShadow(color: Colors.white.withOpacity(0.32), blurRadius: 16, offset: const Offset(0, 4))]
                                    : null,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.play_arrow_rounded, color: isFocused ? const Color(0xFF111319) : Colors.white, size: 22),
                                  const SizedBox(width: 5),
                                  Text(
                                    '播放',
                                    style: TextStyle(
                                      color: isFocused ? const Color(0xFF111319) : Colors.white,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.5,
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                  if (isWide && items.length > 1) ...[
                    const SizedBox(height: 24),
                    DslHeroShowcaseDock(
                      items: items,
                      safeIdx: safeIdx,
                      dockFocusNodes: _dockFocusNodes,
                      playBtnFocusNode: _playFocus,
                      onJumpLeftSidebar: widget.onJumpLeftSidebar,
                      onSelectIndex: (idx) {
                        if (mounted && _activeIdx != idx) setState(() => _activeIdx = idx);
                      },
                      onTapItem: (it, idx) => widget.onTrigger(
                        widget.node.onClick,
                        item: it,
                        index: idx,
                        event: {'__siblingItems': items},
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
