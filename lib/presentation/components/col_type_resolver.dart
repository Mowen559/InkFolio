import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import 'hiker_banner_carousel.dart';
import 'hiker_hero_banner_card.dart';
import 'hiker_rich_text.dart';
import 'tv_focus_memory.dart';
import 'col_types/action_button_group.dart';
import 'col_types/hero_poster_banner_tile.dart';
import 'col_types/icon_card_tile.dart';
import 'col_types/interactive_input_tile.dart';
import 'col_types/media_webview_tile.dart';
import 'col_types/movie_banner_tile.dart';
import 'col_types/movie_card_tile.dart';
import 'col_types/pic_card_tile.dart';
import 'col_types/rich_text_code_tile.dart';
import 'col_types/text_layout_tile.dart';

/// 动态 60 栅格条目组件解析与流体聚合排版构建器 (ColTypeResolver)
class ColTypeResolver {
  /// 统一高精度栅格总列数 (60 * 42 = 2520，完美整除 2~10/12/15/20/30/60 列)
  static const int gridCrossAxisCount = 2520;

  static int _pickCols(double w, List<(double, int)> thresholds, int fallback) {
    for (final (minWidth, cols) in thresholds) {
      if (w >= minWidth) return cols;
    }
    return fallback;
  }

  static final RegExp _shortEpisodePattern = RegExp(
    r'^\d+$|^第\s*\d+\s*[集话期]$|^EP\s*\d+$|^[A-Za-z]?\d+[\s\-]*$',
    caseSensitive: false,
  );

  /// 响应式栅格列宽计算（在移动端窄屏对较长文本的 text_4/text_5 线路按钮自动收窄列数，防挤压点不到）
  static int resolveResponsiveSpan(
    ArticleColType colType,
    double? availableWidth, {
    String? title,
  }) {
    const int scale = 42;
    final baseSpan = colType.spanCount;
    if (baseSpan >= 60) return gridCrossAxisCount;
    if (availableWidth == null || availableWidth < 600) {
      if (availableWidth != null &&
          availableWidth < 480 &&
          (colType == ArticleColType.text4 || colType == ArticleColType.text5)) {
        final plain = HikerRichText.getPlainText(title ?? '').trim();
        final isShortEpisode = plain.length <= 4 || _shortEpisodePattern.hasMatch(plain);
        if (!isShortEpisode) {
          if (availableWidth < 390 && plain.length >= 9) {
            return gridCrossAxisCount ~/ 2;
          }
          return gridCrossAxisCount ~/ 3;
        }
      }
      return baseSpan * scale;
    }

    if (baseSpan == 20) {
      final isFixedIconGrid = colType == ArticleColType.icon3Small ||
          colType == ArticleColType.icon3RoundFill ||
          colType == ArticleColType.icon3Fill;
      if (isFixedIconGrid) return gridCrossAxisCount ~/ 3;
      return gridCrossAxisCount ~/ _pickCols(availableWidth, [(1300, 8), (1000, 6), (700, 5), (480, 4)], 3);
    }
    if (baseSpan == 30) {
      final isFixedIconGrid =
          colType == ArticleColType.icon2 || colType == ArticleColType.icon2Round;
      if (isFixedIconGrid) return gridCrossAxisCount ~/ 2;
      return gridCrossAxisCount ~/ _pickCols(availableWidth, [(1200, 6), (900, 5), (650, 4), (450, 3)], 2);
    }
    if (baseSpan == 15) {
      final isFixedIconGrid = colType == ArticleColType.icon4 ||
          colType == ArticleColType.icon4Card ||
          colType == ArticleColType.icon4Small ||
          colType == ArticleColType.icon4Round ||
          colType == ArticleColType.icon4RoundSmall;
      if (isFixedIconGrid) return gridCrossAxisCount ~/ 4;
      return gridCrossAxisCount ~/ _pickCols(availableWidth, [(1200, 10), (900, 8), (650, 6), (480, 5)], 4);
    }
    if (baseSpan == 12) {
      final isFixedIconGrid =
          colType == ArticleColType.icon5 || colType == ArticleColType.icon5NoCrop;
      if (isFixedIconGrid) return gridCrossAxisCount ~/ 5;
      return gridCrossAxisCount ~/ _pickCols(availableWidth, [(1400, 10), (1050, 8), (750, 6)], 5);
    }
    return baseSpan * scale;
  }

  static bool _isBlankType(ArticleColType t) =>
      t == ArticleColType.blankBlock ||
      t == ArticleColType.lineBlank ||
      t == ArticleColType.bigBlankBlock ||
      t == ArticleColType.bigBigBlankBlock;

  /// 原生组件工坊条目（浮动分类/轮播等）：即使 col_type 是占位空白块也必须进入渲染
  static bool _hasNativeWorkshopSpec(RuleItem item) =>
      item.extra['nativeView'] is Map || item.extra['nativeCarousel'] is Map;

  static bool _isSingleBannerType(ArticleColType t) =>
      t == ArticleColType.pic1 ||
      t == ArticleColType.pic1Full ||
      t == ArticleColType.pic1Card ||
      t == ArticleColType.cardPic1 ||
      t == ArticleColType.bannerCarousel;

  static bool isPosterGridType(ArticleColType t) =>
      t == ArticleColType.movie3 ||
      t == ArticleColType.movie2 ||
      t == ArticleColType.movie3Marquee ||
      t == ArticleColType.pic3 ||
      t == ArticleColType.pic2 ||
      t == ArticleColType.pic3Square;

  /// 为连续同区间的海报网格条目分配共享组键，确保同组卡片使用统一的多数派宽高比
  static List<String?> resolveCoverGroupKeys(List<RuleItem> items) {
    final keys = List<String?>.filled(items.length, null);
    String? currentGroupKey;

    for (int i = 0; i < items.length; i++) {
      final item = items[i];
      if (isPosterGridType(item.colType)) {
        currentGroupKey ??=
            '${item.colType.name}|${item.title}|${item.img ?? ''}|$i';
        keys[i] = currentGroupKey;
      } else if (!_isBlankType(item.colType)) {
        currentGroupKey = null;
      }
    }
    return keys;
  }

  /// 将扁平 RuleItem 列表智能转换为流体聚类排版的 StaggeredGridTile 集合
  static List<Widget> buildFlowTiles({
    required BuildContext context,
    required List<RuleItem> items,
    required void Function(RuleItem item) onItemTap,
    Function(String streamUrl)? onPlayMedia,
    void Function(RuleItem item)? onLongPress,
    double? availableWidth,
    String? activePlaybackUrl,
  }) {
    final tiles = <Widget>[];
    final scrollButtonBuffer = <RuleItem>[];
    final flexButtonBuffer = <RuleItem>[];
    final coverGroupKeys = resolveCoverGroupKeys(items);

    void flushBuffer(
      List<RuleItem> buffer,
      Widget Function(BuildContext, List<RuleItem>, void Function(RuleItem)) builder,
    ) {
      if (buffer.isEmpty) return;
      final group = List<RuleItem>.from(buffer);
      buffer.clear();
      tiles.add(
        StaggeredGridTile.fit(
          crossAxisCellCount: gridCrossAxisCount,
          child: RepaintBoundary(child: builder(context, group, onItemTap)),
        ),
      );
    }

    int i = 0;
    while (i < items.length) {
      final item = items[i];
      if (item.colType == ArticleColType.scrollButton) {
        flushBuffer(
          flexButtonBuffer,
          (ctx, grp, tap) => ActionButtonGroup.buildFlexButtonGroup(ctx, grp, tap, activePlaybackUrl: activePlaybackUrl),
        );
        scrollButtonBuffer.add(item);
        i++;
        continue;
      }
      if (item.colType == ArticleColType.flexButton) {
        flushBuffer(scrollButtonBuffer, ActionButtonGroup.buildScrollButtonGroup);
        flexButtonBuffer.add(item);
        i++;
        continue;
      }

      flushBuffer(scrollButtonBuffer, ActionButtonGroup.buildScrollButtonGroup);
      flushBuffer(
        flexButtonBuffer,
        (ctx, grp, tap) => ActionButtonGroup.buildFlexButtonGroup(ctx, grp, tap, activePlaybackUrl: activePlaybackUrl),
      );

      if (_isBlankType(item.colType) && !_hasNativeWorkshopSpec(item)) {
        int nextIdx = i + 1;
        while (nextIdx < items.length &&
            _isBlankType(items[nextIdx].colType) &&
            !_hasNativeWorkshopSpec(items[nextIdx])) {
          nextIdx++;
        }
        i = nextIdx;
        continue;
      }

      if (_isSingleBannerType(item.colType) && (item.img?.isNotEmpty ?? false)) {
        int j = i + 1;
        final bannerGroup = <RuleItem>[item];
        while (j < items.length && j < i + 8) {
          final next = items[j];
          if (_isSingleBannerType(next.colType) && (next.img?.isNotEmpty ?? false)) {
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
          crossAxisCellCount: resolveResponsiveSpan(item.colType, availableWidth, title: item.title),
          child: RepaintBoundary(
            child: buildItemWidget(
              context: context,
              item: item,
              onTap: () => onItemTap(item),
              onPlayMedia: onPlayMedia,
              onItemTapWithParam: onItemTap,
              onLongPress: onLongPress,
              activePlaybackUrl: activePlaybackUrl,
              coverGroupKey: coverGroupKeys[i],
            ),
          ),
        ),
      );
      i++;
    }

    flushBuffer(scrollButtonBuffer, ActionButtonGroup.buildScrollButtonGroup);
    flushBuffer(
      flexButtonBuffer,
      (ctx, grp, tap) => ActionButtonGroup.buildFlexButtonGroup(ctx, grp, tap, activePlaybackUrl: activePlaybackUrl),
    );
    return tiles;
  }

  /// 解析海阔视界内嵌网页 (x5_webview_single) 的动态自适应高度
  static double resolveWebviewItemHeight(BuildContext context, RuleItem item) =>
      MediaWebviewTile.resolveWebviewItemHeight(context, item);

  @visibleForTesting
  static RuleItem? extractPosterItemFromWebUrl(RuleItem original, String rawUrl) =>
      HeroPosterBannerTile.extractPosterItemFromWebUrl(original, rawUrl);

  /// 单项组件构建入口：委派至对应模块化渲染器
  static Widget buildItemWidget({
    required BuildContext context, required RuleItem item, required VoidCallback onTap,
    Function(String streamUrl)? onPlayMedia, void Function(RuleItem item)? onItemTapWithParam,
    void Function(RuleItem item)? onLongPress, String? activePlaybackUrl, String? coverGroupKey,
  }) => TvFocusItem(key: ValueKey(TvFocusMemoryScope.itemId(item)), id: TvFocusMemoryScope.itemId(item),
    child: _buildItemWidget(context: context, item: item, onTap: onTap, onPlayMedia: onPlayMedia,
      onItemTapWithParam: onItemTapWithParam, onLongPress: onLongPress,
      activePlaybackUrl: activePlaybackUrl, coverGroupKey: coverGroupKey));

  static Widget _buildItemWidget({
    required BuildContext context,
    required RuleItem item,
    required VoidCallback onTap,
    Function(String streamUrl)? onPlayMedia,
    void Function(RuleItem item)? onItemTapWithParam,
    void Function(RuleItem item)? onLongPress,
    String? activePlaybackUrl,
    String? coverGroupKey,
  }) {
    switch (item.colType) {
      case ArticleColType.movie3:
      case ArticleColType.movie2:
      case ArticleColType.movie3Marquee:
      case ArticleColType.pic3:
      case ArticleColType.pic2:
      case ArticleColType.pic3Square:
        return MovieCardTile.buildMovieCard(
          context,
          item,
          onTap,
          onLongPress,
          coverGroupKey,
        );
      case ArticleColType.bannerCarousel:
        return HikerBannerCarousel(
          item: item,
          onItemClick: onItemTapWithParam ?? (it) => onTap(),
          onPlayMedia: onPlayMedia,
        );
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
      case ArticleColType.pic1Full:
        return PicCardTile.buildPic1Full(context, item, onTap, onLongPress: onLongPress, isCenter: false);
      case ArticleColType.pic1Center:
        return PicCardTile.buildPic1Full(context, item, onTap, onLongPress: onLongPress, isCenter: true);
      case ArticleColType.pic2Card:
      case ArticleColType.cardPic2:
      case ArticleColType.cardPic22:
      case ArticleColType.cardPic22Left:
        return PicCardTile.buildCardPic2(context, item, onTap, onLongPress);
      case ArticleColType.cardPic3:
      case ArticleColType.cardPic3Center:
        return PicCardTile.buildCardPic3(context, item, onTap, onLongPress);
      case ArticleColType.movie1VerticalPic:
      case ArticleColType.movie1VerticalPicBlur:
      case ArticleColType.movie1LeftPic:
      case ArticleColType.icon1LeftPic:
        return MovieBannerTile.buildMovieBannerCard(context, item, onTap, onLongPress);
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
        return IconCardTile.buildIconCard(context, item, onTap, onLongPress);
      case ArticleColType.icon1Search:
        return IconCardTile.buildIconSearchCard(context, item, onTap);
      case ArticleColType.avatar:
      case ArticleColType.textIcon:
        return IconCardTile.buildAvatarCard(context, item, onTap, onLongPress);
      case ArticleColType.textCenter1:
        return TextLayoutTile.buildTextCenter(
          context,
          item,
          onTap,
          onItemTapWithParam: onItemTapWithParam ?? (it) => onTap(),
        );
      case ArticleColType.scrollButton:
      case ArticleColType.flexButton:
        return ActionButtonGroup.buildSingleActionButton(context, item, onTap);
      case ArticleColType.input:
        return InteractiveInputTile.buildItem(
          context: context,
          item: item,
          onSubmit: onItemTapWithParam ?? (it) => onTap(),
        );
      case ArticleColType.text1:
      case ArticleColType.text2:
      case ArticleColType.text3:
      case ArticleColType.text4:
      case ArticleColType.text5:
        return TextLayoutTile.buildTextItem(context, item, onTap, onLongPress, activePlaybackUrl);
      case ArticleColType.richText:
        return RichTextCodeTile.buildRichTextItem(context, item, onTap, onItemTapWithParam);
      case ArticleColType.longText:
        return RichTextCodeTile.isSourceCodeContent(item.title)
            ? RichTextCodeTile.buildLongTextCodeItem(context, item, onTap)
            : RichTextCodeTile.buildRichTextItem(context, item, onTap, onItemTapWithParam);
      case ArticleColType.line:
        return TextLayoutTile.buildLineItem(context);
      case ArticleColType.lineBlank:
        return TextLayoutTile.buildBlankItem();
      case ArticleColType.blankBlock:
        return TextLayoutTile.buildBlankBlock(
          context,
          item,
          onTap,
          onItemTapWithParam: onItemTapWithParam ?? (it) => onTap(),
        );
      case ArticleColType.bigBlankBlock:
        return const SizedBox(height: 4);
      case ArticleColType.bigBigBlankBlock:
        return const SizedBox(height: 8);
      case ArticleColType.header:
      case ArticleColType.footer:
        return TextLayoutTile.buildHeaderFooter(context, item, onTap);
      case ArticleColType.x5WebviewSingle:
        return MediaWebviewTile.buildEmbeddedWebviewItem(
          context,
          item,
          onPlayMedia,
          onItemTap: onItemTapWithParam ?? (it) => onTap(),
        );
      case ArticleColType.video:
        return MediaWebviewTile.buildMediaBannerPlaceholder(context, item, onTap);
    }
  }
}
