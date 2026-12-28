import 'package:flutter/material.dart';
import '../../../domain/models/col_type.dart';
import '../../../domain/models/rule_item.dart';
import '../../theme/deep_ui_tokens.dart';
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
    final tokens = DeepUiTokens.of(context);

    if (item.colType == ArticleColType.cardPic22Left) {
      return TvFocusable(
        onTap: onTap,
        onLongPress: onLongPress != null ? () => onLongPress(item) : null,
        borderRadius: BorderRadius.circular(tokens.radiusCard),
        scaleMultiplier: 1.03,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: tokens.surface,
            borderRadius: BorderRadius.circular(tokens.radiusCard),
            border: Border.all(color: tokens.borderSubtle, width: 0.75),
            boxShadow: [
              BoxShadow(
                color: tokens.shadowColor,
                blurRadius: tokens.shadowCardBlur,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 56,
                  height: 56,
                  child: HikerImage(imageUrl: item.img, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    HikerRichText(
                      text: item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        height: 1.3,
                        letterSpacing: -0.1,
                      ),
                    ),
                    if (item.desc != null && item.desc!.trim().isNotEmpty) ...[
                      const SizedBox(height: 3),
                      HikerRichText(
                        text: item.desc!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          fontFeatures: const [FontFeature.tabularFigures()],
                          color: tokens.textMuted,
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

    final defaultAspect = item.colType == ArticleColType.cardPic22 ? 1.6 : 1.0;
    final mediaBox = item.customHeight != null && item.customHeight! > 0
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
          );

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
              color: tokens.surfaceSubtle,
              borderRadius: BorderRadius.circular(tokens.radiusCard),
              boxShadow: [
                BoxShadow(
                  color: tokens.shadowColor,
                  blurRadius: tokens.shadowCardBlur,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(tokens.radiusCard),
              child: Stack(
                children: [
                  mediaBox,
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(tokens.radiusCard),
                          border: Border.all(color: tokens.borderSubtle, width: 0.7),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(2, 7, 2, 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                HikerRichText(
                  text: item.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    height: 1.28,
                    letterSpacing: -0.1,
                  ),
                ),
                if (item.desc != null && item.desc!.isNotEmpty) ...[
                  const SizedBox(height: 2.5),
                  Text(
                    HikerRichText.getPlainText(item.desc!),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontFeatures: const [FontFeature.tabularFigures()],
                      color: tokens.textMuted,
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

  static const String _genericPlaceholderImage = 'thumbsnap.com/i/sySMQ7Mg';

  /// 无真实头像/封面时（如 missav 女优字母头像）生成稳定的渐变首字母头像，避免空白占位
  static Widget _buildLetterAvatar(BuildContext context, String rawTitle) {
    final title = HikerRichText.getPlainText(rawTitle).trim();
    final initial = title.isEmpty
        ? '?'
        : String.fromCharCode(title.runes.first).toUpperCase();
    final palette = <List<Color>>[
      [const Color(0xFF5B7CFA), const Color(0xFF7B4DFF)],
      [const Color(0xFF3BA55D), const Color(0xFF2A9D8F)],
      [const Color(0xFFE07A5F), const Color(0xFFD1495B)],
      [const Color(0xFFF2A65A), const Color(0xFFE08E45)],
      [const Color(0xFF7A5AF8), const Color(0xFFB44DFF)],
      [const Color(0xFF2D9CDB), const Color(0xFF2F80ED)],
    ];
    final hash = title.codeUnits.fold<int>(0, (a, b) => (a * 31 + b) & 0x7fffffff);
    final colors = palette[hash % palette.length];
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
      ),
      child: Center(
        child: Text(
          initial,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 34,
            fontWeight: FontWeight.w800,
            height: 1.0,
          ),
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
    final tokens = DeepUiTokens.of(context);
    final isCenter = item.colType == ArticleColType.cardPic3Center;
    final rawImg = (item.img ?? '').trim();
    final useLetterAvatar = rawImg.isEmpty ||
        rawImg.contains(_genericPlaceholderImage);

    return GestureDetector(
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      child: TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(tokens.radiusMd),
        scaleMultiplier: 1.04,
        child: Column(
          crossAxisAlignment: isCenter ? CrossAxisAlignment.center : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              decoration: BoxDecoration(
                color: tokens.surfaceSubtle,
                borderRadius: BorderRadius.circular(tokens.radiusMd),
                boxShadow: [
                  BoxShadow(
                    color: tokens.shadowColor,
                    blurRadius: tokens.shadowCardBlur,
                    offset: const Offset(0, 2.5),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(tokens.radiusMd),
                child: Stack(
                  children: [
                    AspectRatio(
                      aspectRatio: 1.0,
                      child: useLetterAvatar
                          ? _buildLetterAvatar(context, item.title)
                          : HikerImage(
                              imageUrl: item.img,
                              fit: BoxFit.cover,
                            ),
                    ),
                    Positioned.fill(
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(tokens.radiusMd),
                            border: Border.all(color: tokens.borderSubtle, width: 0.7),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 6, 2, 2),
              child: HikerRichText(
                text: item.title,
                textAlign: isCenter ? TextAlign.center : TextAlign.left,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.1,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
