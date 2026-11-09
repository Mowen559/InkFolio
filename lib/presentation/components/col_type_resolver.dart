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
        return _buildMovieCard(context, item, onTap);
      case ArticleColType.movie1VerticalPic:
      case ArticleColType.movie1VerticalPicBlur:
        return _buildMovieBannerCard(context, item, onTap);
      case ArticleColType.textCenter1:
        return _buildTextCenter(context, item, onTap);
      case ArticleColType.scrollButton:
      case ArticleColType.flexButton:
        return _buildActionButton(context, item, onTap);
      case ArticleColType.input:
        return _buildInputItem(context, item, onTap);
      default:
        return _buildDefaultListTile(context, item, onTap);
    }
  }

  /// 经典三列/双列电影海报卡片 (movie_3, movie_2)
  static Widget _buildMovieCard(BuildContext context, RuleItem item, VoidCallback onTap) {
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.05,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 封面海报与角标
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(12),
                  child: item.img != null && item.img!.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: item.img!,
                          fit: BoxFit.cover,
                          placeholder: (ctx, url) => Container(
                            color: Colors.grey.withOpacity(0.2),
                            child: const Center(
                              child: Icon(Icons.movie, size: 32, color: Colors.grey),
                            ),
                          ),
                          errorWidget: (ctx, url, error) => Container(
                            color: Colors.grey.withOpacity(0.2),
                            child: const Center(
                              child: Icon(Icons.broken_image, size: 32, color: Colors.grey),
                            ),
                          ),
                        )
                      : Container(
                          color: Colors.grey.withOpacity(0.2),
                          child: const Icon(Icons.movie, size: 32, color: Colors.grey),
                        ),
                ),
                // 顶部或底部角标 (remarks, 评分, 清晰度)
                if (item.extra['remarks'] != null)
                  Positioned(
                    bottom: 6,
                    right: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.75),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        item.extra['remarks'].toString(),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 10,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          // 影片标题
          Text(
            item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          // 副标题与简介
          if (item.desc != null && item.desc!.isNotEmpty)
            Text(
              item.desc!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                color: Theme.of(context).textTheme.bodySmall?.color?.withOpacity(0.6),
              ),
            ),
        ],
      ),
    );
  }

  /// 详情页大顶部毛玻璃画卷卡片 (movie_1_vertical_pic_blur)
  static Widget _buildMovieBannerCard(BuildContext context, RuleItem item, VoidCallback onTap) {
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      scaleMultiplier: 1.02,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Theme.of(context).cardColor,
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.04),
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
                width: 100,
                height: 140,
                child: item.img != null && item.img!.isNotEmpty
                    ? CachedNetworkImage(imageUrl: item.img!, fit: BoxFit.cover)
                    : Container(color: Colors.grey.withOpacity(0.2)),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 8),
                  if (item.desc != null)
                    Text(
                      item.desc!,
                      style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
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
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.04,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.4),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          item.title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.bold,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    );
  }

  /// 选集/切换按钮 (flex_button, scroll_button)
  static Widget _buildActionButton(BuildContext context, RuleItem item, VoidCallback onTap) {
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.08,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primaryContainer.withOpacity(0.4),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: Theme.of(context).colorScheme.primary.withOpacity(0.2),
          ),
        ),
        child: Text(
          item.title.replaceAll('““””', '').replaceAll('““', '').replaceAll('””', ''),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ),
    );
  }

  /// 输入框组件 (input)
  static Widget _buildInputItem(BuildContext context, RuleItem item, VoidCallback onTap) {
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: 1.03,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceVariant.withOpacity(0.5),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            const Icon(Icons.search, size: 20, color: Colors.grey),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                item.desc ?? '输入搜索关键词...',
                style: const TextStyle(color: Colors.grey, fontSize: 14),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 默认普通标题条目
  static Widget _buildDefaultListTile(BuildContext context, RuleItem item, VoidCallback onTap) {
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.02,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 8),
        title: Text(item.title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        subtitle: item.desc != null ? Text(item.desc!) : null,
      ),
    );
  }
}
