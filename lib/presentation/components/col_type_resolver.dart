import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import 'tv_focusable_card.dart';
import 'hiker_rich_text.dart';
import 'hiker_embedded_webview.dart';
import 'hiker_image.dart';

/// 动态 60 栅格条目组件解析与流体聚合排版构建器 (ColTypeResolver)
///
/// 核心突破：
/// 1. 流体聚类 (Flow Grouping)：自动将连续的 `scroll_button` 聚合为单行水平滑动胶囊栏，绝不逐行切碎；
/// 2. 弹性流式 (Flex Wrap)：自动将连续的 `flex_button` 聚合为自适应宽度的 Wrap 按钮流，杜绝文字截断；
/// 3. 真实交互输入框 (Interactive Input)：提供真实可编辑的搜索输入框，支持回车/点击触发动态搜索闭包；
/// 4. 海阔内置图标智能映射 (HikerIconResolver)：智能解析 `hiker://images/` 虚拟图标，呈现质感矢量图标，杜绝破图灰框；
/// 5. 全面接入 TV 空间寻焦、桌面端鼠标交互与触控平滑滑动。
class ColTypeResolver {
  /// 将扁平 RuleItem 列表智能转换为流体聚类排版的 StaggeredGridTile 集合
  static List<Widget> buildFlowTiles({
    required BuildContext context,
    required List<RuleItem> items,
    required void Function(RuleItem item) onItemTap,
    Function(String streamUrl)? onPlayMedia,
    void Function(RuleItem item)? onLongPress,
  }) {
    final List<Widget> tiles = [];
    final List<RuleItem> scrollButtonBuffer = [];
    final List<RuleItem> flexButtonBuffer = [];

    void flushScrollButtons() {
      if (scrollButtonBuffer.isNotEmpty) {
        final group = List<RuleItem>.from(scrollButtonBuffer);
        scrollButtonBuffer.clear();
        tiles.add(
          StaggeredGridTile.fit(
            crossAxisCellCount: 60,
            child: _buildScrollButtonGroup(context, group, onItemTap),
          ),
        );
      }
    }

    void flushFlexButtons() {
      if (flexButtonBuffer.isNotEmpty) {
        final group = List<RuleItem>.from(flexButtonBuffer);
        flexButtonBuffer.clear();
        tiles.add(
          StaggeredGridTile.fit(
            crossAxisCellCount: 60,
            child: _buildFlexButtonGroup(context, group, onItemTap),
          ),
        );
      }
    }

    for (int i = 0; i < items.length; i++) {
      final item = items[i];

      if (item.colType == ArticleColType.scrollButton) {
        flushFlexButtons();
        scrollButtonBuffer.add(item);
        continue;
      }

      if (item.colType == ArticleColType.flexButton) {
        flushScrollButtons();
        flexButtonBuffer.add(item);
        continue;
      }

      // 遇到其它普通项，先清空之前的聚类缓冲区
      flushScrollButtons();
      flushFlexButtons();

      tiles.add(
        StaggeredGridTile.fit(
          crossAxisCellCount: item.colType.spanCount,
          child: buildItemWidget(
            context: context,
            item: item,
            onTap: () => onItemTap(item),
            onPlayMedia: onPlayMedia,
            onItemTapWithParam: onItemTap,
            onLongPress: onLongPress,
          ),
        ),
      );
    }

    // 尾部收尾清空
    flushScrollButtons();
    flushFlexButtons();

    return tiles;
  }

  /// 单项组件构建入口
  static Widget buildItemWidget({
    required BuildContext context,
    required RuleItem item,
    required VoidCallback onTap,
    Function(String streamUrl)? onPlayMedia,
    void Function(RuleItem item)? onItemTapWithParam,
    void Function(RuleItem item)? onLongPress,
  }) {
    switch (item.colType) {
      // --- 电影/图片多列海报卡片 ---
      case ArticleColType.movie3:
      case ArticleColType.movie2:
      case ArticleColType.movie3Marquee:
      case ArticleColType.pic3:
      case ArticleColType.pic2:
      case ArticleColType.pic3Square:
        return _buildMovieCard(context, item, onTap, onLongPress);

      // --- 全宽单行大图 ---
      case ArticleColType.movie1:
        return _buildMovieOneCard(context, item, onTap, onLongPress);

      // --- 全宽横幅图片 ---
      case ArticleColType.pic1Card:
      case ArticleColType.cardPic1:
      case ArticleColType.pic1:
        return _buildBannerCard(context, item, onTap, onLongPress);

      // --- 纯净单张全宽/居中图片 (pic_1_full, pic_1_center) ---
      // 严格对齐海阔视界官方规范：纯粹渲染完整图片 (如验证码、规则海报)，杜绝强加影视推荐蒙层
      case ArticleColType.pic1Full:
        return _buildPic1Full(context, item, onTap, onLongPress: onLongPress, isCenter: false);
      case ArticleColType.pic1Center:
        return _buildPic1Full(context, item, onTap, onLongPress: onLongPress, isCenter: true);

      // --- 双列方卡 ---
      case ArticleColType.pic2Card:
      case ArticleColType.cardPic2:
      case ArticleColType.cardPic22:
      case ArticleColType.cardPic22Left:
        return _buildCardPic2(context, item, onTap, onLongPress);

      // --- 三列方卡 ---
      case ArticleColType.cardPic3:
      case ArticleColType.cardPic3Center:
        return _buildCardPic3(context, item, onTap, onLongPress);

      // --- 电影详情大图横置 ---
      case ArticleColType.movie1VerticalPic:
      case ArticleColType.movie1VerticalPicBlur:
      case ArticleColType.movie1LeftPic:
      case ArticleColType.icon1LeftPic:
        return _buildMovieBannerCard(context, item, onTap, onLongPress);

      // --- 图标系列 ---
      case ArticleColType.icon2:
      case ArticleColType.icon2Round:
      case ArticleColType.icon3RoundFill:
      case ArticleColType.icon3Fill:
      case ArticleColType.icon3Small:
      case ArticleColType.icon4:
      case ArticleColType.icon4Card:
      case ArticleColType.icon4Small:
      case ArticleColType.icon4Round:
      case ArticleColType.icon4RoundSmall:
      case ArticleColType.icon5:
      case ArticleColType.icon5NoCrop:
        return _buildIconCard(context, item, onTap, onLongPress);

      // --- 搜索图标（icon_1_search）---
      case ArticleColType.icon1Search:
        return _buildIconSearchCard(context, item, onTap);

      // --- 头像卡片 (avatar / text_icon) ---
      case ArticleColType.avatar:
      case ArticleColType.textIcon:
        return _buildAvatarCard(context, item, onTap, onLongPress);

      // --- 居中文本提示 ---
      case ArticleColType.textCenter1:
        return _buildTextCenter(context, item, onTap);

      // --- 按钮类（降级单个渲染，聚合由 buildFlowTiles 负责） ---
      case ArticleColType.scrollButton:
      case ArticleColType.flexButton:
        return _buildSingleActionButton(context, item, onTap);

      // --- 输入框 ---
      case ArticleColType.input:
        return _buildInputItem(context, item, onItemTapWithParam ?? (it) => onTap());

      // --- 纯文字系列 ---
      case ArticleColType.text1:
      case ArticleColType.text2:
      case ArticleColType.text3:
      case ArticleColType.text4:
      case ArticleColType.text5:
        return _buildTextItem(context, item, onTap, onLongPress);

      // --- 富文本 ---
      case ArticleColType.richText:
      case ArticleColType.longText:
        return _buildRichTextItem(context, item, onTap, onItemTapWithParam);

      // --- 分割线与空白 ---
      case ArticleColType.line:
        return _buildLineItem(context);
      case ArticleColType.lineBlank:
      case ArticleColType.blankBlock:
        return const SizedBox(height: 8);
      case ArticleColType.bigBlankBlock:
        return const SizedBox(height: 20);
      case ArticleColType.bigBigBlankBlock:
        return const SizedBox(height: 40);

      // --- header/footer 类 ---
      case ArticleColType.header:
      case ArticleColType.footer:
        return _buildHeaderFooter(context, item, onTap);

      // --- 内嵌 Web 容器 ---
      case ArticleColType.x5WebviewSingle:
        return _buildEmbeddedWebviewItem(context, item, onPlayMedia);

      // --- 视频占位 ---
      case ArticleColType.video:
        return _buildMediaBannerPlaceholder(context, item, onTap);

      default:
        if (item.img == null || item.img!.isEmpty) {
          return _buildTextItem(context, item, onTap, onLongPress);
        }
        return _buildMovieCard(context, item, onTap, onLongPress);
    }
  }

  // =========================================================================
  // --- 1. 横向平滑滚动胶囊组 (scroll_button 聚合) ---
  // =========================================================================
  static Widget _buildScrollButtonGroup(
    BuildContext context,
    List<RuleItem> group,
    void Function(RuleItem item) onItemTap,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        itemCount: group.length,
        separatorBuilder: (_, __) => const SizedBox(width: 8),
        itemBuilder: (ctx, idx) {
          final it = group[idx];
          final rawTitle = HikerRichText.getPlainText(it.title).trim();
          final isSelected = HikerRichText.isHighlighted(it.title) || it.title.contains('✓') || it.title.contains('✔');

          return TvFocusable(
            onTap: () => onItemTap(it),
            borderRadius: BorderRadius.circular(20),
            scaleMultiplier: 1.05,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isSelected
                    ? theme.colorScheme.primary
                    : (isDark
                        ? theme.colorScheme.surfaceVariant.withOpacity(0.35)
                        : theme.colorScheme.surfaceVariant.withOpacity(0.6)),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: isSelected
                      ? theme.colorScheme.primary
                      : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                  width: isSelected ? 1.5 : 0.8,
                ),
                boxShadow: isSelected
                    ? [
                        BoxShadow(
                          color: theme.colorScheme.primary.withOpacity(0.35),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ]
                    : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (isSelected) ...[
                    Icon(
                      Icons.check_rounded,
                      size: 15,
                      color: isDark ? Colors.black87 : Colors.white,
                    ),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    rawTitle.replaceAll(RegExp(r'^[✓✔]\s*'), ''),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                      color: isSelected
                          ? (isDark ? Colors.black87 : Colors.white)
                          : theme.textTheme.bodyMedium?.color?.withOpacity(0.85),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  // =========================================================================
  // --- 2. 自适应弹性流式按钮组 (flex_button 聚合) ---
  // =========================================================================
  static Widget _buildFlexButtonGroup(
    BuildContext context,
    List<RuleItem> group,
    void Function(RuleItem item) onItemTap,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      alignment: Alignment.centerLeft,
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: group.map((it) {
          final isSelected = HikerRichText.isHighlighted(it.title);

          return TvFocusable(
            onTap: () => onItemTap(it),
            borderRadius: BorderRadius.circular(12),
            scaleMultiplier: 1.05,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: isSelected
                    ? theme.colorScheme.primary.withOpacity(0.14)
                    : (isDark
                        ? theme.colorScheme.surfaceVariant.withOpacity(0.3)
                        : theme.colorScheme.surfaceVariant.withOpacity(0.5)),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isSelected
                      ? theme.colorScheme.primary
                      : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                  width: isSelected ? 1.4 : 0.8,
                ),
              ),
              child: HikerRichText(
                text: it.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                  color: isSelected
                      ? theme.colorScheme.primary
                      : theme.textTheme.bodyMedium?.color?.withOpacity(0.9),
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  // =========================================================================
  // --- 3. 真实交互输入框组件 (input) ---
  // =========================================================================
  static Widget _buildInputItem(
    BuildContext context,
    RuleItem item,
    void Function(RuleItem item) onSubmit,
  ) {
    return _InteractiveInputWidget(
      item: item,
      onSubmit: onSubmit,
    );
  }

  // =========================================================================
  // --- 4. 经典多列影视海报卡片 (movie_3, movie_2, pic_3, pic_2) ---
  // =========================================================================
  static Widget _buildMovieCard(BuildContext context, RuleItem item, VoidCallback onTap, [void Function(RuleItem)? onLongPress]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // 智能提取角标状态文案（如 "全30集"、"更新至16集"、"1080P" 等）
    final rawDesc = (item.desc ?? '').trim();
    final cleanStatus = item.extra['remarks'] != null
        ? HikerRichText.getPlainText(item.extra['remarks'].toString()).trim()
        : HikerRichText.getPlainText(rawDesc).trim();
    final hasStatus = cleanStatus.isNotEmpty && cleanStatus.length <= 20;

    return GestureDetector(
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      child: TvFocusable(
        onTap: onTap,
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
                            imageUrl: item.img,
                            fit: BoxFit.cover,
                          ),
                          // 100% 对齐 PC 端海报底部渐变蒙层与居中状态文字 (全30集 / 更新至16集)
                          if (hasStatus)
                            Positioned(
                              bottom: 0,
                              left: 0,
                              right: 0,
                              child: Container(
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
                              ),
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
                            imageUrl: item.img,
                            fit: BoxFit.cover,
                          ),
                          // 100% 对齐 PC 端海报底部渐变蒙层与居中状态文字 (全30集 / 更新至16集)
                          if (hasStatus)
                            Positioned(
                              bottom: 0,
                              left: 0,
                              right: 0,
                              child: Container(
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
                              ),
                            ),
                        ],
                      ),
                    ),
              // 卡片下方居中展示影片标题
              Padding(
                padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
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
      ),
    );
  }

  // =========================================================================
  // --- 4b. 单行大图电影卡片 (movie_1) ---
  // =========================================================================
  static Widget _buildMovieOneCard(BuildContext context, RuleItem item, VoidCallback onTap, [void Function(RuleItem)? onLongPress]) {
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

  // =========================================================================
  // --- 5. 宽屏横幅大卡片 (pic_1_card, pic_1, pic_1_center, pic_1_full) ---
  // =========================================================================
  static Widget _buildBannerCard(BuildContext context, RuleItem item, VoidCallback onTap, [void Function(RuleItem)? onLongPress]) {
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
        child: item.customHeight != null && item.customHeight! > 0
            ? SizedBox(
                height: item.customHeight,
                width: double.infinity,
                child: _buildBannerStack(context, item, theme),
              )
            : AspectRatio(
                aspectRatio: item.customAspectRatio ?? (16 / 7.2),
                child: _buildBannerStack(context, item, theme),
              ),
      ),
    );
  }

  static Widget _buildBannerStack(BuildContext context, RuleItem item, ThemeData theme) {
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

  // =========================================================================
  // --- 5.5 纯净单张全宽/居中图片 (pic_1_full, pic_1_center) ---
  // =========================================================================
  static Widget _buildPic1Full(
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

  // =========================================================================
  // --- 6. 详情页大顶部图文横置卡片 (movie_1_vertical_pic, movie_1_vertical_pic_blur, movie_1_left_pic, icon_1_left_pic) ---
  // =========================================================================
  static Widget _buildMovieBannerCard(BuildContext context, RuleItem item, VoidCallback onTap, [void Function(RuleItem)? onLongPress]) {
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
                // 1. 底层高斯模糊原图背景 (放大 1.25x 消除白边)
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
                // 2. 渐变半透明暗色保护蒙层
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
                // 3. 前景内容 (立体清晰海报封面 + 白色质感文字)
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

  // =========================================================================
  // --- 6b. 双列方块图片卡片 (card_pic_2, pic_2_card, card_pic_2_2) ---
  // =========================================================================
  static Widget _buildCardPic2(BuildContext context, RuleItem item, VoidCallback onTap, [void Function(RuleItem)? onLongPress]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return GestureDetector(
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      child: TvFocusable(
        onTap: onTap,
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
              AspectRatio(
                aspectRatio: 1.0,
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
      ),
    );
  }

  // =========================================================================
  // --- 6c. 三列方块图片卡片 (card_pic_3, card_pic_3_center) ---
  // =========================================================================
  static Widget _buildCardPic3(BuildContext context, RuleItem item, VoidCallback onTap, [void Function(RuleItem)? onLongPress]) {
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

  // =========================================================================
  // --- 7. 圆形/方头图标网格卡片 (icon_2, icon_3_round_fill, icon_4, icon_5) ---
  // =========================================================================
  static Widget _buildIconCard(BuildContext context, RuleItem item, VoidCallback onTap, [void Function(RuleItem)? onLongPress]) {
    final theme = Theme.of(context);
    final rawImg = item.img ?? '';
    final hasValidHttpImg = rawImg.startsWith('http://') || rawImg.startsWith('https://');

    final semanticInfo = _resolveSemanticIcon(item);

    return GestureDetector(
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      child: TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        scaleMultiplier: 1.06,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: theme.colorScheme.surfaceVariant.withOpacity(0.4),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.06),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: ClipOval(
                  child: hasValidHttpImg
                      ? HikerImage(
                          imageUrl: rawImg,
                          fit: BoxFit.cover,
                          errorWidget: Icon(semanticInfo.icon, color: theme.colorScheme.primary, size: 24),
                        )
                      : Icon(semanticInfo.icon, color: theme.colorScheme.primary, size: 24),
                ),
              ),
              const SizedBox(height: 6),
              HikerRichText(
                text: item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // --- 7b. 搜索图标单行卡片 (icon_1_search) ---
  // =========================================================================
  static Widget _buildIconSearchCard(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final rawImg = item.img ?? '';
    final hasValidImg = rawImg.startsWith('http://') || rawImg.startsWith('https://');

    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.02,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 14),
        decoration: BoxDecoration(
          color: theme.cardColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
            width: 0.8,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: theme.colorScheme.primary.withOpacity(0.1),
              ),
              child: ClipOval(
                child: hasValidImg
                    ? CachedNetworkImage(imageUrl: rawImg, fit: BoxFit.cover)
                    : Icon(Icons.search_rounded, size: 20, color: theme.colorScheme.primary),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: HikerRichText(
                text: item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
            Icon(Icons.chevron_right_rounded, size: 18, color: theme.hintColor),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // --- 7c. 头像卡片 (avatar / text_icon) ---
  // =========================================================================
  static Widget _buildAvatarCard(BuildContext context, RuleItem item, VoidCallback onTap, [void Function(RuleItem)? onLongPress]) {
    final theme = Theme.of(context);
    final rawImg = item.img ?? '';
    final hasValidImg = rawImg.startsWith('http://') || rawImg.startsWith('https://');

    return GestureDetector(
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      child: TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(14),
        scaleMultiplier: 1.05,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: theme.colorScheme.surfaceVariant.withOpacity(0.5),
                ),
                child: ClipOval(
                  child: hasValidImg
                      ? CachedNetworkImage(imageUrl: rawImg, fit: BoxFit.cover)
                      : Icon(Icons.person_outline_rounded, size: 30, color: theme.colorScheme.primary),
                ),
              ),
              const SizedBox(height: 6),
              HikerRichText(
                text: item.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w500),
              ),
              if (item.desc != null && item.desc!.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  HikerRichText.getPlainText(item.desc!),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 10.5, color: theme.hintColor),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // --- 7d. 页头/页脚卡片 (header / footer) ---
  // =========================================================================
  static Widget _buildHeaderFooter(BuildContext context, RuleItem item, VoidCallback onTap) {
    return _buildTextItem(context, item, onTap);
  }

  /// 语义图标智能识别辅助
  static _SemanticIconInfo _resolveSemanticIcon(RuleItem item) {
    final text = '${item.title} ${item.desc ?? ''} ${item.img ?? ''} ${item.picUrl ?? ''}'.toLowerCase();

    if (text.contains('search') || text.contains('搜索') || text.contains('精准') || text.contains('查找')) {
      return const _SemanticIconInfo(
        Icons.search_rounded,
        [Color(0xFF2979FF), Color(0xFF1565C0)],
      );
    }
    if (text.contains('cloud') || text.contains('阿里') || text.contains('网盘') || text.contains('云盘') || text.contains('夸克')) {
      return const _SemanticIconInfo(
        Icons.cloud_outlined,
        [Color(0xFF00B0FF), Color(0xFF00838F)],
      );
    }
    if (text.contains('fire') || text.contains('热搜') || text.contains('榜') || text.contains('热门') || text.contains('火')) {
      return const _SemanticIconInfo(
        Icons.local_fire_department_rounded,
        [Color(0xFFFF6D00), Color(0xFFDD2C00)],
      );
    }
    if (text.contains('setting') || text.contains('设置') || text.contains('模式') || text.contains('管理') || text.contains('选项')) {
      return const _SemanticIconInfo(
        Icons.tune_rounded,
        [Color(0xFF7C4DFF), Color(0xFF512DA8)],
      );
    }
    if (text.contains('history') || text.contains('历史') || text.contains('足迹') || text.contains('记录')) {
      return const _SemanticIconInfo(
        Icons.history_rounded,
        [Color(0xFF00BFA5), Color(0xFF00796B)],
      );
    }
    if (text.contains('user') || text.contains('我的') || text.contains('账号') || text.contains('个人') || text.contains('作者')) {
      return const _SemanticIconInfo(
        Icons.person_outline_rounded,
        [Color(0xFFAB47BC), Color(0xFF6A1B9A)],
      );
    }

    return const _SemanticIconInfo(
      Icons.apps_rounded,
      [Color(0xFF3F51B5), Color(0xFF1A237E)],
    );
  }

  // =========================================================================
  // --- 8. 居中提示卡片 (text_center_1) ---
  // =========================================================================
  static Widget _buildTextCenter(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cleanUrl = (item.url ?? '').trim();
    final strippedUrl = cleanUrl.replaceAll(RegExp(r'#[a-zA-Z0-9_-]+#'), '');
    final isActionable = cleanUrl.isNotEmpty && strippedUrl != 'hiker://empty' && strippedUrl != '';
    final isCountdown = item.title.contains('秒后继续');
    final displayTitle = isCountdown ? '我同意以上要求 (点击立即进入)' : item.title;
    final isHighlighted = isCountdown || HikerRichText.isHighlighted(item.title);
    final lineVisible = item.extra['lineVisible'] != false;

    // 1. 无交互行为的居中文本标题（如《云盘君》的使用前须知、免责条款头部）
    if (!isActionable) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.symmetric(vertical: lineVisible ? 12 : 8, horizontal: 16),
        alignment: Alignment.center,
        child: HikerRichText(
          text: item.title,
          textAlign: TextAlign.center,
          style: TextStyle(
            fontSize: 17.5,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.4,
            color: isHighlighted
                ? theme.colorScheme.primary
                : theme.textTheme.titleMedium?.color?.withOpacity(0.92),
          ),
        ),
      );
    }

    // 2. 具备交互动作的操作按钮/胶囊（如“我同意以上要求”、“20秒后继续”）
    return Center(
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
        child: TvFocusable(
          onTap: onTap,
          borderRadius: BorderRadius.circular(24),
          scaleMultiplier: 1.03,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 26),
            decoration: BoxDecoration(
              gradient: isHighlighted
                  ? LinearGradient(
                      colors: [
                        theme.colorScheme.primary,
                        theme.colorScheme.primary.withBlue((theme.colorScheme.primary.blue + 30).clamp(0, 255)),
                      ],
                    )
                  : null,
              color: isHighlighted
                  ? null
                  : (isDark
                      ? theme.colorScheme.surfaceContainerHigh.withOpacity(0.6)
                      : theme.colorScheme.primary.withOpacity(0.1)),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(
                color: isHighlighted
                    ? theme.colorScheme.primary
                    : theme.colorScheme.primary.withOpacity(0.35),
                width: isHighlighted ? 1.2 : 0.9,
              ),
              boxShadow: [
                BoxShadow(
                  color: isHighlighted
                      ? theme.colorScheme.primary.withOpacity(0.28)
                      : Colors.black.withOpacity(isDark ? 0.2 : 0.04),
                  blurRadius: isHighlighted ? 10 : 4,
                  offset: const Offset(0, 2.5),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  isHighlighted ? Icons.check_circle_rounded : Icons.touch_app_rounded,
                  size: 17,
                  color: isHighlighted
                      ? theme.colorScheme.onPrimary
                      : theme.colorScheme.primary,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: HikerRichText(
                    text: displayTitle,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 14.5,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 0.3,
                      color: isHighlighted
                          ? theme.colorScheme.onPrimary
                          : theme.colorScheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // --- 9. 单个按钮独立渲染降级 ---
  // =========================================================================
  static Widget _buildSingleActionButton(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isSelected = HikerRichText.isHighlighted(item.title);

    return TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.05,
      child: Container(
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: isSelected
              ? theme.colorScheme.primary.withOpacity(0.15)
              : theme.colorScheme.primaryContainer.withOpacity(0.3),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? theme.colorScheme.primary : theme.colorScheme.primary.withOpacity(0.2),
            width: isSelected ? 1.4 : 0.8,
          ),
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.center,
          child: HikerRichText(
            text: item.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
              color: theme.colorScheme.primary,
            ),
          ),
        ),
      ),
    );
  }

  // =========================================================================
  // --- 10. 文本条目 (text_1, text_2, text_3, text_4, text_5) ---
  // =========================================================================
  static Widget _buildTextItem(BuildContext context, RuleItem item, VoidCallback onTap, [void Function(RuleItem)? onLongPress]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isSelected = HikerRichText.isHighlighted(item.title);
    final isMultiCol = item.colType != ArticleColType.text1;

    if (!isMultiCol) {
      final rawText = HikerRichText.getPlainText(item.title).trim();
      final hasSectionSymbol = RegExp(r'^[▐▌▍▎█■◆▲►▶]').hasMatch(rawText);
      final isSectionHeader = hasSectionSymbol || (rawText.length <= 15 && (rawText.contains('推荐') || rawText.contains('榜') || rawText.contains('热') || rawText.contains('精选') || rawText.contains('分类')));
      final displayTitle = rawText.replaceAll(RegExp(r'^[▐▌▍▎█■◆▲►▶]\s*'), '').replaceAll(RegExp(r'^[“"”\s]+|[“"”\s]+$'), '');

      return GestureDetector(
        onLongPress: onLongPress != null ? () => onLongPress(item) : null,
        child: TvFocusable(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          scaleMultiplier: 1.02,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            alignment: Alignment.centerLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // 100% 对齐 PC 端 SectionHeaderCard 的主题色 Accent Bar 竖条
                if (isSectionHeader || isSelected)
                  Container(
                    width: 3.5,
                    height: 16,
                    margin: const EdgeInsets.only(right: 8),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary,
                      borderRadius: BorderRadius.circular(2),
                      boxShadow: [
                        BoxShadow(
                          color: theme.colorScheme.primary.withOpacity(0.4),
                          blurRadius: 4,
                          offset: const Offset(0, 1),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: Text(
                    displayTitle.isNotEmpty ? displayTitle : rawText,
                    style: TextStyle(
                      fontSize: isSectionHeader ? 15.5 : 14.5,
                      fontWeight: (isSectionHeader || isSelected) ? FontWeight.bold : FontWeight.w600,
                      letterSpacing: -0.2,
                      color: theme.textTheme.titleMedium?.color,
                    ),
                  ),
                ),
                if (item.desc != null && item.desc!.isNotEmpty)
                  Text(
                    HikerRichText.getPlainText(item.desc!),
                    style: TextStyle(fontSize: 11.5, color: theme.hintColor),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return GestureDetector(
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      child: TvFocusable(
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
                  : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
              width: isSelected ? 1.5 : 0.8,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withOpacity(isSelected ? 0.08 : (isDark ? 0.15 : 0.03)),
                blurRadius: 6,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.center,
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
        ),
      ),
    );
  }

  // =========================================================================
  // --- 11. 正文富文本排版 (rich_text, long_text) ---
  // =========================================================================
  static Widget _buildRichTextItem(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap, [
    void Function(RuleItem item)? onItemTapWithParam,
  ]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cleanUrl = (item.url ?? '').trim();
    final strippedUrl = cleanUrl.replaceAll(RegExp(r'#[a-zA-Z0-9_-]+#'), '');
    final hasAction = cleanUrl.isNotEmpty && strippedUrl != 'hiker://empty' && strippedUrl != '';

    final contentWidget = Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 18),
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.surfaceContainerHigh.withOpacity(0.4)
            : theme.colorScheme.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withOpacity(0.35),
          width: 0.8,
        ),
      ),
      child: HikerRichText(
        text: item.title,
        style: TextStyle(
          fontSize: 14.5,
          height: 1.75,
          letterSpacing: 0.35,
          color: theme.textTheme.bodyMedium?.color?.withOpacity(0.92),
        ),
        onLinkTap: (url) {
          if (onItemTapWithParam != null) {
            onItemTapWithParam(RuleItem(title: '', url: url));
          } else {
            onTap();
          }
        },
      ),
    );

    if (hasAction) {
      return TvFocusable(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        scaleMultiplier: 1.01,
        child: contentWidget,
      );
    }
    return contentWidget;
  }

  // =========================================================================
  // --- 12. 分割线与空白占位 ---
  // =========================================================================
  static Widget _buildLineItem(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      child: Divider(
        height: 1,
        thickness: 0.8,
        color: theme.colorScheme.outlineVariant.withOpacity(0.35),
      ),
    );
  }

  static Widget _buildBlankItem() {
    return const SizedBox(height: 12);
  }

  // =========================================================================
  // --- 13. 媒体与内嵌 Web 容器 (video, x5_webview_single) ---
  // =========================================================================
  static Widget _buildMediaBannerPlaceholder(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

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
              child: Icon(Icons.play_circle_fill_rounded, color: theme.colorScheme.primary, size: 24),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  HikerRichText(
                    text: item.title.isNotEmpty ? item.title : '开始播放媒体',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    item.url != null && item.url!.isNotEmpty ? item.url! : (item.desc ?? '原生流媒体极速起播'),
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
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '播放',
                    style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                  ),
                  SizedBox(width: 2),
                  Icon(Icons.arrow_forward_ios_rounded, color: Colors.white, size: 10),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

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

class _SemanticIconInfo {
  final IconData icon;
  final List<Color> gradientColors;
  const _SemanticIconInfo(this.icon, this.gradientColors);
}

/// 真实可交互可输入的搜索组件
class _InteractiveInputWidget extends StatefulWidget {
  final RuleItem item;
  final void Function(RuleItem item) onSubmit;

  const _InteractiveInputWidget({
    required this.item,
    required this.onSubmit,
  });

  @override
  State<_InteractiveInputWidget> createState() => _InteractiveInputWidgetState();
}

class _InteractiveInputWidgetState extends State<_InteractiveInputWidget> {
  late TextEditingController _controller;

  @override
  void initState() {
    super.initState();
    final defaultVal = widget.item.extra['defaultValue']?.toString() ??
        widget.item.input ??
        '';
    _controller = TextEditingController(text: defaultVal);
  }

  @override
  void didUpdateWidget(covariant _InteractiveInputWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final newDefaultVal = widget.item.extra['defaultValue']?.toString() ??
        widget.item.input ??
        '';
    if (newDefaultVal != _controller.text && newDefaultVal.isNotEmpty) {
      _controller.text = newDefaultVal;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _triggerSubmit() {
    final query = _controller.text.trim();
    final updatedItem = widget.item.copyWith(input: query);
    widget.onSubmit(updatedItem);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final bool isExplicitSearch = widget.item.title == '搜索' || (widget.item.desc?.contains('搜') == true);
    final String defaultHint = isExplicitSearch ? '输入关键词搜索全网资源...' : '请输入内容...';
    final hintText = widget.item.desc?.isNotEmpty == true
        ? widget.item.desc!
        : (widget.item.title.isNotEmpty && widget.item.title != '搜索'
            ? widget.item.title
            : defaultHint);

    final String actionText = widget.item.title.isNotEmpty && widget.item.title != '搜索'
        ? widget.item.title
        : (isExplicitSearch ? '搜索' : '确认');

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.surfaceVariant.withOpacity(0.35)
            : theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: theme.colorScheme.primary.withOpacity(0.3),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: theme.colorScheme.primary.withOpacity(0.06),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          const SizedBox(width: 14),
          Icon(
            isExplicitSearch ? Icons.search_rounded : Icons.edit_note_rounded,
            size: 22,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _controller,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
              decoration: InputDecoration(
                hintText: hintText,
                hintStyle: TextStyle(
                  color: theme.hintColor.withOpacity(0.6),
                  fontSize: 13.5,
                ),
                border: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onSubmitted: (_) => _triggerSubmit(),
            ),
          ),
          if (_controller.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear_rounded, size: 18),
              onPressed: () {
                setState(() {
                  _controller.clear();
                });
                _triggerSubmit();
              },
              tooltip: '清空',
              splashRadius: 18,
            ),
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: FilledButton(
              onPressed: _triggerSubmit,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(
                actionText,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
