import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart' show PointerScrollEvent;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import 'tv_focusable_card.dart';
import 'hiker_rich_text.dart';
import 'hiker_embedded_webview.dart';
import 'hiker_image.dart';
import 'hiker_banner_carousel.dart';
import 'hiker_hero_banner_card.dart';
import '../../core/engine/hiker_isolate_runner.dart';
import '../../core/engine/sandbox/hiker_storage_bridge.dart';
import '../../core/device/device_profile.dart';

/// 动态 60 栅格条目组件解析与流体聚合排版构建器 (ColTypeResolver)
///
/// 核心突破：
/// 1. 流体聚类 (Flow Grouping)：自动将连续的 `scroll_button` 聚合为单行水平滑动胶囊栏，绝不逐行切碎；
/// 2. 弹性流式 (Flex Wrap)：自动将连续的 `flex_button` 聚合为自适应宽度的 Wrap 按钮流，杜绝文字截断；
/// 3. 真实交互输入框 (Interactive Input)：提供真实可编辑的搜索输入框，支持回车/点击触发动态搜索闭包；
/// 4. 海阔内置图标智能映射 (HikerIconResolver)：智能解析 `hiker://images/` 虚拟图标，呈现质感矢量图标，杜绝破图灰框；
/// 5. 全面接入 TV 空间寻焦、桌面端鼠标交互与触控平滑滑动。
class ColTypeResolver {
  /// 统一高精度栅格总列数 (60 * 42 = 2520，完美整除 2~10/12/15/20/30/60 列)
  static const int gridCrossAxisCount = 2520;

  /// 根据容器宽度自适应调整高精度栅格跨度 (大屏自动增加列数、缩小单卡尺寸以提升信息密度，小屏保持海阔原生列数)
  static int _resolveResponsiveSpan(ArticleColType colType, double? availableWidth) {
    const int scale = 42;
    final baseSpan = colType.spanCount;
    if (baseSpan >= 60) {
      return gridCrossAxisCount;
    }
    if (availableWidth == null || availableWidth < 600) {
      return baseSpan * scale;
    }

    if (baseSpan == 20) {
      // 图标按钮行 (icon_small_3 等) 始终维持 3 列均分整行，避免在大屏被压缩成 8 列并在右侧留下巨幅空白
      final isIconGroup = colType == ArticleColType.icon3Small ||
          colType == ArticleColType.icon3RoundFill ||
          colType == ArticleColType.icon3Fill;
      if (isIconGroup) {
        return gridCrossAxisCount ~/ 3;
      }
      if (availableWidth >= 1300) return gridCrossAxisCount ~/ 8;  // 8列
      if (availableWidth >= 1000) return gridCrossAxisCount ~/ 6;  // 6列
      if (availableWidth >= 700) return gridCrossAxisCount ~/ 5;   // 5列
      if (availableWidth >= 480) return gridCrossAxisCount ~/ 4;   // 4列
      return gridCrossAxisCount ~/ 3; // 3列
    }
    if (baseSpan == 30) {
      if (availableWidth >= 1200) return gridCrossAxisCount ~/ 6;  // 6列
      if (availableWidth >= 900) return gridCrossAxisCount ~/ 5;   // 5列
      if (availableWidth >= 650) return gridCrossAxisCount ~/ 4;   // 4列
      if (availableWidth >= 450) return gridCrossAxisCount ~/ 3;   // 3列
      return gridCrossAxisCount ~/ 2; // 2列
    }
    if (baseSpan == 15) {
      // 影视剧集黄金比例选集矩阵 (text_4): 宽屏排 8~10 列，杜绝 4:1 扁平拉伸长条
      if (availableWidth >= 1200) return gridCrossAxisCount ~/ 10; // 10列
      if (availableWidth >= 900) return gridCrossAxisCount ~/ 8;   // 8列
      if (availableWidth >= 650) return gridCrossAxisCount ~/ 6;   // 6列
      if (availableWidth >= 480) return gridCrossAxisCount ~/ 5;   // 5列
      return gridCrossAxisCount ~/ 4; // 4列 (紧凑手机屏标准 4 列)
    }
    if (baseSpan == 12) {
      if (availableWidth >= 1400) return gridCrossAxisCount ~/ 10; // 10列
      if (availableWidth >= 1050) return gridCrossAxisCount ~/ 8;  // 8列
      if (availableWidth >= 750) return gridCrossAxisCount ~/ 6;   // 6列
      return gridCrossAxisCount ~/ 5; // 5列
    }
    return baseSpan * scale;
  }

  /// 将扁平 RuleItem 列表智能转换为流体聚类排版的 StaggeredGridTile 集合
  static List<Widget> buildFlowTiles({
    required BuildContext context,
    required List<RuleItem> items,
    required void Function(RuleItem item) onItemTap,
    Function(String streamUrl)? onPlayMedia,
    void Function(RuleItem item)? onLongPress,
    double? availableWidth,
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
            crossAxisCellCount: gridCrossAxisCount,
            child: RepaintBoundary(
              child: _buildScrollButtonGroup(context, group, onItemTap),
            ),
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
            crossAxisCellCount: gridCrossAxisCount,
            child: RepaintBoundary(
              child: _buildFlexButtonGroup(context, group, onItemTap),
            ),
          ),
        );
      }
    }

    bool isSingleBannerType(ArticleColType t) =>
        t == ArticleColType.pic1 ||
        t == ArticleColType.pic1Full ||
        t == ArticleColType.pic1Card ||
        t == ArticleColType.cardPic1 ||
        t == ArticleColType.bannerCarousel;

    int i = 0;
    while (i < items.length) {
      final item = items[i];

      if (item.colType == ArticleColType.scrollButton) {
        flushFlexButtons();
        scrollButtonBuffer.add(item);
        i++;
        continue;
      }

      if (item.colType == ArticleColType.flexButton) {
        flushScrollButtons();
        flexButtonBuffer.add(item);
        i++;
        continue;
      }

      // 遇到其它普通项，先清空之前的聚类缓冲区
      flushScrollButtons();
      flushFlexButtons();

      // 🌟 连续空白块智能收敛折叠 (Collapse Consecutive Blank Blocks)
      // 海阔视界 Android 原生中 item_blank_block.xml 高度仅为 1dp，许多规则（如聚阅等）为了在旧设备上换行或对齐，
      // 会循环推入 10~20 个连续 blank_block。彻底折叠跳过无意义 blankBlock，避免在流体网格中叠加产生巨大空白深坑。
      bool isBlankType(ArticleColType t) =>
          t == ArticleColType.blankBlock ||
          t == ArticleColType.lineBlank ||
          t == ArticleColType.bigBlankBlock ||
          t == ArticleColType.bigBigBlankBlock;

      if (isBlankType(item.colType)) {
        int nextIdx = i + 1;
        while (nextIdx < items.length && isBlankType(items[nextIdx].colType)) {
          nextIdx++;
        }
        i = nextIdx;
        continue;
      }

      // 🌟 智能连续推荐海报聚合 (Smart Multi-Poster Carousel Fusion)
      // 若连续出现 2~8 个单列焦点大图，将其智能融合成流媒体 Hero 级 BannerCarousel
      if (isSingleBannerType(item.colType) && (item.img?.isNotEmpty ?? false)) {
        int j = i + 1;
        final bannerGroup = <RuleItem>[item];
        while (j < items.length && j < i + 8) {
          final next = items[j];
          if (isSingleBannerType(next.colType) && (next.img?.isNotEmpty ?? false)) {
            bannerGroup.add(next);
            j++;
          } else {
            break;
          }
        }

        if (bannerGroup.length >= 2) {
          tiles.add(
            StaggeredGridTile.fit(
              crossAxisCellCount: gridCrossAxisCount,
              child: RepaintBoundary(
                child: HikerBannerCarousel(
                  item: bannerGroup.first,
                  customSlides: bannerGroup,
                  onItemClick: onItemTap,
                  onPlayMedia: onPlayMedia,
                ),
              ),
            ),
          );
          i = j;
          continue;
        }
      }

      tiles.add(
        StaggeredGridTile.fit(
          crossAxisCellCount: _resolveResponsiveSpan(item.colType, availableWidth),
          child: RepaintBoundary(
            child: buildItemWidget(
              context: context,
              item: item,
              onTap: () => onItemTap(item),
              onPlayMedia: onPlayMedia,
              onItemTapWithParam: onItemTap,
              onLongPress: onLongPress,
            ),
          ),
        ),
      );
      i++;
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

      // --- 电影级 Hero 轮播组件 (Banner Carousel) ---
      case ArticleColType.bannerCarousel:
        return HikerBannerCarousel(
          item: item,
          onItemClick: onItemTapWithParam ?? (it) => onTap(),
          onPlayMedia: onPlayMedia,
        );

      // --- 全宽单行大图 / 电影级 Hero 海报 (Hero Banner) ---
      case ArticleColType.movie1:
      case ArticleColType.pic1Card:
      case ArticleColType.cardPic1:
      case ArticleColType.pic1:
        return HikerHeroBannerCard(
          item: item,
          onTap: onTap,
          onPlayMedia: onPlayMedia,
          onLongPress: onLongPress != null ? () => onLongPress(item) : null,
        );

      // --- 纯净单张全宽/居中图片 (pic_1_full, pic_1_center) ---
      // 严格对齐海阔视界官方规范：纯粹渲染完整图片 (如验证码、活动长图)，绝不强加影视焦点推荐蒙层与详情按钮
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
        return _buildRichTextItem(context, item, onTap, onItemTapWithParam);

      // --- 代码与长文本高亮排版 (智能识别正文与源码) ---
      case ArticleColType.longText:
        if (_isSourceCodeContent(item.title)) {
          return _buildLongTextCodeItem(context, item, onTap);
        }
        return _buildRichTextItem(context, item, onTap, onItemTapWithParam);

      // --- 分割线与空白 ---
      case ArticleColType.line:
        return _buildLineItem(context);
      case ArticleColType.lineBlank:
      case ArticleColType.blankBlock:
        return _buildBlankItem();
      case ArticleColType.bigBlankBlock:
        return const SizedBox(height: 4);
      case ArticleColType.bigBigBlankBlock:
        return const SizedBox(height: 8);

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
    }
  }

  // =========================================================================
  // --- 0. 智能对比度与色彩决策辅助 (WCAG 2.1 规范) ---
  // =========================================================================
  static Color _getContrastingTextColor({
    required Color backgroundColor,
    required bool isDark,
    Color? preferredDarkText,
    Color? preferredLightText,
  }) {
    final double luminance = backgroundColor.computeLuminance();
    // 亮度阈值：> 0.45 视为浅色背景，采用深色高可读性文本；<= 0.45 视为深色背景，采用纯白文本
    if (luminance > 0.45) {
      return preferredDarkText ?? (isDark ? const Color(0xFF0F172A) : const Color(0xFF1E293B));
    } else {
      return preferredLightText ?? Colors.white;
    }
  }

  // =========================================================================
  // =========================================================================
  // --- 1. 横向平滑滚动胶囊组 (scroll_button 聚合) ---
  // =========================================================================
  static Widget _buildScrollButtonGroup(
    BuildContext context,
    List<RuleItem> group,
    void Function(RuleItem item) onItemTap,
  ) {
    return _ScrollButtonGroupWidget(
      group: group,
      onItemTap: onItemTap,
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

          final Color btnBgColor = isSelected
              ? theme.colorScheme.primary.withOpacity(0.14)
              : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9));
          final Color borderColor = isSelected
              ? theme.colorScheme.primary
              : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0));
          final Color textColor = isSelected
              ? theme.colorScheme.primary
              : (isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155));

          return TvFocusable(
            onTap: () => onItemTap(it),
            borderRadius: BorderRadius.circular(12),
            scaleMultiplier: 1.05,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: btnBgColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: borderColor,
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
                  color: textColor,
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
                            imageUrl: HikerImageUrl.promoteToUltraHd(item.img ?? ''),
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
              // 卡片下方居中展示影片标题 (统一最小高度，避免同行卡片参差不齐)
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
  // --- 4.5 纯净全宽/居中大图 (pic_1_full, pic_1_center) ---
  // =========================================================================
  /// 纯净单张全宽/居中图片组件 (pic_1_full, pic_1_center)
  /// 
  /// 严格对齐海阔视界官方规范 (ItemType: 19)：
  /// 纯粹渲染图片本身 (例如验证码、规则海报、横幅宣传图等)，
  /// 绝不强加「焦点推荐」、「查看详情」等影视专有业务蒙层与遮罩按钮。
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
  // --- 5. 宽屏横幅大卡片 (pic_1_card, pic_1) ---
  // =========================================================================
  static Widget _buildBannerCard(BuildContext context, RuleItem item, VoidCallback onTap, [void Function(RuleItem)? onLongPress]) {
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

    final bool isIconLeftPic = item.colType == ArticleColType.icon1LeftPic;
    if (isIconLeftPic) {
      final rawImg = item.img ?? '';
      final hasValidHttpImg = rawImg.startsWith('http://') || rawImg.startsWith('https://');
      final semanticInfo = _resolveSemanticIcon(item);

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

  // =========================================================================
  // --- 6b. 双列方块图片卡片 (card_pic_2, pic_2_card, card_pic_2_2) ---
  // =========================================================================
  static Widget _buildCardPic2(BuildContext context, RuleItem item, VoidCallback onTap, [void Function(RuleItem)? onLongPress]) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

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
                    ? HikerImage(imageUrl: rawImg, fit: BoxFit.cover)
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
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: theme.colorScheme.surfaceVariant.withOpacity(0.5),
                ),
                child: ClipOval(
                  child: hasValidImg
                      ? HikerImage(imageUrl: rawImg, fit: BoxFit.cover)
                      : Icon(Icons.person_outline_rounded, size: 26, color: theme.colorScheme.primary),
                ),
              ),
              const SizedBox(height: 4),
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
    if (text.contains('movie') || text.contains('film') || text.contains('video') || text.contains('影视') || text.contains('电影') || text.contains('剧') || text.contains('播放')) {
      return const _SemanticIconInfo(
        Icons.movie_filter_rounded,
        [Color(0xFF4F46E5), Color(0xFF4338CA)],
      );
    }
    if (text.contains('book') || text.contains('novel') || text.contains('read') || text.contains('小说') || text.contains('书') || text.contains('漫画')) {
      return const _SemanticIconInfo(
        Icons.menu_book_rounded,
        [Color(0xFF0EA5E9), Color(0xFF0284C7)],
      );
    }
    if (text.contains('music') || text.contains('audio') || text.contains('音乐') || text.contains('听书') || text.contains('歌')) {
      return const _SemanticIconInfo(
        Icons.headphones_rounded,
        [Color(0xFFEC4899), Color(0xFFBE185D)],
      );
    }
    if (text.contains('star') || text.contains('fav') || text.contains('收藏') || text.contains('喜欢')) {
      return const _SemanticIconInfo(
        Icons.star_rounded,
        [Color(0xFFF59E0B), Color(0xFFD97706)],
      );
    }
    if (text.contains('download') || text.contains('缓存') || text.contains('下载')) {
      return const _SemanticIconInfo(
        Icons.download_rounded,
        [Color(0xFF10B981), Color(0xFF059669)],
      );
    }
    if (text.contains('refresh') || text.contains('刷新') || text.contains('更新')) {
      return const _SemanticIconInfo(
        Icons.refresh_rounded,
        [Color(0xFF06B6D4), Color(0xFF0891B2)],
      );
    }
    if (text.contains('home') || text.contains('首页') || text.contains('主页')) {
      return const _SemanticIconInfo(
        Icons.home_rounded,
        [Color(0xFF6366F1), Color(0xFF4F46E5)],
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
      final isSectionHeader = hasSectionSymbol || (rawText.length <= 20 && (
        rawText.contains('推荐') ||
        rawText.contains('榜') ||
        rawText.contains('热') ||
        rawText.contains('精选') ||
        rawText.contains('分类') ||
        rawText.contains('更新') ||
        rawText.contains('最新') ||
        rawText.contains('热播') ||
        rawText.contains('上映') ||
        rawText.contains('专题') ||
        rawText.contains('排行')
      ));
      final displayTitle = rawText.replaceAll(RegExp(r'^[▐▌▍▎█■◆▲►▶]\s*'), '').replaceAll(RegExp(r'^[“"”\s]+|[“"”\s]+$'), '');
      final cleanUrl = (item.url ?? '').trim();
      final strippedUrl = cleanUrl.replaceAll(RegExp(r'#[a-zA-Z0-9_-]+#'), '');
      final isActionable = cleanUrl.isNotEmpty && strippedUrl != 'hiker://empty';

      final cleanTitle = HikerRichText.getPlainText(item.title)
          .replaceAll(RegExp(r'^[\u2018\u2019\u201c\u201d\x22\x27\s]+|[\u2018\u2019\u201c\u201d\x22\x27\s]+$'), '')
          .trim();
      final hasTitle = cleanTitle.isNotEmpty;
      final hasDesc = item.desc != null && item.desc!.trim().isNotEmpty;
      final descText = hasDesc ? HikerRichText.getPlainText(item.desc!).trim() : '';

      Widget contentWidget;
      if (isSectionHeader) {
        contentWidget = Text(
          displayTitle.isNotEmpty ? displayTitle : rawText,
          style: TextStyle(
            fontSize: 15.5,
            fontWeight: FontWeight.bold,
            letterSpacing: -0.2,
            color: theme.textTheme.titleMedium?.color,
          ),
        );
      } else {
        contentWidget = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (hasTitle)
              HikerRichText(
                text: item.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                  letterSpacing: -0.1,
                  color: theme.textTheme.titleMedium?.color,
                ),
              ),
            if (hasTitle && hasDesc) const SizedBox(height: 3),
            if (hasDesc)
              Text(
                descText,
                style: TextStyle(
                  fontSize: hasTitle ? 12.0 : 13.0,
                  color: hasTitle ? theme.hintColor : theme.textTheme.bodyMedium?.color?.withOpacity(0.85),
                  height: 1.35,
                ),
                softWrap: true,
              ),
          ],
        );
      }

      return TvFocusable(
        onTap: onTap,
        onLongPress: onLongPress != null ? () => onLongPress(item) : null,
        borderRadius: BorderRadius.circular(10),
        scaleMultiplier: 1.01,
        child: Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(
            horizontal: isSectionHeader ? 4 : 10,
            vertical: isSectionHeader ? 8 : 10,
          ),
          decoration: (!isSectionHeader && (isActionable || hasDesc))
              ? BoxDecoration(
                  color: theme.cardColor.withOpacity(isDark ? 0.7 : 0.9),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: isDark ? Colors.white.withOpacity(0.05) : Colors.black.withOpacity(0.04),
                    width: 0.8,
                  ),
                )
              : null,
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
                child: contentWidget,
              ),
              if (!isSectionHeader && isActionable) ...[
                const SizedBox(width: 6),
                Icon(Icons.chevron_right_rounded, size: 17, color: theme.hintColor.withOpacity(0.7)),
              ],
            ],
          ),
        ),
      );
    }

    final cleanPlain = HikerRichText.getPlainText(item.title).trim();
    // 智能识别剧集纯文本：对“第1集”、“第27集”、“01”等短剧集标题剔除规则内置的 <small><small> 恶性缩小，保证 14px 饱满清晰
    final bool isShortEpisode = cleanPlain.length <= 10 &&
        RegExp(r'^\d+$|^第\s*\d+\s*[集话期]$|^EP\s*\d+$|^[A-Za-z]?\d+[\s\-]*$', caseSensitive: false).hasMatch(cleanPlain);

    final customBg = HikerRichText.parseColor(item.extra['backgroundColor']?.toString());
    final int? bgArgb = customBg?.value;
    final bool isItemActive = isSelected || (bgArgb != null && (bgArgb == 0xFF4CAF50 || bgArgb == 0xFF22D59C));

    return TvFocusable(
      onTap: onTap,
      onLongPress: onLongPress != null ? () => onLongPress(item) : null,
      borderRadius: BorderRadius.circular(10),
      scaleMultiplier: 1.05,
      child: Container(
        height: 44,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        decoration: BoxDecoration(
          color: isItemActive
              ? theme.colorScheme.primary.withOpacity(0.14)
              : (isDark
                  ? theme.colorScheme.surfaceVariant.withOpacity(0.28)
                  : theme.colorScheme.surfaceVariant.withOpacity(0.50)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isItemActive
                ? theme.colorScheme.primary
                : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
            width: isItemActive ? 1.5 : 0.8,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isItemActive ? 0.08 : (isDark ? 0.12 : 0.03)),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: isShortEpisode
            ? Text(
                cleanPlain,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.0,
                  fontWeight: isItemActive ? FontWeight.bold : FontWeight.w600,
                  color: isItemActive
                      ? theme.colorScheme.primary
                      : theme.textTheme.titleMedium?.color?.withOpacity(0.92),
                ),
              )
            : HikerRichText(
                text: item.title,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: isItemActive ? FontWeight.bold : FontWeight.w600,
                  color: isItemActive
                      ? theme.colorScheme.primary
                      : theme.textTheme.titleMedium?.color?.withOpacity(0.9),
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
            onItemTapWithParam(item.copyWith(url: url));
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

  /// 启发式识别文本是否属于真正的 JS / 脚本源代码
  /// 坚决避免将海阔影视详情的“主演：...”、“简介：...”等自然语言段落误判为代码
  static bool _isSourceCodeContent(String raw) {
    final text = raw.trim();
    if (text.length < 15) return false;

    // 1. 强排他：自然语言常规前缀 (主演、简介、剧情、导演、公告等)
    final naturalPrefix = RegExp(
      r'^(?:主演|简介|剧情|剧情简介|导演|演员|编剧|地区|类型|上映|更新|公告|说明|提示|备注|来源|原著|制片|片长|首播|电视台|豆瓣|IMDb)[\s:：]',
      caseSensitive: false,
    );
    if (naturalPrefix.hasMatch(text)) return false;

    // 2. 统计中文字符与中文标点符号数量
    final chineseCharMatches = RegExp(r'[\u4e00-\u9fa5，。！？《》【】、；“”‘’]').allMatches(text);
    final chineseCount = chineseCharMatches.length;
    final totalLen = text.length;

    // 中文占比超过 12% 且不以明确代码关键字开头，绝对为普通中文正文/简介
    if (chineseCount > 0 && (chineseCount / totalLen) > 0.12) {
      final startsWithCodeKeyword = RegExp(
        r'^(?:function\b|const\b|let\b|var\b|class\b|import\b|export\b|module\.exports|(?:\(\s*\)\s*=>)|(?:\(\s*function))',
      ).hasMatch(text);
      if (!startsWithCodeKeyword) return false;
    }

    // 3. 典型代码特征检测 (必须包含明显代码语法构件)
    final hasCodeKeywords = RegExp(
      r'^(?:function\b|const\b|let\b|var\b|class\b|import\b|export\b|module\.exports|(?:\(\s*\)\s*=>)|(?:\(\s*function))|^\s*\{[\s\S]*\}\s*$',
    ).hasMatch(text);

    final hasDenseSyntaxSymbols = (text.contains('=>') || text.contains('===') || text.contains('!==')) &&
        text.contains('{') &&
        text.contains('}');

    return hasCodeKeywords || hasDenseSyntaxSymbols;
  }

  /// 源码与长代码专有渲染容器 (long_text)
  static Widget _buildLongTextCodeItem(
    BuildContext context,
    RuleItem item,
    VoidCallback onTap,
  ) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final code = item.title;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E1E) : const Color(0xFFF8F9FA),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.08),
          width: 1,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 顶部工具栏：包含小标签与复制代码按钮
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: isDark ? Colors.white.withOpacity(0.03) : Colors.black.withOpacity(0.02),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(15)),
              border: Border(
                bottom: BorderSide(
                  color: isDark ? Colors.white.withOpacity(0.06) : Colors.black.withOpacity(0.05),
                ),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          color: Color(0xFFFF5F56),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          color: Color(0xFFFFBD2E),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        width: 10,
                        height: 10,
                        decoration: const BoxDecoration(
                          color: Color(0xFF27C93F),
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Text(
                          '源码片段 (${code.length} 字符)',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: theme.hintColor,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                InkWell(
                  onTap: () async {
                    await Clipboard.setData(ClipboardData(text: code));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('代码已复制到剪贴板'),
                          duration: Duration(seconds: 2),
                          behavior: SnackBarBehavior.floating,
                        ),
                      );
                    }
                  },
                  borderRadius: BorderRadius.circular(8),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.copy_rounded,
                          size: 13,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 4),
                        Text(
                          '复制代码',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          // 代码正文区域
          Padding(
            padding: const EdgeInsets.all(16),
            child: SelectableText(
              code,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12.5,
                height: 1.6,
                letterSpacing: 0.1,
                color: isDark ? const Color(0xFFD4D4D4) : const Color(0xFF24292E),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // --- 12. 分割线与空白占位 ---
  // =========================================================================
  static Widget _buildLineItem(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 8),
      child: Divider(
        height: 1,
        thickness: 0.8,
        color: theme.colorScheme.outlineVariant.withOpacity(0.35),
      ),
    );
  }

  static Widget _buildBlankItem() {
    return const SizedBox.shrink();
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

  /// 解析海阔视界内嵌网页 (x5_webview_single) 的动态自适应高度
  /// 支持 screen, screen-xxx (如 screen-150), 100%, float, 以及显式数字高度与 extra.height
  static double resolveWebviewItemHeight(BuildContext context, RuleItem item) {
    final screenHeight = MediaQuery.of(context).size.height;
    final isDesktopOrLarge = screenHeight >= 700;

    // 1. 优先检查 extra.height
    if (item.extra['height'] != null) {
      final eh = double.tryParse(item.extra['height'].toString().replaceAll('px', '').replaceAll('dp', ''));
      if (eh != null && eh > 0) {
        return math.min(eh, 1600.0);
      }
    }

    // 2. 解析 desc 表达式
    if (item.desc != null && item.desc!.isNotEmpty) {
      final parts = item.desc!.split('&&');

      // 2.1 优先解析 screen / screen-xxx 视口表达式
      final screenRegex = RegExp(r'^screen(?:-(\d+))?$', caseSensitive: false);
      for (final part in parts) {
        final p = part.trim();
        final match = screenRegex.firstMatch(p);
        if (match != null) {
          final offsetStr = match.group(1);
          final offset = offsetStr != null ? double.tryParse(offsetStr) ?? 0.0 : 0.0;
          // 海阔规范中 offset (如 screen-150) 已包含顶部预留高度，仅保留 24px 页面安全底边距，避免重复过度扣减
          final deduction = offset > 0 ? offset : (isDesktopOrLarge ? 90.0 : 60.0);
          final computed = screenHeight - deduction - 24.0;
          final minBound = isDesktopOrLarge
              ? math.min(680.0, screenHeight - 60.0)
              : math.min(480.0, screenHeight - 40.0);
          return math.max(computed, minBound);
        }
      }

      // 2.2 显式全屏/弹性关键字 (100%, float, full, flex, -1, fill)
      for (final part in parts) {
        final p = part.trim().toLowerCase();
        if (p == '100%' || p == 'float' || p == 'full' || p == 'flex' || p == '-1' || p == 'fill') {
          final deduction = isDesktopOrLarge ? 90.0 : 60.0;
          final computed = screenHeight - deduction - 20.0;
          final minBound = isDesktopOrLarge
              ? math.min(680.0, screenHeight - 60.0)
              : math.min(500.0, screenHeight - 40.0);
          return math.max(computed, minBound);
        }
      }

      // 2.3 desc 中的纯数字高度 (如 500, 40, 40px)
      for (final part in parts) {
        final p = part.trim().toLowerCase().replaceAll('px', '').replaceAll('dp', '');
        final parsed = double.tryParse(p);
        if (parsed != null && parsed >= 10 && parsed <= 1600) {
          return parsed;
        }
      }
    }

    // 3. 智能语义兜底判断：
    final titleLower = item.title.trim().toLowerCase();
    final urlLower = (item.url ?? '').trim().toLowerCase();

    // 优先识别轮播/幻灯片/播单横幅组件 (如热门播单、推荐轮播图等)，按 16:9 / 2:1 黄金视觉高度呈现
    final isCarouselOrBanner = titleLower.contains('轮播') ||
        titleLower.contains('播单') ||
        titleLower.contains('幻灯') ||
        titleLower.contains('推荐') ||
        titleLower.contains('banner') ||
        titleLower.contains('slider') ||
        urlLower.contains('swiper') ||
        urlLower.contains('carousel') ||
        urlLower.contains('slide');

    if (isCarouselOrBanner) {
      return isDesktopOrLarge ? 320.0 : 230.0;
    }

    // 若明确为分类/导航/菜单/标签微型组件，在未明确指定高度时按紧凑高度保底
    final isCompactNav = titleLower.contains('分类') ||
        titleLower.contains('导航') ||
        titleLower.contains('菜单') ||
        titleLower.contains('标签');

    if (isCompactNav) {
      return isDesktopOrLarge ? 56.0 : 48.0;
    }

    // 4. 普通整页内嵌网页兜底安全保护：桌面大屏保底 680px，移动端保底 480px，彻底废除矮小截断
    return isDesktopOrLarge
        ? math.min(680.0, screenHeight - 60.0)
        : math.min(480.0, screenHeight - 40.0);
  }

  static Widget _buildEmbeddedWebviewItem(
    BuildContext context,
    RuleItem item,
    Function(String streamUrl)? onPlayMedia,
  ) {
    final rawDesc = (item.desc ?? '').trim();
    if (rawDesc == '0' || item.extra['height'] == '0' || item.extra['height'] == 0) {
      return const SizedBox.shrink();
    }
    final itemHeight = resolveWebviewItemHeight(context, item);

    final rawUrl = (item.url ?? '').trim();
    if (rawUrl.contains('SlideX.html') || item.extra['slides'] is List) {
      final rawSlides = item.extra['slides'];
      if (rawSlides is List && rawSlides.isNotEmpty) {
        return HikerBannerCarousel(
          item: item,
          onItemClick: (it) {},
          onPlayMedia: onPlayMedia,
        );
      }
      return const SizedBox.shrink();
    }

    // 拦截海阔/聚阅 X5 二级海报 Webview 与本地海报网页，升级为极致原生大屏电影海报 Banner
    final decodedUrl = _safeDecodePercent(rawUrl);

    final isPosterBanner = decodedUrl.contains('二级X5样式') ||
        rawUrl.contains('%E4%BA%8C%E7%BA%A7X5%E6%A0%B7%E5%BC%8F') ||
        decodedUrl.contains('haibao') ||
        decodedUrl.contains('header.html') ||
        decodedUrl.contains('dzHouse') ||
        decodedUrl.contains('weisyr') ||
        item.extra['id'] == 'detailid' ||
        item.extra['id'] == 'x5新样式' ||
        item.extra['isPosterBanner'] == true ||
        (item.desc != null && item.desc!.contains('list&&'));

    if (isPosterBanner) {
      final posterItem = _extractPosterItemFromWebUrl(item, rawUrl);
      if (posterItem != null) {
        return _buildLargeHeroPosterBanner(context, posterItem, () {});
      }
    }

    // 只要有有效链接 (http/https/data:/file://) 或内联 HTML 或声明了 extra['js'] / extra['html']，均渲染真实 WebView
    final hasHtmlOrJs = (item.extra['html'] != null && item.extra['html'].toString().isNotEmpty) ||
        (item.extra['js'] != null && item.extra['js'].toString().isNotEmpty);
    if (rawUrl.isEmpty && !hasHtmlOrJs) {
      return _buildMediaBannerPlaceholder(context, item, () {});
    }

    final screenWidth = MediaQuery.of(context).size.width;
    final isWideScreen = screenWidth >= 600;

    Widget webviewWidget = HikerEmbeddedWebview(
      url: rawUrl,
      height: itemHeight,
      ruleTitle: item.title,
      extra: item.extra,
      onMediaDetected: onPlayMedia,
      showToolbar: false,
    );

    if (isWideScreen) {
      webviewWidget = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 980),
          child: webviewWidget,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
      child: webviewWidget,
    );
  }

  /// 容错型百分号解码器（遭遇非法编码百分号时不抛异常，尽最大努力提取中文与纯文本）
  static String _safeDecodePercent(String input) {
    if (input.isEmpty) return '';
    try {
      return Uri.decodeFull(input);
    } catch (_) {}
    try {
      return Uri.decodeComponent(input);
    } catch (_) {}
    final buffer = StringBuffer();
    int i = 0;
    while (i < input.length) {
      if (input[i] == '%' && i + 2 < input.length) {
        final hex = input.substring(i + 1, i + 3);
        final val = int.tryParse(hex, radix: 16);
        if (val != null) {
          final bytes = <int>[val];
          i += 3;
          while (i < input.length && input[i] == '%' && i + 2 < input.length) {
            final nextHex = input.substring(i + 1, i + 3);
            final nextVal = int.tryParse(nextHex, radix: 16);
            if (nextVal != null) {
              bytes.add(nextVal);
              i += 3;
            } else {
              break;
            }
          }
          try {
            buffer.write(utf8.decode(bytes));
          } catch (_) {
            buffer.write(String.fromCharCodes(bytes));
          }
          continue;
        }
      }
      buffer.write(input[i]);
      i++;
    }
    return buffer.toString();
  }

  @visibleForTesting
  static RuleItem? extractPosterItemFromWebUrl(RuleItem original, String rawUrl) =>
      _extractPosterItemFromWebUrl(original, rawUrl);

  static RuleItem? _extractPosterItemFromWebUrl(RuleItem original, String rawUrl) {
    try {
      String text = rawUrl;
      if (text.contains('url=')) {
        text = text.substring(text.indexOf('url=') + 4);
      }
      if (text.contains('&case=')) {
        text = text.substring(0, text.indexOf('&case='));
      }
      text = _safeDecodePercent(text.replaceAll('@AND@', '&').replaceAll('@HASH@', '#'));

      final startBrace = text.indexOf('{');
      final endBrace = text.lastIndexOf('}');
      if (startBrace != -1 && endBrace > startBrace) {
        final jsonStr = text.substring(startBrace, endBrace + 1);
        final map = jsonDecode(jsonStr);
        if (map is Map) {
          final rawTitle = map['片名']?.toString() ?? map['title']?.toString() ?? original.title;
          final title = HikerRichText.getPlainText(rawTitle).trim();
          final img = map['图片']?.toString() ?? map['img']?.toString() ?? map['pic']?.toString() ?? original.img;
          final year = HikerRichText.getPlainText(map['年份']?.toString() ?? '').trim();
          
          final rawType = map['类型']?.toString() ?? '';
          final rawStatus = map['状态']?.toString() ?? '';
          final rawExtra = map['附加']?.toString() ?? '';

          // 智能分流：识别长文本与导演/主演/简介信息，避免将长段落误当作单行 Badge 标签
          final isTypeLong = rawType.length > 15 || rawType.contains('导演') || rawType.contains('主演') || rawType.contains('<');
          final isStatusLong = rawStatus.length > 20 || rawStatus.contains('导演') || rawStatus.contains('主演') || rawStatus.contains('<');

          // 短标签供 Badge 展示
          final cleanType = isTypeLong ? '' : HikerRichText.getPlainText(rawType).trim();
          final cleanStatus = isStatusLong
              ? ''
              : HikerRichText.getPlainText(rawStatus.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), ' ')).trim();

          // 将长文本与富文本元数据安全归并至 desc，供 HikerRichText 渲染为美观的富文本
          final descCandidates = <String>[];
          if (rawExtra.trim().isNotEmpty) descCandidates.add(rawExtra.trim());
          if (isTypeLong && rawType.trim().isNotEmpty) descCandidates.add(rawType.trim());
          if (isStatusLong && rawStatus.trim().isNotEmpty) descCandidates.add(rawStatus.trim());

          String desc = descCandidates.join('\n');
          if (desc.isEmpty) {
            desc = [year, cleanType, cleanStatus].where((s) => s.isNotEmpty).join(' · ');
          }

          return RuleItem(
            title: title.isNotEmpty ? title : original.title,
            desc: desc.isNotEmpty ? desc : original.desc,
            img: (img != null && img.isNotEmpty) ? img : original.img,
            url: original.url,
            colType: ArticleColType.movie1VerticalPicBlur,
            extra: {
              ...original.extra,
              'year': year,
              'type': cleanType,
              'status': cleanStatus,
              'rawDesc': desc,
              'isHeroBanner': true,
            },
          );
        }
      }
    } catch (e) {
      debugPrint('[PosterExtract] error: $e');
    }
    if ((original.img != null && original.img!.isNotEmpty) || original.title.isNotEmpty) {
      return RuleItem(
        title: original.title,
        desc: original.desc,
        img: original.img,
        url: original.url,
        colType: ArticleColType.movie1VerticalPicBlur,
        extra: {
          ...original.extra,
          'isHeroBanner': true,
        },
      );
    }
    return null;
  }

  static Widget _buildLargeHeroPosterBanner(BuildContext context, RuleItem item, VoidCallback onTap) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final screenWidth = MediaQuery.of(context).size.width;
    final isWide = screenWidth >= 640;

    final posterHeight = isWide ? 220.0 : 160.0;
    final coverWidth = isWide ? 140.0 : 105.0;
    final coverHeight = isWide ? 196.0 : 147.0;

    final year = item.extra['year']?.toString() ?? '';
    final type = item.extra['type']?.toString() ?? '';
    final status = item.extra['status']?.toString() ?? '';
    final displayDesc = (item.extra['rawDesc'] != null && item.extra['rawDesc'].toString().trim().isNotEmpty)
        ? item.extra['rawDesc'].toString()
        : (item.desc ?? '');

    Widget content = TvFocusable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      scaleMultiplier: 1.01,
      child: Container(
        height: posterHeight,
        margin: const EdgeInsets.symmetric(vertical: 8, horizontal: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(isDark ? 0.45 : 0.18),
              blurRadius: 16,
              offset: const Offset(0, 6),
            )
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Positioned.fill(
              child: item.img != null && item.img!.isNotEmpty && !item.img!.startsWith('hiker://')
                  ? ImageFiltered(
                      imageFilter: ui.ImageFilter.blur(sigmaX: 35, sigmaY: 35),
                      child: Transform.scale(
                        scale: 1.3,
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
                      Colors.black.withOpacity(0.70),
                      Colors.black.withOpacity(0.88),
                    ],
                  ),
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.symmetric(horizontal: isWide ? 20 : 12, vertical: isWide ? 14 : 10),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: Colors.white.withOpacity(0.15), width: 1),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.6),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: coverWidth,
                        height: coverHeight,
                        child: HikerImage(
                          imageUrl: item.img,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  ),
                  SizedBox(width: isWide ? 20 : 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        HikerRichText(
                          text: item.title,
                          style: TextStyle(
                            fontSize: isWide ? 22 : 17,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                            letterSpacing: -0.3,
                            shadows: const [
                              Shadow(color: Colors.black87, blurRadius: 4, offset: Offset(0, 1)),
                            ],
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          children: [
                            if (status.isNotEmpty) ...[
                              for (final st in status.split(RegExp(r'\s*[·•.]\s*')))
                                if (st.trim().isNotEmpty && st.trim() != year)
                                  _buildPosterBadge(context, st.trim(), isHighlight: st.contains('⭐') || st.contains('集') || st.contains('完结')),
                            ],
                            if (year.isNotEmpty && !status.contains(year))
                              _buildPosterBadge(context, year),
                            if (type.isNotEmpty)
                              _buildPosterBadge(context, type),
                          ],
                        ),
                        if (displayDesc.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          HikerRichText(
                            text: displayDesc,
                            style: TextStyle(
                              fontSize: isWide ? 13 : 11.5,
                              color: Colors.white.withOpacity(0.82),
                              height: 1.35,
                            ),
                            maxLines: isWide ? 4 : 3,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    if (isWide) {
      content = Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: content,
        ),
      );
    }
    return content;
  }

  static Widget _buildPosterBadge(BuildContext context, String text, {bool isHighlight = false}) {
    final cleanText = HikerRichText.getPlainText(text).trim();
    if (cleanText.isEmpty || cleanText.length > 15 || cleanText.contains('导演') || cleanText.contains('主演')) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: isHighlight
            ? theme.colorScheme.primary.withOpacity(0.85)
            : Colors.white.withOpacity(0.18),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isHighlight ? theme.colorScheme.primary : Colors.white.withOpacity(0.25),
          width: 0.6,
        ),
      ),
      child: Text(
        cleanText,
        style: TextStyle(
          fontSize: 11,
          fontWeight: isHighlight ? FontWeight.bold : FontWeight.w500,
          color: Colors.white,
        ),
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
  late final FocusNode _focusNode;
  late final FocusNode _submitFocusNode;
  Timer? _onChangeDebounce;

  @override
  void initState() {
    super.initState();
    final defaultVal = widget.item.extra['defaultValue']?.toString() ??
        widget.item.input ??
        '';
    _controller = TextEditingController(text: defaultVal);
    _focusNode = FocusNode(onKeyEvent: _handleInputKeyEvent);
    _submitFocusNode = FocusNode(onKeyEvent: _handleSubmitKeyEvent);
    _focusNode.addListener(_onFocusChange);
    _submitFocusNode.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (!mounted) return;
    setState(() {});
  }

  KeyEventResult _handleInputKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    // 1. 向下键：移动到下方列表，绝不发生锁死
    if (key == LogicalKeyboardKey.arrowDown) {
      final moved = node.focusInDirection(TraversalDirection.down);
      if (!moved) {
        FocusScope.of(context).nextFocus();
      }
      return KeyEventResult.handled;
    }

    // 2. 向上键：顺畅移动到上方通顶标题栏（顶栏组件）
    if (key == LogicalKeyboardKey.arrowUp) {
      final moved = node.focusInDirection(TraversalDirection.up);
      if (!moved) {
        FocusScope.of(context).previousFocus();
      }
      return KeyEventResult.handled;
    }

    // 3. 向右键：当光标处于末尾或文本为空时，焦点转移至右侧提交按钮
    if (key == LogicalKeyboardKey.arrowRight) {
      final textLen = _controller.text.length;
      final sel = _controller.selection;
      if (textLen == 0 || (sel.isValid && sel.baseOffset >= textLen)) {
        _submitFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
    }

    // 4. TV 遥控器返回键 / Escape：取消编辑态并失焦
    if (key == LogicalKeyboardKey.escape) {
      _focusNode.unfocus();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  KeyEventResult _handleSubmitKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    // 1. 向左键：返回至左侧输入框
    if (key == LogicalKeyboardKey.arrowLeft) {
      _focusNode.requestFocus();
      return KeyEventResult.handled;
    }

    // 2. 向下键：逃逸到下方列表
    if (key == LogicalKeyboardKey.arrowDown) {
      final moved = node.focusInDirection(TraversalDirection.down);
      if (!moved) {
        FocusScope.of(context).nextFocus();
      }
      return KeyEventResult.handled;
    }

    // 3. 向上键：顺畅移动到上方通顶标题栏
    if (key == LogicalKeyboardKey.arrowUp) {
      final moved = node.focusInDirection(TraversalDirection.up);
      if (!moved) {
        FocusScope.of(context).previousFocus();
      }
      return KeyEventResult.handled;
    }

    // 4. 确定键 / Enter / Space：触发提交
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.numpadEnter) {
      _triggerSubmit();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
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
    _focusNode.removeListener(_onFocusChange);
    _submitFocusNode.removeListener(_onFocusChange);
    _focusNode.dispose();
    _submitFocusNode.dispose();
    _onChangeDebounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _handleOnChange(String val, {bool immediate = false}) {
    final onChange = widget.item.extra['onChange']?.toString();
    if (onChange == null || onChange.trim().isEmpty) return;
    final code = onChange.trim();
    final simpleMatch = RegExp(
      r"""^(?:storage0\.)?(?:putMyVar|putVar|setItem)\(\s*['"]([^'"]+)['"]\s*,\s*(input(?:\.trim\(\))?)\s*\);?$""",
    ).firstMatch(code);
    if (simpleMatch != null) {
      final key = simpleMatch.group(1)!;
      final isTrim = simpleMatch.group(2)!.contains('trim');
      final effectiveVal = isTrim ? val.trim() : val;
      HikerIsolateRunner.enqueueVarWrite(key, effectiveVal);
      if (!key.contains('@')) {
        final suffix = '@$key';
        for (final k in HikerStorageBridge.snapshot.keys) {
          if (k.endsWith(suffix)) {
            HikerIsolateRunner.enqueueVarWrite(k, effectiveVal);
          }
        }
      }
      return;
    }
    // 复杂 onChange JS：先同步写入可能包含的简单变量赋值，再通过防抖交由完整沙箱执行
    final fallbackVar = RegExp(
      r"""(?:storage0\.)?(?:putMyVar|putVar|setItem)\(\s*['"]([^'"]+)['"]\s*,\s*(input(?:\.trim\(\))?)""",
    ).firstMatch(code);
    if (fallbackVar != null) {
      final key = fallbackVar.group(1)!;
      final isTrim = fallbackVar.group(2)!.contains('trim');
      final effectiveVal = isTrim ? val.trim() : val;
      HikerIsolateRunner.enqueueVarWrite(key, effectiveVal);
      if (!key.contains('@')) {
        final suffix = '@$key';
        for (final k in HikerStorageBridge.snapshot.keys) {
          if (k.endsWith(suffix)) {
            HikerIsolateRunner.enqueueVarWrite(k, effectiveVal);
          }
        }
      }
    }
    _onChangeDebounce?.cancel();
    void dispatchJs() {
      if (!mounted) return;
      final normalized = code.startsWith('js:') || code.startsWith('.js:')
          ? '#noLoading#@lazyRule=$code'
          : '#noLoading#@lazyRule=.js:$code';
      widget.onSubmit(widget.item.copyWith(url: normalized, input: val));
    }
    if (immediate) {
      dispatchJs();
    } else {
      _onChangeDebounce = Timer(const Duration(milliseconds: 260), dispatchJs);
    }
  }

  void _triggerSubmit() {
    final query = _controller.text.trim();
    _onChangeDebounce?.cancel();
    _handleOnChange(query, immediate: false);
    final updatedItem = widget.item.copyWith(input: query);
    widget.onSubmit(updatedItem);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isTv = DeviceProfile.isTv(context);

    final onChangeStr = widget.item.extra['onChange']?.toString() ?? '';
    final bool isCaptcha = onChangeStr.contains('cap') ||
        onChangeStr.contains('code') ||
        onChangeStr.contains('verify') ||
        widget.item.extra['titleVisible'] == false ||
        (widget.item.desc != null && (widget.item.desc!.contains('验证') || widget.item.desc!.contains('盾')));

    final bool isExplicitSearch = widget.item.title == '搜索' || (widget.item.desc?.contains('搜') == true);
    final String defaultHint = isCaptcha
        ? '请输入验证码...'
        : (isExplicitSearch ? '输入关键词搜索全网资源...' : '请输入内容...');
    final hintText = widget.item.desc?.isNotEmpty == true
        ? widget.item.desc!
        : (widget.item.title.isNotEmpty && widget.item.title != '搜索'
            ? widget.item.title
            : defaultHint);

    final String actionText = widget.item.title.isNotEmpty && widget.item.title != '搜索'
        ? widget.item.title
        : (isCaptcha ? '提交' : (isExplicitSearch ? '搜索' : '确认'));

    final IconData inputIcon = isCaptcha
        ? Icons.verified_user_rounded
        : (isExplicitSearch ? Icons.search_rounded : Icons.edit_note_rounded);

    final bool isFocused = _focusNode.hasFocus;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
      decoration: BoxDecoration(
        color: isDark
            ? theme.colorScheme.surfaceVariant.withOpacity(0.35)
            : (isCaptcha
                ? theme.colorScheme.primaryContainer.withOpacity(0.18)
                : theme.colorScheme.surfaceVariant.withOpacity(0.4)),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isFocused
              ? theme.colorScheme.primary
              : theme.colorScheme.primary.withOpacity(isCaptcha ? 0.45 : 0.25),
          width: isFocused ? 2.0 : 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: isFocused
                ? theme.colorScheme.primary.withOpacity(0.35)
                : theme.colorScheme.primary.withOpacity(0.06),
            blurRadius: isFocused ? 12 : 10,
            spreadRadius: isFocused ? 1.0 : 0.0,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        children: [
          const SizedBox(width: 14),
          Icon(
            inputIcon,
            size: 22,
            color: theme.colorScheme.primary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              textInputAction: TextInputAction.done,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
              decoration: InputDecoration(
                hintText: hintText,
                hintStyle: TextStyle(
                  color: theme.hintColor.withOpacity(0.6),
                  fontSize: 13.5,
                ),
                filled: false,
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(vertical: 12),
              ),
              onChanged: (val) {
                _handleOnChange(val);
                setState(() {});
              },
              onSubmitted: (_) => _triggerSubmit(),
            ),
          ),
          if (_controller.text.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.clear_rounded, size: 18),
              onPressed: () {
                _onChangeDebounce?.cancel();
                setState(() {
                  _controller.clear();
                });
                _handleOnChange('', immediate: true);
              },
              tooltip: '清空',
              splashRadius: 18,
            ),
          if (widget.item.extra['titleVisible'] != false &&
              widget.item.extra['title_visible'] != false)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: TvFocusable(
                focusNode: _submitFocusNode,
                onTap: _triggerSubmit,
                borderRadius: BorderRadius.circular(12),
                scaleMultiplier: isTv ? 1.08 : 1.02,
                showFocusBorder: isTv,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    actionText,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onPrimary,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 横向平滑滚动分类/线路胶囊栏：
/// 1. 自动转换鼠标垂直滚轮事件为横向位移，彻底解决 Windows/桌面端鼠标滚轮无法横向滚动的问题；
/// 2. 注入全局/局部鼠标拖拽行为 (PointerDeviceKind.mouse)；
/// 3. 注入 CJK 字体 Fallback，杜绝 Windows 缺失字体导致带圈数字 (①②③) 和特殊圆点变问号或乱码。
class _ScrollButtonGroupWidget extends StatefulWidget {
  final List<RuleItem> group;
  final void Function(RuleItem item) onItemTap;

  const _ScrollButtonGroupWidget({
    required this.group,
    required this.onItemTap,
  });

  @override
  State<_ScrollButtonGroupWidget> createState() => _ScrollButtonGroupWidgetState();
}

class _ScrollButtonGroupWidgetState extends State<_ScrollButtonGroupWidget> {
  late final ScrollController _controller;

  @override
  void initState() {
    super.initState();
    _controller = ScrollController();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 4),
      height: 40,
      child: Listener(
        onPointerSignal: (pointerSignal) {
          if (pointerSignal is PointerScrollEvent && pointerSignal.scrollDelta.dy != 0) {
            if (_controller.hasClients) {
              final target = (_controller.offset + pointerSignal.scrollDelta.dy)
                  .clamp(0.0, _controller.position.maxScrollExtent);
              _controller.jumpTo(target);
            }
          }
        },
        child: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(
            dragDevices: {
              ui.PointerDeviceKind.touch,
              ui.PointerDeviceKind.mouse,
              ui.PointerDeviceKind.trackpad,
              ui.PointerDeviceKind.stylus,
            },
          ),
          child: ListView.separated(
            controller: _controller,
            scrollDirection: Axis.horizontal,
            physics: const BouncingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 4),
            itemCount: widget.group.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (ctx, idx) {
              final it = widget.group[idx];
              final rawTitle = HikerRichText.getPlainText(it.title).trim();
              final bool hasOriginalCheck = it.title.contains('✓') || it.title.contains('✔');
              final bool isTagOnly = (rawTitle == '线路' || rawTitle == '选集') &&
                  (it.url == null || it.url == 'hiker://empty');

              final customBg = HikerRichText.parseColor(
                (it.extra['backgroundColor'] ?? it.extra['bgColor'])?.toString(),
              );
              final customTextColor = HikerRichText.parseColor(
                (it.extra['textColor'] ?? it.extra['color'])?.toString(),
              );

              final int? bgArgb = customBg?.value;
              final bool isGreenActive = bgArgb != null &&
                  (bgArgb == 0xFF4CAF50 ||
                      bgArgb == 0xFF22D59C ||
                      bgArgb == 0xFF00C853 ||
                      bgArgb == 0xFF43A047 ||
                      (customBg!.green > 140 && customBg.red < 110 && customBg.blue < 130));

              final bool isSelected = !isTagOnly &&
                  (it.extra['isSelected'] == true ||
                      hasOriginalCheck ||
                      isGreenActive ||
                      (customBg == null && HikerRichText.isHighlighted(it.title)));

              final Color btnBgColor;
              final Color borderColor;
              final Color textColor;
              List<BoxShadow>? shadows;

              if (isTagOnly) {
                btnBgColor = theme.colorScheme.primary.withOpacity(isDark ? 0.20 : 0.10);
                borderColor = theme.colorScheme.primary.withOpacity(isDark ? 0.40 : 0.25);
                textColor = theme.colorScheme.primary;
              } else if (isSelected) {
                btnBgColor = (customBg != null && bgArgb != 0xFFE91E63)
                    ? customBg
                    : theme.colorScheme.primary;
                borderColor = btnBgColor;
                textColor = customTextColor ??
                    ColTypeResolver._getContrastingTextColor(
                      backgroundColor: btnBgColor,
                      isDark: isDark,
                      preferredDarkText: const Color(0xFF0F172A),
                      preferredLightText: Colors.white,
                    );
                shadows = [
                  BoxShadow(
                    color: btnBgColor.withOpacity(isDark ? 0.40 : 0.28),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ];
              } else {
                final bool isCustomBgTooLight =
                    customBg != null && customBg.computeLuminance() > 0.85;

                if (customBg != null && !isCustomBgTooLight) {
                  btnBgColor = customBg.withOpacity(isDark ? 0.22 : 0.12);
                  borderColor = customBg.withOpacity(isDark ? 0.45 : 0.35);
                  textColor = customTextColor ??
                      (isDark
                          ? Colors.white.withOpacity(0.9)
                          : (customBg.computeLuminance() < 0.4
                              ? customBg
                              : const Color(0xFF334155)));
                } else {
                  btnBgColor = isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFF1F5F9);
                  borderColor = isDark
                      ? const Color(0xFF334155)
                      : const Color(0xFFE2E8F0);
                  textColor = customTextColor ??
                      (isDark
                          ? const Color(0xFFCBD5E1)
                          : const Color(0xFF334155));
                }
              }

              final bool isSortBtn = rawTitle.contains('正序') || rawTitle.contains('倒序');

              return TvFocusable(
                onTap: isTagOnly ? () {} : () => widget.onItemTap(it),
                borderRadius: BorderRadius.circular(20),
                scaleMultiplier: isTagOnly ? 1.0 : 1.05,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: btnBgColor,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: borderColor,
                      width: isSelected ? 1.5 : 0.8,
                    ),
                    boxShadow: shadows,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (isTagOnly) ...[
                        Icon(
                          rawTitle == '线路'
                              ? Icons.alt_route_rounded
                              : Icons.view_list_rounded,
                          size: 14,
                          color: textColor,
                        ),
                        const SizedBox(width: 4),
                      ] else if (isSortBtn) ...[
                        Icon(
                          Icons.sort_rounded,
                          size: 14,
                          color: textColor,
                        ),
                        const SizedBox(width: 4),
                      ] else if (hasOriginalCheck) ...[
                        Icon(
                          Icons.check_rounded,
                          size: 14,
                          color: textColor,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        rawTitle.replaceAll(RegExp(r'^[✓✔]\s*'), ''),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: (isSelected || isTagOnly)
                              ? FontWeight.bold
                              : FontWeight.w500,
                          color: textColor,
                          fontFamilyFallback: const [
                            'Microsoft YaHei',
                            'PingFang SC',
                            'Segoe UI Symbol',
                            'Segoe UI Emoji',
                            'Noto Sans CJK SC',
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
