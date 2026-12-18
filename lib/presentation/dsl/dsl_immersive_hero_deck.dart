import 'package:flutter/material.dart';
import '../components/hiker_image.dart';

/// 宽屏 Hero 展播右侧多海报错落叠放卡组（消除宽屏横向大面积留白）
class DslImmersiveHeroDeck extends StatelessWidget {
  final List<Map<String, dynamic>> items;
  final int activeIndex;
  final String primaryCover;
  final String primaryReferer;
  final double deckHeight;
  final ValueChanged<int> onSelectSlide;

  const DslImmersiveHeroDeck({
    super.key,
    required this.items,
    required this.activeIndex,
    required this.primaryCover,
    required this.primaryReferer,
    this.deckHeight = 228,
    required this.onSelectSlide,
  });

  @override
  Widget build(BuildContext context) {
    if (items.length <= 1) {
      return SizedBox(
        height: deckHeight,
        child: AspectRatio(
          aspectRatio: 0.68,
          child: _buildPosterFrame(
            key: const ValueKey('immersive_hero_wide_poster_card'),
            cover: primaryCover,
            referer: primaryReferer,
            elevated: true,
          ),
        ),
      );
    }
    final hasThird = items.length >= 3;
    final deckWidth = hasThird ? 296.0 : 224.0;
    final next1Idx = (activeIndex + 1) % items.length;
    final next2Idx = (activeIndex + 2) % items.length;
    final next1Cover = _coverOf(items[next1Idx]);
    final next2Cover = hasThird ? _coverOf(items[next2Idx]) : '';

    return SizedBox(
      width: deckWidth,
      height: deckHeight,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.centerLeft,
        children: [
          if (hasThird && next2Cover.isNotEmpty)
            Positioned(
              right: 0,
              child: GestureDetector(
                onTap: () => onSelectSlide(next2Idx),
                child: Opacity(
                  opacity: 0.56,
                  child: SizedBox(
                    height: deckHeight * 0.74,
                    child: AspectRatio(
                      aspectRatio: 0.68,
                      child: _buildPosterFrame(
                        key: const ValueKey('immersive_hero_peek_poster_2'),
                        cover: next2Cover,
                        referer: '${items[next2Idx]['referer'] ?? ''}'.trim(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (next1Cover.isNotEmpty)
            Positioned(
              right: hasThird ? 64 : 0,
              child: GestureDetector(
                onTap: () => onSelectSlide(next1Idx),
                child: Opacity(
                  opacity: 0.82,
                  child: SizedBox(
                    height: deckHeight * 0.86,
                    child: AspectRatio(
                      aspectRatio: 0.68,
                      child: _buildPosterFrame(
                        key: const ValueKey('immersive_hero_peek_poster_1'),
                        cover: next1Cover,
                        referer: '${items[next1Idx]['referer'] ?? ''}'.trim(),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          Positioned(
            left: 0,
            child: SizedBox(
              height: deckHeight,
              child: AspectRatio(
                aspectRatio: 0.68,
                child: _buildPosterFrame(
                  key: const ValueKey('immersive_hero_wide_poster_card'),
                  cover: primaryCover,
                  referer: primaryReferer,
                  elevated: true,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _coverOf(Map<String, dynamic> item) => HikerImageUrl.promoteToUltraHd(
        '${item['cover'] ?? item['banner'] ?? item['pic'] ?? ''}',
      );

  static Widget _buildPosterFrame({
    required Key key,
    required String cover,
    required String referer,
    bool elevated = false,
  }) =>
      Container(
        key: key,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: Colors.white.withOpacity(elevated ? 0.26 : 0.14),
            width: 0.9,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(elevated ? 0.36 : 0.22),
              blurRadius: elevated ? 22 : 14,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: HikerImage(
          imageUrl: cover,
          fit: BoxFit.cover,
          fallbackReferer: referer.isNotEmpty ? referer : null,
        ),
      );
}
