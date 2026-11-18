import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/col_type.dart';
import 'hiker_banner_carousel.dart';
import 'hiker_hero_banner_card.dart';
import 'col_types/action_button_group.dart';
import 'col_types/interactive_input_tile.dart';
import 'col_types/movie_card_tile.dart';
import 'col_types/pic_card_tile.dart';
import 'col_types/icon_card_tile.dart';
import 'col_types/text_layout_tile.dart';
import 'col_types/media_webview_tile.dart';

/// 动态 60 栅格条目组件解析与流体聚合排版构建器 (ColTypeResolver)
///
/// 核心突破：
/// 1. 流体聚类 (Flow Grouping)：自动将连续的 `scroll_button` 聚合为单行水平滑动胶囊栏，绝不逐行切碎；
/// 2. 弹性流式 (Flex Wrap)：自动将连续的 `flex_button` 聚合为自适应宽度的 Wrap 按钮流，杜绝文字截断；
/// 3. 真实交互输入框 (Interactive Input)：提供真实可编辑的搜索输入框，支持回车/点击触发动态搜索闭包；
/// 4. 架构解耦：委派各卡片类型组件专职渲染，保持 Facade 门面纯净。
class ColTypeResolver {
  /// 统一高精度栅格总列数 (60 * 42 = 2520，完美整除 2~10/12/15/20/30/60 列)
  static const int gridCrossAxisCount = 2520;

  /// 根据容器宽度自适应调整高精度栅格跨度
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
      if (availableWidth >= 1300) return gridCrossAxisCount ~/ 8;
      if (availableWidth >= 1000) return gridCrossAxisCount ~/ 6;
      if (availableWidth >= 700) return gridCrossAxisCount ~/ 5;
      if (availableWidth >= 480) return gridCrossAxisCount ~/ 4;
      return gridCrossAxisCount ~/ 3;
    }
    if (baseSpan == 30) {
      if (availableWidth >= 1200) return gridCrossAxisCount ~/ 6;
      if (availableWidth >= 900) return gridCrossAxisCount ~/ 5;
      if (availableWidth >= 650) return gridCrossAxisCount ~/ 4;
      if (availableWidth >= 450) return gridCrossAxisCount ~/ 3;
      return gridCrossAxisCount ~/ 2;
    }
    if (baseSpan == 15) {
      if (availableWidth >= 1200) return gridCrossAxisCount ~/ 10;
      if (availableWidth >= 900) return gridCrossAxisCount ~/ 8;
      if (availableWidth >= 650) return gridCrossAxisCount ~/ 6;
      if (availableWidth >= 480) return gridCrossAxisCount ~/ 5;
      return gridCrossAxisCount ~/ 4;
    }
    if (baseSpan == 12) {
      if (availableWidth >= 1400) return gridCrossAxisCount ~/ 10;
      if (availableWidth >= 1050) return gridCrossAxisCount ~/ 8;
      if (availableWidth >= 750) return gridCrossAxisCount ~/ 6;
      return gridCrossAxisCount ~/ 5;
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
    String? ruleTitle,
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
            child: ActionButtonGroup.buildScrollButtonGroup(context, group, onItemTap),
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
            child: ActionButtonGroup.buildFlexButtonGroup(context, group, onItemTap),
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

      flushScrollButtons();
      flushFlexButtons();

      // 智能连续推荐海报聚合 (Smart Multi-Poster Carousel Fusion)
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
              child: HikerBannerCarousel(
                item: bannerGroup.first,
                customSlides: bannerGroup,
                onItemClick: onItemTap,
                onPlayMedia: onPlayMedia,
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
          child: buildItemWidget(
            context: context,
            item: item,
            onTap: () => onItemTap(item),
            onPlayMedia: onPlayMedia,
            onItemTapWithParam: onItemTap,
            onLongPress: onLongPress,
            ruleTitle: ruleTitle,
          ),
        ),
      );
      i++;
    }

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
    String? ruleTitle,
  }) {
    switch (item.colType) {
      case ArticleColType.movie3:
      case ArticleColType.movie2:
      case ArticleColType.movie3Marquee:
      case ArticleColType.pic3:
      case ArticleColType.pic2:
      case ArticleColType.pic3Square:
        return MovieCardTile.buildMovieCard(context, item, onTap, onLongPress);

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
        return MovieCardTile.buildMovieBannerCard(context, item, onTap, onLongPress);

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
        return TextLayoutTile.buildTextCenter(context, item, onTap);

      case ArticleColType.scrollButton:
      case ArticleColType.flexButton:
        return ActionButtonGroup.buildSingleActionButton(context, item, onTap);

      case ArticleColType.input:
        return InteractiveInputTile.buildItem(
          context: context,
          item: item,
          onSubmit: onItemTapWithParam ?? (it) => onTap(),
          ruleTitle: ruleTitle,
        );

      case ArticleColType.text1:
      case ArticleColType.text2:
      case ArticleColType.text3:
      case ArticleColType.text4:
      case ArticleColType.text5:
        return TextLayoutTile.buildTextItem(context, item, onTap, onLongPress);

      case ArticleColType.richText:
        return TextLayoutTile.buildRichTextItem(context, item, onTap, onItemTapWithParam);

      case ArticleColType.longText:
        if (TextLayoutTile.isSourceCodeContent(item.title)) {
          return TextLayoutTile.buildLongTextCodeItem(context, item, onTap);
        }
        return TextLayoutTile.buildRichTextItem(context, item, onTap, onItemTapWithParam);

      case ArticleColType.line:
        return TextLayoutTile.buildLineItem(context);
      case ArticleColType.lineBlank:
      case ArticleColType.blankBlock:
        return TextLayoutTile.buildBlankItem();
      case ArticleColType.bigBlankBlock:
        return const SizedBox(height: 20);
      case ArticleColType.bigBigBlankBlock:
        return const SizedBox(height: 40);

      case ArticleColType.header:
      case ArticleColType.footer:
        return TextLayoutTile.buildHeaderFooter(context, item, onTap);

      case ArticleColType.x5WebviewSingle:
        return MediaWebviewTile.buildEmbeddedWebviewItem(context, item, onPlayMedia);

      case ArticleColType.video:
        return MediaWebviewTile.buildMediaBannerPlaceholder(context, item, onTap);
    }
  }

  /// 外部/测试兼容通道：解析海阔视界内嵌网页的自适应高度
  static double resolveWebviewItemHeight(BuildContext context, RuleItem item) {
    return MediaWebviewTile.resolveWebviewItemHeight(context, item);
  }
}
