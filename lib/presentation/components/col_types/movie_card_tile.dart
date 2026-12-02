import 'package:flutter/material.dart';
import '../../../domain/models/rule_item.dart';
import '../hiker_rich_text.dart';
import '../hiker_image.dart';
import '../image/adaptive_hiker_cover.dart';
import '../tv_focusable_card.dart';

/// 电影与海报卡片组件构建器 (MovieCardTile)
///
/// 专职负责：`movie_2`, `movie_3`, `movie_3_marquee`, `pic_2`, `pic_3`, `pic_3_square` 多列影视海报卡片。
class MovieCardTile {
  /// 构建多列电影/海报卡片
  static Widget buildMovieCard(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem)? onLongPress,
    String? coverGroupKey,
  ]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final rawDesc = (item.desc ?? '').trim();
    final cleanStatus = item.extra['remarks'] != null
        ? HikerRichText.getPlainText(item.extra['remarks'].toString()).trim()
        : HikerRichText.getPlainText(rawDesc).trim();
    final hasStatus = cleanStatus.isNotEmpty && cleanStatus.length <= 20;

    return TvFocusable(
      onTap: onTap,
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: 1.04,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerHighest.withOpacity(0.35),
              borderRadius: BorderRadius.circular(14),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(isDark ? 0.34 : 0.08),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(
                children: [
                  _buildPosterFrame(item, hasStatus ? cleanStatus : null, coverGroupKey),
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: isDark
                                ? Colors.white.withOpacity(0.11)
                                : Colors.black.withOpacity(0.06),
                            width: 0.75,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Container(
            constraints: const BoxConstraints(minHeight: 40),
            padding: const EdgeInsets.fromLTRB(2, 7, 2, 2),
            alignment: Alignment.topLeft,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                HikerRichText(
                  text: item.title,
                  textAlign: TextAlign.left,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 1.28,
                    letterSpacing: -0.1,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: theme.textTheme.bodyMedium?.color,
                  ),
                ),
                if (!hasStatus && rawDesc.isNotEmpty) ...[
                  const SizedBox(height: 2.5),
                  Text(
                    HikerRichText.getPlainText(rawDesc),
                    textAlign: TextAlign.left,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.25,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: theme.colorScheme.onSurfaceVariant.withOpacity(0.78),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  static Widget _buildPosterFrame(
    RuleItem item,
    String? statusBadge, [
    String? coverGroupKey,
  ]) {
    final promotedImg = HikerImageUrl.promoteToUltraHd(item.img ?? '');
    final overlay = statusBadge != null
        ? Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: _buildPosterStatusPillOverlay(statusBadge),
          )
        : null;

    if (item.customHeight != null && item.customHeight! > 0) {
      return SizedBox(
        height: item.customHeight,
        width: double.infinity,
        child: Stack(
          fit: StackFit.expand,
          children: [
            HikerImage(imageUrl: promotedImg, fit: BoxFit.cover),
            if (overlay != null) overlay,
          ],
        ),
      );
    }
    if (item.customAspectRatio != null && item.customAspectRatio! > 0) {
      return AspectRatio(
        aspectRatio: item.customAspectRatio!,
        child: Stack(
          fit: StackFit.expand,
          children: [
            HikerImage(imageUrl: promotedImg, fit: BoxFit.cover),
            if (overlay != null) overlay,
          ],
        ),
      );
    }
    return AdaptiveHikerCover(
      imageUrl: promotedImg,
      defaultAspectRatio: 0.72,
      groupKey: coverGroupKey,
      borderRadius: BorderRadius.zero,
      overlay: overlay,
    );
  }

  static Widget _buildPosterStatusPillOverlay(String cleanStatus) {
    return Container(
      padding: const EdgeInsets.fromLTRB(7, 16, 7, 7),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            Colors.black.withOpacity(0.38),
            Colors.transparent,
          ],
        ),
      ),
      alignment: Alignment.bottomLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 160),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
          decoration: BoxDecoration(
            color: Colors.black.withOpacity(0.58),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: Colors.white.withOpacity(0.18),
              width: 0.7,
            ),
          ),
          child: Text(
            cleanStatus,
            textAlign: TextAlign.left,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.15,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ),
    );
  }
}
