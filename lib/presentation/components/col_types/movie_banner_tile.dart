import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../../domain/models/rule_item.dart';
import '../../../domain/models/col_type.dart';
import '../hiker_rich_text.dart';
import '../hiker_image.dart';
import '../image/adaptive_hiker_cover.dart';
import '../tv_focusable_card.dart';
import 'icon_card_tile.dart';

/// 详情页顶部横置图文卡片构建器 (MovieBannerTile)
///
/// 专职负责：`movie_1_vertical_pic`, `movie_1_vertical_pic_blur`, `movie_1_left_pic`, `icon_1_left_pic`。
class MovieBannerTile {
  /// 构建详情页大顶部图文横置卡片
  static Widget buildMovieBannerCard(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem)? onLongPress,
  ]) {
    final bool enableBlur = item.isBlur || item.colType == ArticleColType.movie1VerticalPicBlur;
    if (enableBlur) {
      return _buildBlurBanner(context, item, onTap, onLongPress);
    }
    if (item.colType == ArticleColType.icon1LeftPic) {
      return _buildIconLeftPicBanner(context, item, onTap, onLongPress);
    }
    return _buildStandardBanner(context, item, onTap, onLongPress);
  }

  static Widget _buildBlurBanner(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap,
    void Function(RuleItem)? onLongPress,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasImg = item.img != null && item.img!.isNotEmpty && !item.img!.startsWith('hiker://');

    return GestureDetector(
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      child: TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        scaleMultiplier: 1.02,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: Colors.white.withOpacity(0.12),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.42 : 0.16),
                blurRadius: 16,
                offset: const Offset(0, 5),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              Positioned.fill(
                child: hasImg
                    ? ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(sigmaX: 25, sigmaY: 25),
                        child: Transform.scale(
                          scale: 1.25,
                          child: HikerImage(imageUrl: item.img, fit: BoxFit.cover),
                        ),
                      )
                    : Container(color: isDark ? Colors.black87 : Colors.blueGrey.shade900),
              ),
              Positioned.fill(
                child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Colors.black.withOpacity(0.65), Colors.black.withOpacity(0.85)],
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.5),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: SizedBox(
                          width: 100,
                          height: 140,
                          child: HikerImage(imageUrl: item.img, fit: BoxFit.cover),
                        ),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          HikerRichText(
                            text: item.title,
                            style: const TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                              letterSpacing: -0.2,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 8),
                          if (item.desc != null && item.desc!.isNotEmpty)
                            HikerRichText(
                              text: item.desc!,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: Colors.white.withOpacity(0.85),
                                height: 1.35,
                              ),
                              maxLines: 5,
                              overflow: TextOverflow.ellipsis,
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
    );
  }

  static Widget _buildIconLeftPicBanner(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap,
    void Function(RuleItem)? onLongPress,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final rawImg = item.img ?? '';
    final hasValidHttpImg = rawImg.startsWith('http://') || rawImg.startsWith('https://');
    final semanticInfo = IconCardTile.resolveSemanticIcon(item);

    return TvFocusable(
      onTap: onTap,
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: 1.02,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                width: 48,
                height: 48,
                child: hasValidHttpImg
                    ? HikerImage(imageUrl: rawImg, fit: BoxFit.cover)
                    : Container(
                        color: semanticInfo.gradientColors.first.withOpacity(0.12),
                        child: Icon(semanticInfo.icon, color: semanticInfo.gradientColors.first, size: 24),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  HikerRichText(
                    text: item.title,
                    style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (item.desc != null && item.desc!.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    HikerRichText(
                      text: item.desc!,
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: theme.hintColor),
          ],
        ),
      ),
    );
  }

  static String? _resolveFallbackReferer(String? rawUrl) {
    final trimmed = (rawUrl ?? '').trim();
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) return null;
    final uri = Uri.tryParse(trimmed.split('#')[0].split('@')[0]);
    if (uri == null || uri.host.isEmpty) return null;
    return '${uri.scheme}://${uri.host}/';
  }

  static Widget _buildStandardBanner(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap,
    void Function(RuleItem)? onLongPress,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final promotedImg = HikerImageUrl.promoteToUltraHd(item.img ?? '');
    final fallbackRef = _resolveFallbackReferer(item.url);

    return GestureDetector(
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      child: TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        scaleMultiplier: 1.02,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: theme.cardColor.withOpacity(isDark ? 0.88 : 0.96),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05),
              width: 0.7,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.22 : 0.045),
                blurRadius: 10,
                offset: const Offset(0, 2.5),
              ),
            ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AdaptiveHikerCover(
                imageUrl: promotedImg,
                fallbackReferer: fallbackRef,
                isListLeftMode: true,
                defaultAspectRatio: item.colType == ArticleColType.movie1VerticalPic ? 0.73 : 1.45,
                borderRadius: BorderRadius.circular(10),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HikerRichText(
                      text: item.title,
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, height: 1.3),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    if (item.desc != null && item.desc!.isNotEmpty)
                      HikerRichText(
                        text: item.desc!,
                        style: TextStyle(
                          fontSize: 12.5,
                          height: 1.4,
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                      ),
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
