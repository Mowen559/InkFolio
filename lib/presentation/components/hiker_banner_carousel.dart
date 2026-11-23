import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/device/device_profile.dart';
import '../../domain/models/rule_item.dart';
import 'hiker_image.dart';
import 'immersive_hero_layout.dart';
import 'tv_focusable_card.dart';

/// 动漫/影视电影级 Hero 轮播海报大舞台 (HikerBannerCarousel)
/// 100% 对齐 deepcloud-ui 的 BannerCarousel.tsx 流媒体沉浸式设计：
/// 1. 全景沉浸式大背景海报 + Ambient Glow 底层环境光晕发散 / 全通顶巨幕无边框模式
/// 2. 顶部保护暗角 + 左侧深邃雾化渐变 + 底部无缝消融渐变
/// 3. 左下角影视信息大舞台：三横杠/竖条装饰标 + 电影大标题/副标 + 剧情简介 + 毛玻璃胶囊播放按钮
/// 4. 右下角竖版 3:4 海报缩略图切换器（带片名与白框高亮），支持实时点击切换与悬停暂停自动轮播
/// 5. 5 秒平滑自动轮播与自适应悬浮分类导航叠层
class HikerBannerCarousel extends StatefulWidget {
  final RuleItem item;
  final List<RuleItem>? customSlides;
  final void Function(RuleItem item) onItemClick;
  final Function(String streamUrl)? onPlayMedia;
  final double? height;
  /// 是否开启全通顶无圆角巨幕沉浸模式（海报延伸至顶栏与按钮后方）
  final bool immersiveMode;
  /// 顶栏安全高度偏移（用于在全通顶模式下为顶栏按钮与搜索框留出避让空间）
  final double topSafePadding;
  /// 叠盖渲染在海报上的自适应主频道分类导航项
  final List<ImmersiveNavItem> overlayNavItems;
  /// 点击悬浮分类导航项回调
  final ValueChanged<ImmersiveNavItem>? onOverlayNavTap;
  /// TV 端遥控器焦点控制器
  final FocusNode? focusNode;

  const HikerBannerCarousel({
    super.key,
    required this.item,
    this.customSlides,
    required this.onItemClick,
    this.onPlayMedia,
    this.height,
    this.immersiveMode = false,
    this.topSafePadding = 0,
    this.overlayNavItems = const [],
    this.onOverlayNavTap,
    this.focusNode,
  });

  @override
  State<HikerBannerCarousel> createState() => _HikerBannerCarouselState();
}

class _HikerBannerCarouselState extends State<HikerBannerCarousel> {
  int _currentIndex = 0;
  bool _isPaused = false;
  Timer? _autoPlayTimer;
  PageController? _pageController;

  List<RuleItem> get _slides {
    if (widget.customSlides != null && widget.customSlides!.isNotEmpty) {
      return widget.customSlides!;
    }
    final rawSlides = widget.item.extra['slides'];
    if (rawSlides is List && rawSlides.isNotEmpty) {
      return rawSlides.map((s) {
        if (s is RuleItem) return s;
        if (s is Map) {
          final m = Map<String, dynamic>.from(s);
          return RuleItem.fromJson(m);
        }
        return widget.item;
      }).toList();
    }
    return [widget.item];
  }

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _currentIndex, keepPage: false);
    _startAutoPlay();
  }

  @override
  void didUpdateWidget(covariant HikerBannerCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newSlides = _slides;
    if (newSlides.isEmpty) return;

    final clampedIndex = _currentIndex.clamp(0, newSlides.length - 1);
    final slidesChanged = oldWidget.item != widget.item ||
        oldWidget.customSlides?.length != widget.customSlides?.length;

    if (clampedIndex != _currentIndex || slidesChanged) {
      final targetIndex = slidesChanged ? 0 : clampedIndex;
      if (targetIndex != _currentIndex) {
        _currentIndex = targetIndex;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _pageController?.hasClients == true) {
          _pageController!.jumpToPage(_currentIndex);
        }
      });
      _startAutoPlay();
    }
  }

  @override
  void dispose() {
    _autoPlayTimer?.cancel();
    _pageController?.dispose();
    super.dispose();
  }

  void _startAutoPlay() {
    _autoPlayTimer?.cancel();
    final total = _slides.length;
    if (total <= 1) return;

    _autoPlayTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!_isPaused && mounted && total > 1) {
        final nextIdx = (_currentIndex + 1) % total;
        _selectSlide(nextIdx, animate: true);
      }
    });
  }

  void _selectSlide(int index, {bool animate = true}) {
    if (index == _currentIndex || index < 0 || index >= _slides.length) return;
    setState(() {
      _currentIndex = index;
    });
    if (animate && _pageController?.hasClients == true) {
      _pageController?.animateToPage(
        index,
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _prevSlide() {
    final total = _slides.length;
    if (total <= 1) return;
    final prev = (_currentIndex - 1 + total) % total;
    _selectSlide(prev);
  }

  void _nextSlide() {
    final total = _slides.length;
    if (total <= 1) return;
    final next = (_currentIndex + 1) % total;
    _selectSlide(next);
  }

  /// 智能解析大标题与副标题（拆分 " / " 或多空格）
  (String, String) _resolveTitles(String rawTitle) {
    if (rawTitle.contains(' / ')) {
      final parts = rawTitle.split(' / ');
      return (parts[0].trim(), parts.sublist(1).join(' / ').trim());
    }
    if (rawTitle.contains(RegExp(r'\s{2,}'))) {
      final parts = rawTitle.split(RegExp(r'\s{2,}'));
      return (parts[0].trim(), parts.sublist(1).join(' ').trim());
    }
    return (rawTitle.trim(), '');
  }

  @override
  Widget build(BuildContext context) {
    final slides = _slides;
    if (slides.isEmpty) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final currentSlide = slides[_currentIndex.clamp(0, slides.length - 1)];

    final (mainTitle, subTitle) = _resolveTitles(
      currentSlide.title.isNotEmpty ? currentSlide.title : (widget.item.title.isNotEmpty ? widget.item.title : '精彩热播'),
    );
    final descText = (currentSlide.desc ?? widget.item.desc ?? '').trim();
    final currentImg = currentSlide.img ?? widget.item.img ?? '';

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final isWideScreen = availableWidth >= 700;
        final isTv = DeviceProfile.isTv(context);
        final isImmersive = widget.immersiveMode;
        final hasLeftNav = isImmersive && widget.overlayNavItems.isNotEmpty && (isWideScreen || isTv);
        final screenHeight = MediaQuery.of(context).size.height;

        // 计算高度：自定义高度 > 规则显式高度 > 全通顶巨幕画幅 / 常规宽屏画幅
        final double defaultHeight = isImmersive
            ? (isWideScreen
                ? (availableWidth * 0.44).clamp(430.0, 620.0)
                : (screenHeight * 0.48).clamp(340.0, 460.0))
            : (isWideScreen ? (availableWidth * 0.36).clamp(320.0, 480.0) : 230.0);
        final double carouselHeight = widget.height ?? widget.item.customHeight ?? defaultHeight;
        final radius = isImmersive ? BorderRadius.zero : BorderRadius.circular(16);

        return TvFocusable(
          focusNode: widget.focusNode,
          borderRadius: radius,
          scaleMultiplier: isImmersive ? 1.0 : (isTv ? 1.015 : 1.0),
          showFocusBorder: !isImmersive,
          showFocusShadow: !isImmersive,
          focusBorderColor: isImmersive ? Colors.white : theme.colorScheme.primary,
          onTap: () => widget.onItemClick(currentSlide),
          onCustomKeyEvent: (node, event) {
            if (event is! KeyDownEvent) return KeyEventResult.ignored;

            // 1. 遥控器左右键在轮播海报间平滑切片
            if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
              if (slides.length > 1) {
                _nextSlide();
                return KeyEventResult.handled;
              }
            } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              if (slides.length > 1) {
                if (hasLeftNav && _currentIndex == 0) {
                  return KeyEventResult.ignored;
                }
                _prevSlide();
                return KeyEventResult.handled;
              }
            } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
              final found = node.focusInDirection(TraversalDirection.up);
              if (found) return KeyEventResult.handled;
              FocusScope.of(context).previousFocus();
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
              final found = node.focusInDirection(TraversalDirection.down);
              if (found) return KeyEventResult.handled;
              FocusScope.of(context).nextFocus();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          builder: (context, isFocused) {
            return MouseRegion(
              onEnter: (_) => setState(() => _isPaused = true),
              onExit: (_) => setState(() => _isPaused = false),
              child: Container(
                margin: isImmersive ? EdgeInsets.zero : const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
                height: carouselHeight,
                width: double.infinity,
                child: Stack(
              clipBehavior: Clip.none,
              children: [
                // 🌟 1. Ambient Glow 底层环境光晕发散 (仅非全通顶卡片模式显示)
                if (!isImmersive && currentImg.isNotEmpty)
                  Positioned(
                    left: 12,
                    right: 12,
                    top: 10,
                    bottom: -8,
                    child: IgnorePointer(
                      child: ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
                        child: Opacity(
                          opacity: isDark ? 0.45 : 0.28,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(20),
                            child: HikerImage(
                              imageUrl: currentImg,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                // 🌟 2. 核心大舞台容器
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: isImmersive ? BorderRadius.zero : BorderRadius.circular(16),
                      border: isImmersive
                          ? null
                          : Border.all(
                              color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
                              width: 0.8,
                            ),
                      boxShadow: isImmersive
                          ? null
                          : [
                              BoxShadow(
                                color: Colors.black.withOpacity(isDark ? 0.35 : 0.12),
                                blurRadius: 18,
                                offset: const Offset(0, 6),
                              ),
                            ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // 背景大图 PageView 滑动切换 (keepPage: false 杜绝视口重建时图文错位)
                        PageView.builder(
                          key: ValueKey('hero_pv_${slides.length}_${slides.first.title}'),
                          controller: _pageController,
                          itemCount: slides.length,
                          onPageChanged: (idx) {
                            if (idx != _currentIndex) {
                              setState(() {
                                _currentIndex = idx;
                              });
                            }
                          },
                          itemBuilder: (ctx, idx) {
                            final s = slides[idx];
                            return GestureDetector(
                              onTap: () => widget.onItemClick(s),
                              child: HikerImage(
                                imageUrl: s.img,
                                fit: BoxFit.cover,
                              ),
                            );
                          },
                        ),

                        // 🌟 2.5 顶部暗角保护渐变 (保障全通顶顶栏、搜索框与窗口控制按钮清晰可读)
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: isImmersive ? (widget.topSafePadding + 84) : 72,
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.black.withOpacity(isImmersive ? 0.62 : 0.45),
                                    Colors.black.withOpacity(isImmersive ? 0.22 : 0.12),
                                    Colors.transparent,
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),

                        // 🌟 3. 左侧深邃雾化渐变遮罩 (保证任何背景下左侧文字与悬浮分类高对比度)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [
                                    Colors.black.withOpacity(isImmersive ? 0.78 : 0.88),
                                    Colors.black.withOpacity(isImmersive ? 0.48 : 0.65),
                                    Colors.black.withOpacity(0.18),
                                    Colors.transparent,
                                  ],
                                  stops: const [0.0, 0.34, 0.62, 1.0],
                                ),
                              ),
                            ),
                          ),
                        ),

                        // 🌟 4. 底部双层分离渐变：
                        // (a) 文本与缩略图深邃暗幕保护（浅色/深色主题均保持白字、按钮与缩略图片名高对比清晰）
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [
                                    Colors.black.withOpacity(isImmersive ? 0.86 : 0.92),
                                    Colors.black.withOpacity(isImmersive ? 0.50 : 0.45),
                                    Colors.black.withOpacity(isImmersive ? 0.14 : 0.0),
                                    Colors.transparent,
                                  ],
                                  stops: isImmersive
                                      ? const [0.0, 0.28, 0.54, 0.80]
                                      : const [0.0, 0.45, 0.75, 1.0],
                                ),
                              ),
                            ),
                          ),
                        ),
                        // (b) 最底边缘极窄柔和消融（深色主题延展 56px，浅色主题严格控制在底边 20px 内，绝不泛白淹没文字）
                        if (isImmersive)
                          Positioned(
                            left: 0,
                            right: 0,
                            bottom: 0,
                            height: isDark ? 56 : 20,
                            child: IgnorePointer(
                              child: Container(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.bottomCenter,
                                    end: Alignment.topCenter,
                                    colors: [
                                      theme.scaffoldBackgroundColor,
                                      theme.scaffoldBackgroundColor.withOpacity(0.0),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),

                        // 🌟 4.5 全通顶模式下的自适应悬浮分类导航 (宽屏左侧纵排 / 窄屏顶部横排)
                        if (isImmersive && widget.overlayNavItems.isNotEmpty)
                          ImmersiveHeroOverlayNav(
                            items: widget.overlayNavItems,
                            isWideScreen: isWideScreen,
                            isTv: isTv,
                            topSafePadding: widget.topSafePadding,
                            onItemTap: (nav) => widget.onOverlayNavTap?.call(nav),
                          ),

                        // 🌟 5. 左下角影视信息大舞台
                        Positioned(
                          left: hasLeftNav ? (isTv ? 142 : 122) : (isWideScreen ? 28 : 16),
                          bottom: isWideScreen ? 28 : 18,
                          right: isWideScreen ? (availableWidth > 960 ? 390 : 300) : 16,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // 标题行：Accent 三横杠/竖条 + 主标题 + 副标题
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  if (isImmersive)
                                    Container(
                                      margin: const EdgeInsets.only(right: 10),
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Container(width: 14, height: 2.5, decoration: BoxDecoration(color: const Color(0xFFF43F5E), borderRadius: BorderRadius.circular(2))),
                                          const SizedBox(height: 3),
                                          Container(width: 16, height: 2.5, decoration: BoxDecoration(color: const Color(0xFFF43F5E), borderRadius: BorderRadius.circular(2))),
                                          const SizedBox(height: 3),
                                          Container(width: 11, height: 2.5, decoration: BoxDecoration(color: const Color(0xFFF43F5E), borderRadius: BorderRadius.circular(2))),
                                        ],
                                      ),
                                    )
                                  else
                                    Container(
                                      width: 4,
                                      height: isWideScreen ? 22 : 18,
                                      margin: const EdgeInsets.only(right: 8),
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.primary,
                                        borderRadius: BorderRadius.circular(2),
                                        boxShadow: [
                                          BoxShadow(
                                            color: theme.colorScheme.primary.withOpacity(0.6),
                                            blurRadius: 6,
                                          ),
                                        ],
                                      ),
                                    ),
                                  Expanded(
                                    child: Text.rich(
                                      TextSpan(
                                        children: [
                                          TextSpan(
                                            text: mainTitle,
                                            style: TextStyle(
                                              fontSize: isWideScreen ? (isImmersive ? 26 : 22) : 18,
                                              fontWeight: FontWeight.w800,
                                              color: Colors.white,
                                              letterSpacing: 0.3,
                                              shadows: const [
                                                Shadow(
                                                  color: Colors.black87,
                                                  blurRadius: 8,
                                                  offset: Offset(0, 2),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (subTitle.isNotEmpty)
                                            TextSpan(
                                              text: '  $subTitle',
                                              style: TextStyle(
                                                fontSize: isWideScreen ? 14 : 12,
                                                fontWeight: FontWeight.w500,
                                                color: Colors.white.withOpacity(0.75),
                                                letterSpacing: 0.2,
                                              ),
                                            ),
                                        ],
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ],
                              ),

                              if (descText.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(
                                  descText,
                                  maxLines: isWideScreen ? 3 : 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: isWideScreen ? 13 : 11.5,
                                    color: Colors.white.withOpacity(0.84),
                                    height: 1.4,
                                    shadows: const [
                                      Shadow(
                                        color: Colors.black87,
                                        blurRadius: 4,
                                        offset: Offset(0, 1),
                                      ),
                                    ],
                                  ),
                                ),
                              ],

                              const SizedBox(height: 12),

                              // 毛玻璃胶囊播放按钮（暗色半透明磨砂底，浅色/深色背景皆高对比，TV 聚焦时高亮联动）
                              GestureDetector(
                                onTap: () => widget.onItemClick(currentSlide),
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 180),
                                  padding: EdgeInsets.symmetric(
                                    horizontal: isWideScreen ? 20 : 16,
                                    vertical: isWideScreen ? 9 : 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isImmersive
                                        ? (isFocused ? Colors.white.withOpacity(0.32) : Colors.black.withOpacity(0.42))
                                        : (isFocused ? theme.colorScheme.primary : theme.colorScheme.primary),
                                    borderRadius: BorderRadius.circular(24),
                                    border: Border.all(
                                      color: isFocused
                                          ? Colors.white
                                          : (isImmersive ? Colors.white.withOpacity(0.32) : Colors.transparent),
                                      width: isFocused ? 2.0 : 0.9,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: isFocused
                                            ? (isImmersive ? Colors.white.withOpacity(0.4) : theme.colorScheme.primary.withOpacity(0.75))
                                            : (isImmersive
                                                ? Colors.black.withOpacity(0.38)
                                                : theme.colorScheme.primary.withOpacity(0.4)),
                                        blurRadius: isFocused ? 16 : 12,
                                        spreadRadius: isFocused ? 2 : 0,
                                        offset: const Offset(0, 3),
                                      ),
                                    ],
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.play_arrow_rounded,
                                        size: isWideScreen ? 19 : 16,
                                        color: Colors.white,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        isImmersive ? '播放正片' : '立即播放',
                                        style: TextStyle(
                                          fontSize: isWideScreen ? 13 : 11.5,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                      if (isFocused && isTv && slides.length > 1) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                          decoration: BoxDecoration(
                                            color: Colors.white.withOpacity(0.25),
                                            borderRadius: BorderRadius.circular(10),
                                          ),
                                          child: Text(
                                            '◀ 左右切片 ▶',
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w600,
                                              color: Colors.white.withOpacity(0.95),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        // 🌟 6. 右下角竖版 3:4 海报缩略卡片选择器 (宽屏大舞台专属，1:1 对齐参考图)
                        if (slides.length > 1 && isWideScreen)
                          Positioned(
                            right: 22,
                            bottom: 22,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: (availableWidth * 0.44).clamp(200.0, 440.0),
                                maxHeight: isImmersive ? 132 : 72,
                              ),
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                physics: const BouncingScrollPhysics(),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: List.generate(slides.length, (idx) {
                                    final s = slides[idx];
                                    final isSelected = idx == _currentIndex;
                                    final cardW = isImmersive ? (isSelected ? 78.0 : 70.0) : (isSelected ? 92.0 : 76.0);
                                    final cardH = isImmersive ? (isSelected ? 104.0 : 94.0) : (isSelected ? 64.0 : 56.0);
                                    return GestureDetector(
                                      onTap: () => _selectSlide(idx),
                                      child: Padding(
                                        padding: const EdgeInsets.only(left: 10),
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            AnimatedContainer(
                                              duration: const Duration(milliseconds: 220),
                                              width: cardW,
                                              height: cardH,
                                              decoration: BoxDecoration(
                                                borderRadius: BorderRadius.circular(10),
                                                border: Border.all(
                                                  color: isSelected
                                                      ? (isFocused ? Colors.white : Colors.white.withOpacity(0.9))
                                                      : Colors.white.withOpacity(0.22),
                                                  width: isSelected ? (isFocused ? 2.8 : 2.2) : 1.0,
                                                ),
                                                boxShadow: isSelected
                                                    ? [
                                                        BoxShadow(
                                                          color: isFocused
                                                              ? Colors.white.withOpacity(0.4)
                                                              : Colors.black.withOpacity(0.45),
                                                          blurRadius: isFocused ? 14 : 10,
                                                          spreadRadius: isFocused ? 1.5 : 0,
                                                          offset: const Offset(0, 4),
                                                        ),
                                                      ]
                                                    : null,
                                              ),
                                              clipBehavior: Clip.antiAlias,
                                              child: Stack(
                                                fit: StackFit.expand,
                                                children: [
                                                  HikerImage(
                                                    imageUrl: s.img,
                                                    fit: BoxFit.cover,
                                                  ),
                                                  if (!isSelected)
                                                    Container(
                                                      color: Colors.black.withOpacity(0.32),
                                                    ),
                                                ],
                                              ),
                                            ),
                                            if (isImmersive) ...[
                                              const SizedBox(height: 5),
                                              SizedBox(
                                                width: cardW,
                                                child: Text(
                                                  s.title.isNotEmpty ? s.title : '推荐 ${idx + 1}',
                                                  maxLines: 1,
                                                  overflow: TextOverflow.ellipsis,
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                                    color: isSelected
                                                        ? Colors.white
                                                        : Colors.white.withOpacity(0.72),
                                                    shadows: const [
                                                      Shadow(color: Colors.black87, blurRadius: 4),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    );
                                  }),
                                ),
                              ),
                            ),
                          ),

                        // 🌟 7. 手机端底部指示圆点 (窄屏下替代缩略图选择器)
                        if (slides.length > 1 && !isWideScreen)
                          Positioned(
                            right: 14,
                            bottom: 14,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: List.generate(slides.length, (idx) {
                                final isSelected = idx == _currentIndex;
                                return GestureDetector(
                                  onTap: () => _selectSlide(idx),
                                  child: AnimatedContainer(
                                    duration: const Duration(milliseconds: 250),
                                    margin: const EdgeInsets.symmetric(horizontal: 2.5),
                                    width: isSelected ? 16 : 6,
                                    height: 5,
                                    decoration: BoxDecoration(
                                      color: isSelected ? Colors.white : Colors.white.withOpacity(0.4),
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                );
                              }),
                            ),
                          ),

                        // 🌟 8. PC 桌面端右上角克制翻页微按钮 (TV 端彻底隐藏，杜绝箭头压挡海报画面主体)
                        if (!isTv && slides.length > 1 && isWideScreen && _isPaused)
                          Positioned(
                            right: 22,
                            top: isImmersive ? (widget.topSafePadding + 14) : 14,
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.black.withOpacity(0.42),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: Colors.white.withOpacity(0.2)),
                              ),
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  GestureDetector(
                                    onTap: _prevSlide,
                                    child: const Padding(
                                      padding: EdgeInsets.all(4),
                                      child: Icon(
                                        Icons.chevron_left_rounded,
                                        color: Colors.white,
                                        size: 20,
                                      ),
                                    ),
                                  ),
                                  Container(
                                    width: 1,
                                    height: 12,
                                    color: Colors.white.withOpacity(0.22),
                                  ),
                                  GestureDetector(
                                    onTap: _nextSlide,
                                    child: const Padding(
                                      padding: EdgeInsets.all(4),
                                      child: Icon(
                                        Icons.chevron_right_rounded,
                                        color: Colors.white,
                                        size: 20,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  },
);
  }
}
