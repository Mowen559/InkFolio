import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../../domain/dsl/deep_page_models.dart';
import '../components/hiker_image.dart';
import '../components/tv_focus_navigation.dart';
import '../components/tv_focus_reveal.dart';
import '../components/tv_focusable_card.dart';
import 'dsl_atomic_and_cards.dart';
import 'dsl_hero_overlays.dart';

/// 对标国内主流视频客户端（优酷/爱奇艺/腾讯视频 PC 端）的全景通栏巨幕舞台：
/// 顶部/左侧/底部平滑溶入暗房画布 + 左下主标题/元数据/单行看点 + 右上 `< 1 / N >` 翻页 + 5 列 16:10 横版联动剧照坞。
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
  static const int _maxSlides = 10;
  static const int _dockPageSize = 5;

  int _activeIdx = 0;
  bool _paused = false;
  final _heroGroup = FocusNode(canRequestFocus: false, skipTraversal: true);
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
    final target = widget.slides.length.clamp(0, _maxSlides);
    while (_dockFocusNodes.length < target) {
      _dockFocusNodes.add(FocusNode());
    }
    while (_dockFocusNodes.length > target) {
      _dockFocusNodes.removeLast().dispose();
    }
  }

  void _startAutoPlay() {
    _autoTimer?.cancel();
    _autoTimer = Timer.periodic(const Duration(seconds: 7), (_) {
      final count = widget.slides.length.clamp(0, _maxSlides);
      if (!mounted ||
          _paused ||
          _heroGroup.hasFocus ||
          !_playFocus.canRequestFocus ||
          ModalRoute.of(context)?.isCurrent == false ||
          count <= 1) {
        return;
      }
      setState(() => _activeIdx = (_activeIdx + 1) % count);
    });
  }

  void _stepPage(int delta, int count) {
    final pages = (count / _dockPageSize).ceil().clamp(1, 10);
    if (pages <= 1) return;
    final curPage = _activeIdx ~/ _dockPageSize;
    final nextPage = (curPage + delta + pages) % pages;
    setState(() => _activeIdx = nextPage * _dockPageSize);
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _heroGroup.dispose();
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
    final topSafe = widget.fullBleed
        ? MediaQuery.of(context).viewPadding.top + (isTv ? 58.0 : 46.0)
        : 18.0;
    final items = widget.slides.take(_maxSlides).toList();
    final stageHeight = isWide ? 520.0 : 320.0;
    final theme = Theme.of(context);
    final canvasColor = theme.scaffoldBackgroundColor;
    // 始终使用深色影院底衬承载白字，避免浅色主题下出现白字叠白雾
    const cinemaDark = Color(0xFF0E1015);

    if (items.isEmpty) {
      return Container(
        height: stageHeight,
        color: canvasColor,
        alignment: Alignment.center,
        child: widget.loading
            ? SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2.2, color: theme.colorScheme.primary))
            : Text('暂无片单数据', style: TextStyle(color: theme.colorScheme.onSurfaceVariant, fontSize: 13)),
      );
    }

    final safeIdx = _activeIdx.clamp(0, items.length - 1);
    final current = items[safeIdx];
    final title = (current['title'] ?? current['name'] ?? '').toString();
    final cover = HikerImageUrl.promoteToUltraHd(
      (current['banner'] ?? current['cover'] ?? current['pic'] ?? '').toString(),
    );
    final referer = '${current['referer'] ?? ''}'.trim();
    final badge = (current['badge'] ?? '').toString().trim();
    final desc = (current['description'] ?? current['subtitle'] ?? '').toString().trim();
    final year = (current['year'] ?? '').toString().trim();
    final region = (current['region'] ?? '').toString().trim();
    final rating = double.tryParse('${current['rating'] ?? 0}') ?? 0;
    final metaParts = <String>[
      if (region.isNotEmpty) region,
      if (year.isNotEmpty) year,
      if (rating > 0) '${rating.toStringAsFixed(1)} 分',
      if (badge.isNotEmpty) badge,
    ];
    final totalPages = (items.length / _dockPageSize).ceil().clamp(1, 10);
    final currentPage = (safeIdx ~/ _dockPageSize).clamp(0, totalPages - 1);

    return Focus(
      focusNode: _heroGroup,
      canRequestFocus: false,
      skipTraversal: true,
      onFocusChange: (_) => _startAutoPlay(),
      child: MouseRegion(
        onEnter: (_) => _paused = true,
        onExit: (_) => _paused = false,
        child: Container(
          width: double.infinity,
          color: cinemaDark,
          child: Stack(
            children: [
              // 1. 全景剧照背景层（右侧超清主视觉 + 左侧柔光氛围 + 顶部/左侧/底部平滑溶出）
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 420),
                    child: Stack(
                      key: ValueKey('cinema_hero_$cover'),
                      fit: StackFit.expand,
                      children: [
                        if (cover.isNotEmpty) ...[
                          ImageFiltered(
                            imageFilter: ImageFilter.blur(sigmaX: 38, sigmaY: 38),
                            child: Transform.scale(
                              scale: 1.18,
                              child: Opacity(opacity: 0.42, child: HikerImage(imageUrl: cover, fit: BoxFit.cover, fallbackReferer: referer.isNotEmpty ? referer : null)),
                            ),
                          ),
                          Align(
                            alignment: isWide ? Alignment.centerRight : Alignment.center,
                            child: FractionallySizedBox(
                              widthFactor: isWide ? 0.78 : 1.0,
                              heightFactor: 1.0,
                              child: ShaderMask(
                                shaderCallback: (rect) => const LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [Colors.transparent, Colors.white, Colors.white],
                                  stops: [0.0, 0.28, 1.0],
                                ).createShader(rect),
                                blendMode: BlendMode.dstIn,
                                child: HikerImage(imageUrl: cover, fit: BoxFit.cover, fallbackReferer: referer.isNotEmpty ? referer : null),
                              ),
                            ),
                          ),
                        ],
                        // 顶部浮动导航可读渐变
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: topSafe + 60,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  Colors.black.withOpacity(0.54),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                        // 左侧标题区暗幕融合
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.centerLeft,
                              end: Alignment.centerRight,
                              stops: const [0.0, 0.30, 0.58, 1.0],
                              colors: [
                                cinemaDark,
                                cinemaDark.withOpacity(0.76),
                                cinemaDark.withOpacity(0.16),
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                        // 底部无缝溶入剧照坞背景与页面底色
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.bottomCenter,
                              end: Alignment.topCenter,
                              stops: const [0.0, 0.28, 0.62, 1.0],
                              colors: [
                                cinemaDark,
                                cinemaDark.withOpacity(0.86),
                                Colors.transparent,
                                Colors.transparent,
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              // 2. 前景结构层：左下大字片名 + 元数据 + 播放主按钮 + 5 列横版剧照坞
              Padding(
                padding: EdgeInsets.fromLTRB(
                  isWide ? 28 : 16,
                  topSafe + (isWide ? 56 : 74),
                  isWide ? 28 : 16,
                  isWide ? 24 : 18,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: isWide ? 520 : double.infinity,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: isWide ? 38 : 24,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              letterSpacing: -0.4,
                              height: 1.12,
                              shadows: const [
                                Shadow(
                                  color: Colors.black54,
                                  blurRadius: 16,
                                  offset: Offset(0, 3),
                                ),
                              ],
                            ),
                          ),
                          if (metaParts.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              metaParts.join('  /  '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withOpacity(0.76),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                          TvFocusable(
                            focusNode: _playFocus,
                            autoFocus: isTv,
                            scaleMultiplier: 1.04,
                            borderRadius: BorderRadius.circular(999),
                            showFocusBorder: false,
                            onTap: () => widget.onTrigger(
                              widget.node.onClick,
                              item: current,
                              index: safeIdx,
                              event: {'__siblingItems': items},
                            ),
                            onCustomKeyEvent: (node, event) {
                              if (event is! KeyDownEvent || !node.hasPrimaryFocus) {
                                return KeyEventResult.ignored;
                              }
                              if (event.logicalKey == LogicalKeyboardKey.arrowRight ||
                                  event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                                return KeyEventResult.handled;
                              }
                              if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                                  isWide &&
                                  _dockFocusNodes.isNotEmpty) {
                                TvFocusReveal.request(
                                  _dockFocusNodes[safeIdx.clamp(
                                    0,
                                    _dockFocusNodes.length - 1,
                                  )],
                                );
                                return KeyEventResult.handled;
                              }
                              if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                                return TvDirectionalTraversalPolicy.move(
                                  node,
                                  event,
                                );
                              }
                              return KeyEventResult.ignored;
                            },
                            builder: (_, isFocused) {
                              return AnimatedContainer(
                                duration: const Duration(milliseconds: 160),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 24,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: isFocused
                                      ? Colors.white
                                      : Colors.white.withOpacity(0.92),
                                  borderRadius: BorderRadius.circular(999),
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withOpacity(0.32),
                                      blurRadius: 16,
                                      offset: const Offset(0, 4),
                                    ),
                                  ],
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.play_arrow_rounded,
                                      color: Color(0xFF0E1015),
                                      size: 20,
                                    ),
                                    SizedBox(width: 4),
                                    Text(
                                      '立即播放',
                                      style: TextStyle(
                                        color: Color(0xFF0E1015),
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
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
                      const SizedBox(height: 30),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              desc,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                                color: Colors.white.withOpacity(0.88),
                              ),
                            ),
                          ),
                          if (totalPages > 1) ...[
                            const SizedBox(width: 12),
                            DslHeroDockPagerPill(
                              current: currentPage + 1,
                              total: totalPages,
                              onPrev: () => _stepPage(-1, items.length),
                              onNext: () => _stepPage(1, items.length),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 12),
                      DslHeroShowcaseDock(
                        items: items,
                        safeIdx: safeIdx,
                        startOffset: currentPage * _dockPageSize,
                        visibleCount: _dockPageSize,
                        dockFocusNodes: _dockFocusNodes,
                        playBtnFocusNode: _playFocus,
                        onJumpLeftSidebar: widget.onJumpLeftSidebar,
                        onSelectIndex: (idx) {
                          if (mounted && _activeIdx != idx) {
                            setState(() => _activeIdx = idx);
                          }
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
      ),
    );
  }
}
