import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../domain/models/rule_item.dart';
import 'hiker_image.dart';
import 'tv_focusable_card.dart';
import 'tv_hero_carousel.dart';
import '../../core/device/device_profile.dart';

/// 影视单列电影级 Hero 海报大舞台 (HikerHeroBannerCard)
/// 100% 对齐 deepcloud-ui 的 HeroBannerCard.tsx：
/// 1. 宽屏黄金画幅与全景大图
/// 2. 底层 Ambient Glow 环境光晕发散
/// 3. 左侧深邃雾化渐变 + 底部无缝背景消融渐变
/// 4. 左下角影视信息舞台：Accent 装饰竖条 + 电影大标题/副标 + 状态角标 + 剧情简介 + 播放胶囊按钮
class HikerHeroBannerCard extends StatelessWidget {
  final RuleItem item;
  final VoidCallback onTap;
  final Function(String streamUrl)? onPlayMedia;
  final VoidCallback? onLongPress;

  const HikerHeroBannerCard({
    super.key,
    required this.item,
    required this.onTap,
    this.onPlayMedia,
    this.onLongPress,
  });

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
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final (mainTitle, subTitle) = _resolveTitles(item.title.isNotEmpty ? item.title : '焦点推荐');
    final descText = (item.desc ?? '').trim();
    final imgUrl = item.img ?? '';

    // 角标状态文案（如 "全30集"、"1080P" 等）
    final cleanStatus = item.extra['remarks'] != null
        ? item.extra['remarks'].toString().trim()
        : (item.extra['badge'] != null ? item.extra['badge'].toString().trim() : '');

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final isWideScreen = availableWidth >= 700;

        final double cardHeight = item.customHeight ?? (isWideScreen ? (availableWidth * 0.34).clamp(300.0, 440.0) : 210.0);

        if (DeviceProfile.isTv(context)) {
          return TvHeroCarousel(slides: [item], index: 0,
          onSelect: (_) {}, onActivate: (_) => onTap(), onLongPress: onLongPress, height: cardHeight);
        }
        return TvFocusable(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(16),
          scaleMultiplier: 1.02,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
            height: cardHeight,
            width: double.infinity,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                // 🌟 1. Ambient Glow 底层环境光晕
                if (imgUrl.isNotEmpty)
                  Positioned(
                    left: 10,
                    right: 10,
                    top: 10,
                    bottom: -6,
                    child: IgnorePointer(
                      child: ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24),
                        child: Opacity(
                          opacity: isDark ? 0.40 : 0.22,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(18),
                            child: HikerImage(
                              imageUrl: imgUrl,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),

                // 🌟 2. 核心大图海报容器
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
                          color: Colors.black.withOpacity(isDark ? 0.3 : 0.1),
                          blurRadius: 14,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        // 海报大图
                        HikerImage(
                          imageUrl: imgUrl,
                          fit: BoxFit.cover,
                        ),

                        // 🌟 3. 左侧深邃雾化渐变遮罩
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.centerLeft,
                                  end: Alignment.centerRight,
                                  colors: [
                                    Colors.black.withOpacity(0.85),
                                    Colors.black.withOpacity(0.55),
                                    Colors.black.withOpacity(0.2),
                                    Colors.transparent,
                                  ],
                                  stops: const [0.0, 0.35, 0.65, 1.0],
                                ),
                              ),
                            ),
                          ),
                        ),

                        // 🌟 4. 底部消融渐变遮罩
                        Positioned.fill(
                          child: IgnorePointer(
                            child: Container(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.bottomCenter,
                                  end: Alignment.topCenter,
                                  colors: [
                                    Colors.black.withOpacity(0.9),
                                    Colors.black.withOpacity(0.4),
                                    Colors.transparent,
                                  ],
                                  stops: const [0.0, 0.45, 1.0],
                                ),
                              ),
                            ),
                          ),
                        ),

                        // 🌟 5. 右上角质感角标 (如 1080P / 蓝光)
                        if (cleanStatus.isNotEmpty)
                          Positioned(
                            top: 12,
                            right: 14,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                              decoration: BoxDecoration(
                                color: Colors.black.withOpacity(0.65),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: Colors.white.withOpacity(0.25),
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                cleanStatus,
                                style: const TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w700,
                                  color: Colors.white,
                                  letterSpacing: 0.2,
                                ),
                              ),
                            ),
                          ),

                        // 🌟 6. 左下角影视信息大舞台
                        Positioned(
                          left: isWideScreen ? 22 : 14,
                          bottom: isWideScreen ? 20 : 12,
                          right: isWideScreen ? 140 : 14,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Container(
                                    width: 3.5,
                                    height: isWideScreen ? 20 : 16,
                                    margin: const EdgeInsets.only(right: 8),
                                    decoration: BoxDecoration(
                                      color: theme.colorScheme.primary,
                                      borderRadius: BorderRadius.circular(2),
                                      boxShadow: [
                                        BoxShadow(
                                          color: theme.colorScheme.primary.withOpacity(0.6),
                                          blurRadius: 5,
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
                                              fontSize: isWideScreen ? 20 : 16,
                                              fontWeight: FontWeight.w800,
                                              color: Colors.white,
                                              letterSpacing: 0.3,
                                              shadows: const [
                                                Shadow(
                                                  color: Colors.black87,
                                                  blurRadius: 5,
                                                  offset: Offset(0, 1.5),
                                                ),
                                              ],
                                            ),
                                          ),
                                          if (subTitle.isNotEmpty)
                                            TextSpan(
                                              text: '  $subTitle',
                                              style: TextStyle(
                                                fontSize: isWideScreen ? 13 : 11.5,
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
                                const SizedBox(height: 5),
                                Text(
                                  descText,
                                  maxLines: isWideScreen ? 2 : 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: isWideScreen ? 12 : 10.5,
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

                              const SizedBox(height: 8),

                              // 毛玻璃胶囊播放按钮
                              Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: isWideScreen ? 14 : 10,
                                  vertical: isWideScreen ? 6 : 4.5,
                                ),
                                decoration: BoxDecoration(
                                  color: theme.colorScheme.primary,
                                  borderRadius: BorderRadius.circular(20),
                                  boxShadow: [
                                    BoxShadow(
                                      color: theme.colorScheme.primary.withOpacity(0.35),
                                      blurRadius: 8,
                                      offset: const Offset(0, 2),
                                    ),
                                  ],
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.play_arrow_rounded,
                                      size: isWideScreen ? 16 : 14,
                                      color: Colors.white,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      '查看详情',
                                      style: TextStyle(
                                        fontSize: isWideScreen ? 12 : 10.5,
                                        fontWeight: FontWeight.w700,
                                        color: Colors.white,
                                        letterSpacing: 0.2,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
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
  }
}
