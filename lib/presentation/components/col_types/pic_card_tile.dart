import 'package:flutter/material.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule_item.dart';
import '../hiker_rich_text.dart';
import '../hiker_image.dart';
import '../tv_focusable_card.dart';

/// 图片与方块卡片构建器 (PicCardTile)
///
/// 专职负责：
/// 1. pic_1_full, pic_1_center 纯净全宽/居中大图；
/// 2. card_pic_2, pic_2_card 双列方块图片卡片；
/// 3. card_pic_3, card_pic_3_center 三列方块图片卡片。
class PicCardTile {
  /// 纯净单张全宽/居中图片组件 (pic_1_full, pic_1_center)
  ///
  /// 严格对齐海阔视界官方规范：纯粹渲染图片本身 (例如验证码、规则海报、横幅宣传图)，
  /// 绝不强加「焦点推荐」、「查看详情」等影视专有业务蒙层与遮罩按钮。
  static Widget buildPic1Full(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, {
    void Function(RuleItem)? onLongPress,
    bool isCenter = false,
  }) {
    final imgUrl = item.img ?? '';
    final hasTitle = item.title.trim().isNotEmpty;

    Widget imageWidget = (imgUrl.isNotEmpty && !imgUrl.startsWith('hiker://'))
        ? HikerImage(
            imageUrl: imgUrl,
            fit: isCenter ? BoxFit.contain : BoxFit.fitWidth,
          )
        : const SizedBox.shrink();

    if (item.customHeight != null && item.customHeight! > 0) {
      imageWidget = SizedBox(
        height: item.customHeight,
        width: double.infinity,
        child: imageWidget,
      );
    } else if (item.customAspectRatio != null && item.customAspectRatio! > 0) {
      imageWidget = AspectRatio(
        aspectRatio: item.customAspectRatio!,
        child: imageWidget,
      );
    }

    return TvFocusable(
      onTap: onTap,
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.01,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        alignment: isCenter ? Alignment.center : Alignment.centerLeft,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: isCenter ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          children: [
            imageWidget,
            if (hasTitle)
              Padding(
                padding: const EdgeInsets.only(top: 6, left: 4, right: 4),
                child: HikerRichText(
                  text: item.title,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 构建双列方块/图文图片卡片 (card_pic_2, pic_2_card, card_pic_2_2, card_pic_2_2_left)
  static Widget buildCardPic2(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem)? onLongPress,
  ]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    if (item.colType == ArticleColType.cardPic22Left) {
      return TvFocusable(
        onTap: onTap,
        onLongPress: onLongPress != null ? () => onLongPress(item) : null,
        borderRadius: BorderRadius.circular(10),
        scaleMultiplier: 1.03,
        child: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.2 : 0.04),
                blurRadius: 5,
                offset: const Offset(0, 1.5),
              ),
            ],
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: HikerImage(imageUrl: item.img, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HikerRichText(
                      text: item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.3),
                    ),
                    if (item.desc != null && item.desc!.trim().isNotEmpty) ...[
                      const SizedBox(height: 3),
                      HikerRichText(
                        text: item.desc!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: theme.textTheme.bodySmall?.color),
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

    final defaultAspect = item.colType == ArticleColType.cardPic22 ? 1.6 : 1.0;

    return TvFocusable(
      onTap: onTap,
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.04,
      child: Container(
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
            width: 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? 0.2 : 0.04),
              blurRadius: 5,
              offset: const Offset(0, 1.5),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            item.customHeight != null && item.customHeight! > 0
                ? SizedBox(
                    height: item.customHeight,
                    width: double.infinity,
                    child: HikerImage(imageUrl: item.img, fit: BoxFit.cover),
                  )
                : AspectRatio(
                    aspectRatio: item.customAspectRatio ?? defaultAspect,
                    child: HikerImage(
                      imageUrl: item.img,
                      fit: BoxFit.cover,
                    ),
                  ),
            Padding(
              padding: const EdgeInsets.all(7),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  HikerRichText(
                    text: item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                  if (item.desc != null && item.desc!.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      HikerRichText.getPlainText(item.desc!),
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

  /// 构建三列方块图片卡片 (card_pic_3, card_pic_3_center)
  static Widget buildCardPic3(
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
        borderRadius: BorderRadius.circular(8),
        scaleMultiplier: 1.04,
        child: Container(
          decoration: BoxDecoration(
            color: theme.cardColor,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
              width: 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isDark ? 0.2 : 0.04),
                blurRadius: 4,
                offset: const Offset(0, 1),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              AspectRatio(
                aspectRatio: 1.0,
                child: HikerImage(
                  imageUrl: item.img,
                  fit: BoxFit.cover,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 5),
                child: HikerRichText(
                  text: item.title,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w500),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
