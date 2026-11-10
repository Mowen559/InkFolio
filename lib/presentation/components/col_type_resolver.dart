import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import 'tv_focusable_card.dart';
import 'hiker_rich_text.dart';
import 'hiker_embedded_webview.dart';

/// 动态 60 栅格条目组件解析与构建器 (全面接入 TV 空间寻焦与响应式交互)
class ColTypeResolver {
  static Widget buildItemWidget({
    required BuildContext context,
    required RuleItem item,
    required VoidCallback onTap,
    Function(String streamUrl)? onPlayMedia,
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
      case ArticleColType.icon2:
      case ArticleColType.icon3RoundFill:
      case ArticleColType.icon4:
      case ArticleColType.icon5:
        return _buildIconCard(context, item, onTap);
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
      case ArticleColType.richText:
      case ArticleColType.longText:
        return _buildRichTextItem(context, item, onTap);
      case ArticleColType.line:
        return _buildLineItem(context);
      case ArticleColType.lineBlank:
      case ArticleColType.blankBlock:
        return _buildBlankItem();
      case ArticleColType.x5WebviewSingle:
        return _buildEmbeddedWebviewItem(context, item, onPlayMedia);
      case ArticleColType.video:
        return _buildMediaBannerPlaceholder(context, item, onTap);
      default:
        if (item.img == null || item.img!.isEmpty) {
          return _buildTextItem(context, item, onTap);
        }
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
                          HikerRichText.getPlainText(item.extra['remarks'].toString()),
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
            // 标题与副标题区 (统一接入 HikerRichText，清洗 HTML 标签与引号)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  HikerRichText(
                    text: item.title,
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
                    HikerRichText(
                      text: item.desc!,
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
              // 文字内容 (统一接入 HikerRichText)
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
                  HikerRichText(
                    text: item.title,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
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
    );
  }

  /// 圆形/方头图标网格卡片 (icon_2, icon_3_round_fill, icon_4, icon_5)
  static Widget _buildIconCard(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.06,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(20),
              child: SizedBox(
                width: 44,
                height: 44,
                child: item.img != null && item.img!.isNotEmpty
                    ? CachedNetworkImage(imageUrl: item.img!, fit: BoxFit.cover)
                    : Container(
                        color: theme.colorScheme.primary.withOpacity(0.12),
                        child: Icon(Icons.apps_rounded, color: theme.colorScheme.primary, size: 24),
                      ),
              ),
            ),
            const SizedBox(height: 5),
            HikerRichText(
              text: item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
            ),
          ],
        ),
      ),
    );
  }

  /// 居中提示卡片 (text_center_1，例如书单加载提示或重试按钮)
  static Widget _buildTextCenter(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: 1.02,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: theme.colorScheme.primary.withOpacity(0.08),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: theme.colorScheme.primary.withOpacity(0.25),
            width: 1.0,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? 0.15 : 0.03),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.refresh_rounded, size: 18, color: theme.colorScheme.primary),
            const SizedBox(width: 8),
            Flexible(
              child: HikerRichText(
                text: item.title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.bold,
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ],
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
        child: HikerRichText(
          text: item.title,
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

  /// 文本条目 (text_1, text_2, text_3, text_4, text_5)
  static Widget _buildTextItem(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isSelected = HikerRichText.isHighlighted(item.title);
    final isMultiCol = item.colType != ArticleColType.text1;

    // 单列大标题与多列选项胶囊分流处理
    if (!isMultiCol) {
      // 经典满宽标题栏/正文行 (text_1)
      return TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        scaleMultiplier: 1.02,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          alignment: Alignment.centerLeft,
          decoration: BoxDecoration(
            color: isSelected
                ? theme.colorScheme.primary.withOpacity(0.12)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: isSelected
                ? Border.all(color: theme.colorScheme.primary.withOpacity(0.3), width: 1.2)
                : null,
          ),
          child: Row(
            children: [
              if (isSelected) ...[
                Container(
                  width: 3.5,
                  height: 14,
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ],
              Expanded(
                child: HikerRichText(
                  text: item.title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                    color: isSelected
                        ? theme.colorScheme.primary
                        : theme.textTheme.titleMedium?.color,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }

    // 多列标签网格胶囊 (text_2, text_3, text_4, text_5 - 经典分类/排行榜/书单标签)
    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.05,
      child: Container(
        height: 40,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected
              ? theme.colorScheme.primary.withOpacity(0.12)
              : (isDark
                  ? theme.colorScheme.surfaceVariant.withOpacity(0.28)
                  : theme.cardColor),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected
                ? theme.colorScheme.primary
                : (isDark
                    ? Colors.white.withOpacity(0.08)
                    : Colors.black.withOpacity(0.06)),
            width: isSelected ? 1.5 : 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(
                isSelected ? 0.08 : (isDark ? 0.15 : 0.03),
              ),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: HikerRichText(
          text: item.title,
          textAlign: TextAlign.center,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
            color: isSelected
                ? theme.colorScheme.primary
                : theme.textTheme.titleMedium?.color?.withOpacity(0.9),
          ),
        ),
      ),
    );
  }

  /// 正文富文本排版组件 (rich_text, long_text - 小说正文/长文章专用)
  static Widget _buildRichTextItem(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final hasAction = (item.url != null && item.url!.isNotEmpty && item.url != 'hiker://empty');

    final contentWidget = Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      child: HikerRichText(
        text: item.title,
        style: TextStyle(
          fontSize: 16,
          height: 1.75,
          letterSpacing: 0.3,
          color: theme.textTheme.bodyLarge?.color?.withOpacity(0.9),
        ),
      ),
    );

    if (hasAction) {
      return TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        scaleMultiplier: 1.02,
        child: contentWidget,
      );
    }
    return contentWidget;
  }

  /// 水平分割线 (line)
  static Widget _buildLineItem(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 8),
      child: Divider(height: 1, thickness: 0.8),
    );
  }

  /// 占位空白 (line_blank, blank_block)
  static Widget _buildBlankItem() {
    return const SizedBox(height: 14);
  }

  /// 媒体卡片占位/WebView 嵌入应用卡片 (video, x5_webview_single)
  static Widget _buildMediaBannerPlaceholder(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isWebview = item.colType == ArticleColType.x5WebviewSingle;
    final iconData = isWebview ? Icons.travel_explore_rounded : Icons.play_circle_fill_rounded;

    final displayTitle = item.title.isNotEmpty
        ? item.title
        : (isWebview ? '进入网页应用' : '开始播放媒体');

    final displaySub = item.url != null && item.url!.isNotEmpty
        ? item.url!
        : (item.desc ?? (isWebview ? '支持智能视频嗅探与广告拦截' : '原生流媒体极速起播'));

    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      scaleMultiplier: 1.02,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: isDark
                ? [
                    theme.colorScheme.surfaceVariant.withOpacity(0.4),
                    theme.colorScheme.surface.withOpacity(0.6),
                  ]
                : [
                    theme.colorScheme.primaryContainer.withOpacity(0.25),
                    theme.colorScheme.surface,
                  ],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: theme.colorScheme.primary.withOpacity(0.18),
            width: 1,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.03),
              blurRadius: 8,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Row(
          children: [
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(iconData, color: theme.colorScheme.primary, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  HikerRichText(
                    text: displayTitle,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    displaySub,
                    style: TextStyle(
                      fontSize: 12,
                      color: theme.colorScheme.onSurfaceVariant.withOpacity(0.8),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    isWebview ? '打开应用' : '播放',
                    style: TextStyle(
                      color: theme.colorScheme.onPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    color: theme.colorScheme.onPrimary,
                    size: 10,
                  ),
                ],
              ),
            ),
          ],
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

  /// 真实内嵌 Web 容器 (x5_webview_single)
  static Widget _buildEmbeddedWebviewItem(
    BuildContext context,
    RuleItem item,
    Function(String streamUrl)? onPlayMedia,
  ) {
    double itemHeight = 320;
    if (item.desc != null && item.desc!.isNotEmpty) {
      final parts = item.desc!.split('&&');
      for (final part in parts) {
        final p = part.trim();
        final parsed = double.tryParse(p);
        if (parsed != null && parsed > 50) {
          itemHeight = parsed;
          break;
        }
      }
    }

    final rawUrl = (item.url ?? '').trim();
    if (!rawUrl.startsWith('http')) {
      return _buildMediaBannerPlaceholder(context, item, () {});
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: HikerEmbeddedWebview(
        url: rawUrl,
        height: itemHeight,
        ruleTitle: item.title,
        extra: item.extra,
        onMediaDetected: onPlayMedia,
      ),
    );
  }
}
