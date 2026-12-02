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
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.04,
      child: Container(
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
            width: 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? 0.28 : 0.06),
              blurRadius: 8,
              offset: const Offset(0, 2.5),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildPosterFrame(item, hasStatus ? cleanStatus : null, coverGroupKey),
            Container(
              constraints: const BoxConstraints(minHeight: 46),
              padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
              alignment: Alignment.center,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  HikerRichText(
                    text: item.title,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      height: 1.25,
                      color: theme.textTheme.bodyMedium?.color,
                    ),
                  ),
                  if (!hasStatus && rawDesc.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      HikerRichText.getPlainText(rawDesc),
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 10.5, color: theme.hintColor),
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
            child: _buildPosterGradientOverlay(statusBadge),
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
      overlay: overlay,
    );
  }

  static Widget _buildPosterGradientOverlay(String cleanStatus) {
    return Container(
      padding: const EdgeInsets.fromLTRB(4, 16, 4, 5),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [
            Colors.black.withOpacity(0.85),
            Colors.black.withOpacity(0.4),
            Colors.transparent,
          ],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        cleanStatus,
        textAlign: TextAlign.center,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}
