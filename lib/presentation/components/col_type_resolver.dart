import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import 'tv_focusable_card.dart';

/// 动态 60 栅格条目组件解析与构建器 (全面接入 TV 空间寻焦与响应式交互)
class ColTypeResolver {
  static Widget buildItemWidget({
    required BuildContext context,
    required RuleItem item,
    required VoidCallback onTap,
  }) {
    switch (item.colType) {
      case ArticleColType.movie3:
      case ArticleColType.movie2:
      case ArticleColType.pic3:
      case ArticleColType.pic2:
        return _buildMovieCard(context, item, onTap);
      case ArticleColType.pic1Card:
      case ArticleColType.pic1:
      case ArticleColType.pic1Center:
        return _buildBannerCard(context, item, onTap);
      case ArticleColType.movie1VerticalPic:
      case ArticleColType.movie1VerticalPicBlur:
      case ArticleColType.movie1LeftPic:
        return _buildMovieBannerCard(context, item, onTap);
      case ArticleColType.textCenter1:
        return _buildTextCenter(context, item, onTap);
      case ArticleColType.scrollButton:
      case ArticleColType.flexButton:
        return _buildActionButton(context, item, onTap);
      case ArticleColType.input:
        return _buildInputItem(context, item, onTap);
      case ArticleColType.text1:
      case ArticleColType.text2:
      case ArticleColType.text3:
      case ArticleColType.text4:
      case ArticleColType.text5:
        return _buildTextItem(context, item, onTap);
      default:
        return _buildMovieCard(context, item, onTap);
    }
  }

  /// 经典三列/双列海报卡片 (movie_3, movie_2, pic_3, pic_2)
  static Widget _buildMovieCard(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: 1.05,
      child: Container(
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
            width: 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? 0.2 : 0.04),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 封面海报与角标 (经典 3:4 黄金海报比例，零约束冲突)
            AspectRatio(
              aspectRatio: 0.72,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  item.img != null && item.img!.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: item.img!,
                          fit: BoxFit.cover,
                          placeholder: (ctx, url) => Container(
                            color: theme.colorScheme.surfaceVariant.withOpacity(0.3),
                            child: const Center(
                              child: Icon(Icons.movie_outlined, size: 28, color: Colors.grey),
                            ),
                          ),
                          errorWidget: (ctx, url, error) => Container(
                            color: theme.colorScheme.surfaceVariant.withOpacity(0.3),
                            child: const Center(
                              child: Icon(Icons.broken_image_outlined, size: 28, color: Colors.grey),
                            ),
                          ),
                        )
                      : Container(
                          color: theme.colorScheme.surfaceVariant.withOpacity(0.3),
                          child: const Icon(Icons.movie_outlined, size: 28, color: Colors.grey),
                        ),
                  // 底部暗色渐变蒙层
                  Positioned(
                    bottom: 0,
                    left: 0,
                    right: 0,
                    height: 36,
                    child: Container(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [
                            Colors.black.withOpacity(0.65),
                            Colors.transparent,
                          ],
                        ),
                      ),
                    ),
                  ),
                  // 底部或右上角角标 (remarks, 评分, 清晰度)
                  if (item.extra['remarks'] != null)
                    Positioned(
                      bottom: 6,
                      right: 6,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary.withOpacity(0.9),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          item.extra['remarks'].toString(),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 9.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // 标题与副标题区
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                    ),
                  ),
                  if (item.desc != null && item.desc!.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      item.desc!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        color: theme.hintColor,
                        height: 1.2,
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

  /// 宽屏横幅大卡片 (pic_1_card, pic_1, pic_1_center)
  static Widget _buildBannerCard(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return TvFocusable(
      onTap: onTap,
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
        child: AspectRatio(
          aspectRatio: 16 / 7.2,
          child: Stack(
            fit: StackFit.expand,
            children: [
              item.img != null && item.img!.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: item.img!,
                      fit: BoxFit.cover,
                      placeholder: (ctx, url) => Container(color: theme.colorScheme.primary.withOpacity(0.1)),
                      errorWidget: (ctx, url, error) => Container(color: theme.colorScheme.primary.withOpacity(0.1)),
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
              // 暗色渐变蒙层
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
              // 文字内容
              Positioned(
                left: 16,
                right: 16,
                bottom: 14,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      item.title,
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
                      Text(
                        item.desc!,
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
          ),
        ),
      ),
    );
  }

  /// 详情页大顶部图文横置卡片 (movie_1_vertical_pic_blur, movie_1_vertical_pic)
  static Widget _buildMovieBannerCard(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      scaleMultiplier: 1.02,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? 0.2 : 0.04),
              blurRadius: 10,
              offset: const Offset(0, 4),
            )
          ],
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 95,
                height: 130,
                child: item.img != null && item.img!.isNotEmpty
                    ? CachedNetworkImage(imageUrl: item.img!, fit: BoxFit.cover)
                    : Container(color: Colors.grey.withOpacity(0.2)),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    item.title,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  if (item.desc != null)
                    Text(
                      item.desc!,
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
    );
  }

  /// 居中提示卡片 (text_center_1)
  static Widget _buildTextCenter(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.03,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceVariant.withOpacity(0.3),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          item.title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.bold,
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }

  /// 选集/切换按钮 (flex_button, scroll_button)
  static Widget _buildActionButton(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.06,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.primaryContainer.withOpacity(0.35),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: theme.colorScheme.primary.withOpacity(0.2),
          ),
        ),
        child: Text(
          item.title.replaceAll('““””', '').replaceAll('““', '').replaceAll('””', ''),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: theme.colorScheme.primary,
          ),
        ),
      ),
    );
  }

  /// 文本条目 (text_1, text_2)
  static Widget _buildTextItem(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: Text(
        item.title,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w700,
          color: theme.textTheme.titleMedium?.color,
        ),
      ),
    );
  }

  /// 输入框组件 (input)
  static Widget _buildInputItem(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: 1.02,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceVariant.withOpacity(0.4),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            const Icon(Icons.search, size: 20, color: Colors.grey),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                item.desc ?? '输入搜索关键词...',
                style: const TextStyle(color: Colors.grey, fontSize: 13),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
