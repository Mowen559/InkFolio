import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../../domain/models/rule_item.dart';
import '../../../domain/models/col_type.dart';
import '../hiker_rich_text.dart';
import '../hiker_image.dart';
import '../tv_focusable_card.dart';
import 'icon_card_tile.dart';

/// 电影与海报卡片组件构建器 (MovieCardTile)
///
/// 专职负责：
/// 1. movie_2, movie_3, pic_2, pic_3, pic_3_square 影视海报卡片（带集数状态角标）；
/// 2. movie_1, pic_1_card 单行焦点卡片；
/// 3. banner_card 宽屏横幅卡片；
/// 4. movie_1_vertical_pic, movie_1_vertical_pic_blur, movie_1_left_pic, icon_1_left_pic 详情页大顶部图文横置卡片（支持高斯模糊原图背景与主题 Accent）。
class MovieCardTile {
  /// 构建多列电影/海报卡片 (movie_2, movie_3, pic_2, pic_3, pic_3_square)
  static Widget buildMovieCard(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem)? onLongPress,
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
            item.customHeight != null && item.customHeight! > 0
                ? SizedBox(
                    height: item.customHeight,
                    width: double.infinity,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        HikerImage(
                          imageUrl: HikerImageUrl.promoteToUltraHd(item.img ?? ''),
                          fit: BoxFit.cover,
                        ),
                        if (hasStatus)
                          Positioned(
                            bottom: 0,
                            left: 0,
                            right: 0,
                            child: _buildPosterGradientOverlay(cleanStatus),
                          ),
                      ],
                    ),
                  )
                : AspectRatio(
                    aspectRatio: item.customAspectRatio ?? 0.72,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        HikerImage(
                          imageUrl: HikerImageUrl.promoteToUltraHd(item.img ?? ''),
                          fit: BoxFit.cover,
                        ),
                        if (hasStatus)
                          Positioned(
                            bottom: 0,
                            left: 0,
                            right: 0,
                            child: _buildPosterGradientOverlay(cleanStatus),
                          ),
                      ],
                    ),
                  ),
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

  /// 构建单行大图电影卡片 (movie_1)
  static Widget buildMovieOneCard(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem)? onLongPress,
  ]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return GestureDetector(
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      child: TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        scaleMultiplier: 1.02,
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.2 : 0.04),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (item.img != null && item.img!.isNotEmpty && !item.img!.startsWith('hiker://'))
                AspectRatio(
                  aspectRatio: 16 / 9,
                  child: HikerImage(
                    imageUrl: item.img,
                    fit: BoxFit.cover,
                  ),
                ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    HikerRichText(
                      text: item.title,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (item.desc != null && item.desc!.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        HikerRichText.getPlainText(item.desc!),
                        style: TextStyle(fontSize: 12, color: theme.hintColor),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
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

  /// 构建宽屏横幅卡片 (pic_1_card, pic_1)
  static Widget buildBannerCard(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem)? onLongPress,
  ]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return TvFocusable(
      onTap: onTap,
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      borderRadius: BorderRadius.circular(16),
      scaleMultiplier: 1.02,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? 0.3 : 0.08),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: item.customHeight != null && item.customHeight! > 0
            ? SizedBox(
                height: item.customHeight,
                width: double.infinity,
                child: buildBannerStack(context, item, theme),
              )
            : AspectRatio(
                aspectRatio: item.customAspectRatio ?? (16 / 7.2),
                child: buildBannerStack(context, item, theme),
              ),
      ),
    );
  }

  /// 构建横幅卡片内部堆叠视图
  static Widget buildBannerStack(BuildContext context, RuleItem item, ThemeData theme) {
    return Stack(
      fit: StackFit.expand,
      children: [
        item.img != null && item.img!.isNotEmpty && !item.img!.startsWith('hiker://')
            ? HikerImage(
                imageUrl: item.img,
                fit: BoxFit.cover,
              )
            : Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [theme.colorScheme.primary, theme.colorScheme.secondary],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                ),
              ),
        Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                Colors.black.withOpacity(0.35),
                Colors.black.withOpacity(0.85),
              ],
              stops: const [0.3, 0.65, 1.0],
            ),
          ),
        ),
        Positioned(
          left: 16,
          right: 16,
          bottom: 14,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              HikerRichText(
                text: item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  letterSpacing: -0.2,
                ),
              ),
              if (item.desc != null && item.desc!.isNotEmpty) ...[
                const SizedBox(height: 3),
                HikerRichText(
                  text: item.desc!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.85),
                    fontSize: 11.5,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 构建详情页顶部横置卡片 (movie_1_vertical_pic, movie_1_vertical_pic_blur, movie_1_left_pic, icon_1_left_pic)
  static Widget buildMovieBannerCard(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem)? onLongPress,
  ]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bool enableBlur = item.isBlur || item.colType == ArticleColType.movie1VerticalPicBlur;

    if (enableBlur) {
      return GestureDetector(
        onLongPress: onLongPress != null ? () => onLongPress(item) : null,
        child: TvFocusable(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          scaleMultiplier: 1.02,
          child: Container(
            margin: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(isDark ? 0.4 : 0.15),
                  blurRadius: 12,
                  offset: const Offset(0, 4),
                )
              ],
            ),
            clipBehavior: Clip.antiAlias,
            child: Stack(
              children: [
                Positioned.fill(
                  child: item.img != null && item.img!.isNotEmpty && !item.img!.startsWith('hiker://')
                      ? ImageFiltered(
                          imageFilter: ui.ImageFilter.blur(sigmaX: 25, sigmaY: 25),
                          child: Transform.scale(
                            scale: 1.25,
                            child: HikerImage(
                              imageUrl: item.img,
                              fit: BoxFit.cover,
                            ),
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
                        colors: [
                          Colors.black.withOpacity(0.65),
                          Colors.black.withOpacity(0.85),
                        ],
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
                            child: HikerImage(
                              imageUrl: item.img,
                              fit: BoxFit.cover,
                            ),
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

    final bool isIconLeftPic = item.colType == ArticleColType.icon1LeftPic;
    if (isIconLeftPic) {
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
                          child: Icon(
                            semanticInfo.icon,
                            color: semanticInfo.gradientColors.first,
                            size: 24,
                          ),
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
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.2 : 0.04),
                blurRadius: 8,
                offset: const Offset(0, 2),
              )
            ],
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 95,
                  height: 130,
                  child: HikerImage(
                    imageUrl: item.img,
                    fit: BoxFit.cover,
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
                      style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 6),
                    if (item.desc != null && item.desc!.isNotEmpty)
                      HikerRichText(
                        text: item.desc!,
                        style: TextStyle(fontSize: 12, color: theme.hintColor),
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
