import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../domain/models/rule_item.dart';
import 'hiker_image.dart';

/// 动漫/影视电影级 Hero 轮播海报大舞台 (HikerBannerCarousel)
/// 100% 对齐 deepcloud-ui 的 BannerCarousel.tsx 流媒体沉浸式设计：
/// 1. 全景沉浸式大背景海报 + Ambient Glow 底层环境光晕发散
/// 2. 左侧深邃雾化渐变 + 底部无缝背景消融渐变
/// 3. 左下角影视信息大舞台：Accent 装饰竖条 + 电影大标题/副标 + 剧情简介 + 毛玻璃胶囊播放按钮
/// 4. 右下角横向缩略图卡片选择器：当前选中项白框高亮，支持实时点击切换与悬停暂停自动轮播
/// 5. 5 秒平滑自动轮播与悬停/触控暂停机制
class HikerBannerCarousel extends StatefulWidget {
  final RuleItem item;
  final List<RuleItem>? customSlides;
  final void Function(RuleItem item) onItemClick;
  final Function(String streamUrl)? onPlayMedia;
  final double? height;

  const HikerBannerCarousel({
    super.key,
    required this.item,
    this.customSlides,
    required this.onItemClick,
    this.onPlayMedia,
    this.height,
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
    _pageController = PageController(initialPage: _currentIndex);
    _startAutoPlay();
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

        // 计算高度：自定义高度 > 规则显式高度 > 响应式宽屏黄金画幅
        double carouselHeight = widget.height ?? widget.item.customHeight ?? (isWideScreen ? (availableWidth * 0.36).clamp(320.0, 480.0) : 230.0);

        return MouseRegion(
          onEnter: (_) => setState(() => _isPaused = true),
          onExit: (_) => setState(() => _isPaused = false),
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 2),
            height: carouselHeight,
            width: double.infinity,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // 🌟 1. Ambient Glow 底层环境光晕发散
                if (currentImg.isNotEmpty)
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
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                        color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
                        width: 0.8,
                      ),
                      boxShadow: [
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
                        // 背景大图 PageView 滑动切换
                        PageView.builder(
                          controller: _pageController,
                          itemCount: slides.length,
                          onPageChanged: (idx) {
                            setState(() {
                              _currentIndex = idx;
                            });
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

                        // 🌟 3. 左侧深邃雾化渐变遮罩 (保证任何背景下左侧文字高对比度)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [
                                    Colors.black.withOpacity(0.88),
                                    Colors.black.withOpacity(0.65),
                                    Colors.black.withOpacity(0.25),
                                    Colors.transparent,
                                  ],
                                  stops: const [0.0, 0.35, 0.65, 1.0],
                                ),
                              ),
                            ),
                          ),
                        ),

                        // 🌟 4. 底部无缝消融渐变遮罩
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [
                                    Colors.black.withOpacity(0.92),
                                    Colors.black.withOpacity(0.45),
                                    Colors.transparent,
                                  ],
                                  stops: const [0.0, 0.45, 1.0],
                                ),
                              ),
                            ),
                          ),
                        ),

                        // 🌟 5. 左下角影视信息大舞台
                        Positioned(
                          left: isWideScreen ? 24 : 16,
                          bottom: isWideScreen ? 22 : 14,
                          right: isWideScreen ? (availableWidth > 900 ? 340 : 260) : 16,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              // 标题行：Accent 竖条 + 主标题 + 副标题
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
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
                                              fontSize: isWideScreen ? 22 : 17,
                                              fontWeight: FontWeight.w800,
                                              color: Colors.white,
                                              letterSpacing: 0.3,
                                              shadows: const [
                                                Shadow(
                                                  color: Colors.black87,
                                                  blurRadius: 6,
                                                  offset: Offset(0, 1.5),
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
                                  maxLines: isWideScreen ? 2 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: isWideScreen ? 12.5 : 11,
                                    color: Colors.white.withOpacity(0.8),
                                    height: 1.35,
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

                              const SizedBox(height: 10),

                              // 毛玻璃胶囊播放按钮
                              GestureDetector(
                                onTap: () => widget.onItemClick(currentSlide),
                                child: Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: isWideScreen ? 16 : 12,
                                    vertical: isWideScreen ? 8 : 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: theme.colorScheme.primary,
                                    borderRadius: BorderRadius.circular(24),
                                    boxShadow: [
                                      BoxShadow(
                                        color: theme.colorScheme.primary.withOpacity(0.4),
                                        blurRadius: 10,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.play_arrow_rounded,
                                        size: isWideScreen ? 18 : 15,
                                        color: Colors.white,
                                      ),
                                      const SizedBox(width: 4),
                                      Text(
                                        '立即播放',
                                        style: TextStyle(
                                          fontSize: isWideScreen ? 12.5 : 11,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                          letterSpacing: 0.2,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),

                        // 🌟 6. 右下角横向缩略卡片选择器 (宽屏大舞台专属，防溢出滚动)
                        if (slides.length > 1 && isWideScreen)
                          Positioned(
                            right: 20,
                            bottom: 18,
                            child: ConstrainedBox(
                              constraints: BoxConstraints(
                                maxWidth: (availableWidth * 0.45).clamp(160.0, 420.0),
                                maxHeight: 66,
                              ),
                              child: SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                physics: const BouncingScrollPhysics(),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: List.generate(slides.length, (idx) {
                                    final s = slides[idx];
                                    final isSelected = idx == _currentIndex;
                                    return GestureDetector(
                                      onTap: () => _selectSlide(idx),
                                      child: AnimatedContainer(
                                        duration: const Duration(milliseconds: 250),
                                        margin: const EdgeInsets.only(left: 8),
                                        width: isSelected ? 92 : 76,
                                        height: isSelected ? 64 : 56,
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(8),
                                          border: Border.all(
                                            color: isSelected ? Colors.white : Colors.white.withOpacity(0.2),
                                            width: isSelected ? 2.0 : 1.0,
                                          ),
                                          boxShadow: isSelected
                                              ? [
                                                  BoxShadow(
                                                    color: Colors.white.withOpacity(0.35),
                                                    blurRadius: 8,
                                                    spreadRadius: 1,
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
                                                color: Colors.black.withOpacity(0.35),
                                              ),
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

                        // 🌟 8. 宽屏悬浮翻页微箭头 (鼠标悬停时交互)
                        if (slides.length > 1 && isWideScreen && _isPaused) ...[
                          Positioned(
                            left: 10,
                            top: 0,
                            bottom: 0,
                            child: Center(
                              child: GestureDetector(
                                onTap: _prevSlide,
                                child: Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: Colors.black.withOpacity(0.45),
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white.withOpacity(0.2)),
                                  ),
                                  child: const Icon(
                                    Icons.chevron_left_rounded,
                                    color: Colors.white,
                                    size: 24,
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 10,
                            top: 0,
                            bottom: 0,
                            child: Center(
                              child: GestureDetector(
                                onTap: _nextSlide,
                                child: Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: Colors.black.withOpacity(0.45),
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white.withOpacity(0.2)),
                                  ),
                                  child: const Icon(
                                    Icons.chevron_right_rounded,
                                    color: Colors.white,
                                    size: 24,
                                  ),
                                ),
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
        );
      },
    );
  }
}
