import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../core/guide/feature_guide_anchor_registry.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/rule_item.dart';
import 'col_type_resolver.dart';
import 'col_types/action_button_group.dart';
import 'col_types/media_webview_tile.dart';
import 'hiker_banner_carousel.dart';
import 'tv_logical_rows.dart';

sealed class _FlowRowEntry {
  const _FlowRowEntry();
}

final class _FullGroupRow extends _FlowRowEntry {
  final Widget Function(BuildContext context) builder;
  const _FullGroupRow(this.builder);
}

final class _GridCell {
  final RuleItem item;
  final int span;
  final String? coverGroupKey;
  const _GridCell(this.item, this.span, [this.coverGroupKey]);
}

final class _GridCellsRow extends _FlowRowEntry {
  final List<_GridCell> cells;
  final int usedSpan;
  final bool isFullBleed;
  const _GridCellsRow(this.cells, this.usedSpan, {this.isFullBleed = false});
}

/// 大列表（如 250+ 集选集流）按 60 栅格打包行并将可见行懒构建为 SliverList 的虚拟化构建器
class ColTypeSliverBuilder {
  ColTypeSliverBuilder._();

  static const int virtualizeThreshold = 48;

  static bool _isBlankType(ArticleColType t) =>
      t == ArticleColType.blankBlock ||
      t == ArticleColType.lineBlank ||
      t == ArticleColType.bigBlankBlock ||
      t == ArticleColType.bigBigBlankBlock;

  /// 原生组件工坊条目（浮动分类/轮播等）不可按空白块丢弃
  static bool _hasNativeWorkshopSpec(RuleItem item) =>
      item.extra['nativeView'] is Map || item.extra['nativeCarousel'] is Map;

  static bool _isSingleBannerType(ArticleColType t) =>
      t == ArticleColType.pic1 ||
      t == ArticleColType.pic1Full ||
      t == ArticleColType.pic1Card ||
      t == ArticleColType.cardPic1 ||
      t == ArticleColType.bannerCarousel;

  /// 构建虚拟化流式 SliverList（严格对齐 `ColTypeResolver.buildFlowTiles` 的跨距与分组契约）
  static Widget buildSliverList({
    required BuildContext context,
    required List<RuleItem> items,
    required double availableWidth,
    required double mainAxisSpacing,
    required double crossAxisSpacing,
    required void Function(RuleItem item) onItemTap,
    Function(String streamUrl)? onPlayMedia,
    void Function(RuleItem item)? onLongPress,
    String? activePlaybackUrl,
    double rowHorizontalPadding = 0.0,
  }) {
    final rows = _packRows(
      items: items,
      availableWidth: availableWidth,
      onItemTap: onItemTap,
      onPlayMedia: onPlayMedia,
      activePlaybackUrl: activePlaybackUrl,
    );

    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (ctx, index) {
          final row = rows[index];
          final child = switch (row) {
            _FullGroupRow(:final builder) => RepaintBoundary(child: builder(ctx)),
            _GridCellsRow(:final cells, :final usedSpan) => _buildGridRow(
                context: ctx,
                cells: cells,
                usedSpan: usedSpan,
                crossAxisSpacing: crossAxisSpacing,
                onItemTap: onItemTap,
                onPlayMedia: onPlayMedia,
                onLongPress: onLongPress,
                activePlaybackUrl: activePlaybackUrl,
              ),
          };
          final isFullBleed = row is _GridCellsRow && row.isFullBleed;
          final rowBody = FeatureGuideAnchor(
            anchorId: FeatureGuideAnchors.homeFirstItem,
            enabled: index == 0,
            child: TvLogicalRow(index: index, count: rows.length, child: Padding(padding: EdgeInsets.only(bottom: mainAxisSpacing), child: child)),
          );
          if (isFullBleed) {
            return SizedBox(width: double.infinity, child: rowBody);
          }
          return Padding(
            padding: EdgeInsets.symmetric(horizontal: rowHorizontalPadding),
            child: Center(child: SizedBox(width: availableWidth, child: rowBody)),
          );
        },
        childCount: rows.length,
        addRepaintBoundaries: false,
      ),
    );
  }

  static Widget _buildGridRow({
    required BuildContext context,
    required List<_GridCell> cells,
    required int usedSpan,
    required double crossAxisSpacing,
    required void Function(RuleItem item) onItemTap,
    Function(String streamUrl)? onPlayMedia,
    void Function(RuleItem item)? onLongPress,
    String? activePlaybackUrl,
  }) {
    const totalGrid = ColTypeResolver.gridCrossAxisCount;
    if (cells.length == 1 && cells.first.span >= totalGrid) {
      final cell = cells.first;
      return RepaintBoundary(
        child: ColTypeResolver.buildItemWidget(
          context: context,
          item: cell.item,
          onTap: () => onItemTap(cell.item),
          onPlayMedia: onPlayMedia,
          onItemTapWithParam: onItemTap,
          onLongPress: onLongPress,
          activePlaybackUrl: activePlaybackUrl,
          coverGroupKey: cell.coverGroupKey,
        ),
      );
    }

    final children = <Widget>[];
    for (int i = 0; i < cells.length; i++) {
      if (i > 0) children.add(SizedBox(width: crossAxisSpacing));
      final cell = cells[i];
      children.add(
        Expanded(
          flex: cell.span,
          child: RepaintBoundary(
            child: ColTypeResolver.buildItemWidget(
              context: context,
              item: cell.item,
              onTap: () => onItemTap(cell.item),
              onPlayMedia: onPlayMedia,
              onItemTapWithParam: onItemTap,
              onLongPress: onLongPress,
              activePlaybackUrl: activePlaybackUrl,
              coverGroupKey: cell.coverGroupKey,
            ),
          ),
        ),
      );
    }

    var remaining = totalGrid - usedSpan;
    if (remaining > 0 && cells.isNotEmpty) {
      final unitSpan = cells.last.span > 0 ? cells.last.span : totalGrid;
      while (remaining >= unitSpan) {
        children.add(SizedBox(width: crossAxisSpacing));
        children.add(Expanded(flex: unitSpan, child: const SizedBox.shrink()));
        remaining -= unitSpan;
      }
      if (remaining > 0) {
        children.add(Spacer(flex: remaining));
      }
    }

    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: children);
  }

  static List<_FlowRowEntry> _packRows({
    required List<RuleItem> items,
    required double availableWidth,
    required void Function(RuleItem item) onItemTap,
    Function(String streamUrl)? onPlayMedia,
    String? activePlaybackUrl,
  }) {
    final rows = <_FlowRowEntry>[];
    final scrollBuffer = <RuleItem>[];
    final coverGroupKeys = ColTypeResolver.resolveCoverGroupKeys(items);
    final flexBuffer = <RuleItem>[];
    var pendingCells = <_GridCell>[];
    var pendingSpan = 0;

    void flushGridRow() {
      if (pendingCells.isEmpty) return;
      final isFullBleed =
          pendingCells.length == 1 && MediaWebviewTile.isFullBleedWebviewItem(pendingCells.first.item);
      rows.add(_GridCellsRow(pendingCells, pendingSpan, isFullBleed: isFullBleed));
      pendingCells = <_GridCell>[];
      pendingSpan = 0;
    }

    void flushButtonBuffer(
      List<RuleItem> buffer,
      Widget Function(BuildContext, List<RuleItem>, void Function(RuleItem)) builder,
    ) {
      if (buffer.isEmpty) return;
      flushGridRow();
      final group = List<RuleItem>.from(buffer);
      buffer.clear();
      rows.add(_FullGroupRow((ctx) => builder(ctx, group, onItemTap)));
    }

    void flushFlexBuffer() {
      if (flexBuffer.isEmpty) return;
      flushGridRow();
      const chunkSize = 12;
      if (flexBuffer.length <= chunkSize * 2) {
        final group = List<RuleItem>.from(flexBuffer);
        flexBuffer.clear();
        rows.add(_FullGroupRow((ctx) => ActionButtonGroup.buildFlexButtonGroup(ctx, group, onItemTap, activePlaybackUrl: activePlaybackUrl)));
        return;
      }
      for (int start = 0; start < flexBuffer.length; start += chunkSize) {
        final end = math.min(start + chunkSize, flexBuffer.length);
        final chunk = flexBuffer.sublist(start, end);
        rows.add(_FullGroupRow((ctx) => ActionButtonGroup.buildFlexButtonGroup(ctx, chunk, onItemTap, activePlaybackUrl: activePlaybackUrl)));
      }
      flexBuffer.clear();
    }

    int i = 0;
    while (i < items.length) {
      final item = items[i];
      if (item.colType == ArticleColType.scrollButton) {
        flushFlexBuffer();
        scrollBuffer.add(item);
        i++;
        continue;
      }
      if (item.colType == ArticleColType.flexButton) {
        flushButtonBuffer(scrollBuffer, ActionButtonGroup.buildScrollButtonGroup);
        flexBuffer.add(item);
        i++;
        continue;
      }

      flushButtonBuffer(scrollBuffer, ActionButtonGroup.buildScrollButtonGroup);
      flushFlexBuffer();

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
          flushGridRow();
          rows.add(
            _FullGroupRow(
              (_) => HikerBannerCarousel(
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

      final span = ColTypeResolver.resolveResponsiveSpan(
        item.colType,
        availableWidth,
        title: item.title,
      ).clamp(1, ColTypeResolver.gridCrossAxisCount);

      if (pendingCells.isNotEmpty &&
          pendingSpan + span > ColTypeResolver.gridCrossAxisCount) {
        flushGridRow();
      }
      pendingCells.add(_GridCell(item, span, coverGroupKeys[i]));
      pendingSpan += span;
      if (pendingSpan >= ColTypeResolver.gridCrossAxisCount) {
        flushGridRow();
      }
      i++;
    }

    flushButtonBuffer(scrollBuffer, ActionButtonGroup.buildScrollButtonGroup);
    flushFlexBuffer();
    flushGridRow();
    return rows;
  }

  /// 构建首页门户滚动视图（超阈值且无沉浸横幅时自动走 Sliver 懒加载，否则复用 StaggeredGrid）
  static Key? _scopedScrollKey(Key? scrollKey, String suffix) {
    if (scrollKey is PageStorageKey) {
      return ValueKey<String>('${scrollKey.value}__$suffix');
    }
    return scrollKey;
  }

  static Widget buildPortalScrollView({
    Key? scrollKey,
    ScrollController? controller,
    required double horizontalPadding,
    required double verticalPadding,
    required double maxWidth,
    required double mainAxisSpacing,
    required double crossAxisSpacing,
    required List<RuleItem> items,
    required void Function(RuleItem item) onItemTap,
    Function(String streamUrl)? onPlayMedia,
    void Function(RuleItem item)? onLongPress,
    String? activePlaybackUrl,
    Widget? header,
    Widget? footer,
    Widget? immersiveHero,
  }) {
    return Builder(
      builder: (ctx) {
        final bottomPadding = verticalPadding + MediaQuery.paddingOf(ctx).bottom + 24.0;
        final hasFullBleedWebview = items.any(MediaWebviewTile.isFullBleedWebviewItem);
        if (immersiveHero == null && items.length > virtualizeThreshold) {
          return LayoutBuilder(
            builder: (innerCtx, constraints) {
              final contentWidth = math.max(0.0, math.min(constraints.maxWidth - horizontalPadding * 2, maxWidth));
              return TvLogicalRows(child: CustomScrollView(
                key: _scopedScrollKey(scrollKey, 'sliver'),
                controller: controller,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  if (header != null)
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(horizontalPadding, verticalPadding, horizontalPadding, 0),
                      sliver: SliverToBoxAdapter(child: Center(child: SizedBox(width: contentWidth, child: header))),
                    ),
                  SliverPadding(
                    padding: EdgeInsets.fromLTRB(
                      hasFullBleedWebview ? 0.0 : horizontalPadding,
                      header == null ? verticalPadding : 0.0,
                      hasFullBleedWebview ? 0.0 : horizontalPadding,
                      bottomPadding,
                    ),
                    sliver: buildSliverList(
                      context: innerCtx,
                      items: items,
                      availableWidth: contentWidth,
                      mainAxisSpacing: mainAxisSpacing,
                      crossAxisSpacing: crossAxisSpacing,
                      onItemTap: onItemTap,
                      onPlayMedia: onPlayMedia,
                      onLongPress: onLongPress,
                      activePlaybackUrl: activePlaybackUrl,
                      rowHorizontalPadding: hasFullBleedWebview ? horizontalPadding : 0.0,
                    ),
                  ),
                  if (footer != null) SliverToBoxAdapter(child: footer),
                ],
              ));
            },
          );
        }
        final isDominantWebview = MediaWebviewTile.hasDominantFullViewportWebview(items);
        return LayoutBuilder(
          builder: (flowCtx, box) {
            final boundedH = box.hasBoundedHeight ? box.maxHeight : null;
            final padBottom = isDominantWebview && immersiveHero == null ? 0.0 : bottomPadding;
            return SingleChildScrollView(
              key: _scopedScrollKey(scrollKey, 'single'),
              controller: controller,
              physics: const AlwaysScrollableScrollPhysics(),
              padding: EdgeInsets.only(top: immersiveHero != null ? 0.0 : (isDominantWebview ? 0.0 : verticalPadding), bottom: padBottom),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (immersiveHero != null) immersiveHero,
                  if (header != null)
                    Padding(
                      padding: EdgeInsets.fromLTRB(horizontalPadding, immersiveHero != null ? 8.0 : 0.0, horizontalPadding, mainAxisSpacing),
                      child: Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: header)),
                    ),
                  ..._buildFlowSegments(
                    context: flowCtx, items: items, horizontalPadding: horizontalPadding,
                    topGapAfterHero: immersiveHero != null && header == null ? 8.0 : 0.0,
                    maxWidth: maxWidth, mainAxisSpacing: mainAxisSpacing, crossAxisSpacing: crossAxisSpacing,
                    onItemTap: onItemTap, onPlayMedia: onPlayMedia, onLongPress: onLongPress,
                    activePlaybackUrl: activePlaybackUrl,
                    fullBleedDesktop: isDominantWebview, fullViewportHeight: isDominantWebview ? boundedH : null,
                  ),
                  if (footer != null)
                    Padding(
                      padding: EdgeInsets.symmetric(horizontal: horizontalPadding),
                      child: Center(child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: footer)),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  static List<Widget> _buildFlowSegments({
    required BuildContext context,
    required List<RuleItem> items,
    required double horizontalPadding,
    required double topGapAfterHero,
    required double maxWidth,
    required double mainAxisSpacing,
    required double crossAxisSpacing,
    required void Function(RuleItem item) onItemTap,
    Function(String streamUrl)? onPlayMedia,
    void Function(RuleItem item)? onLongPress,
    String? activePlaybackUrl,
    bool fullBleedDesktop = false,
    double? fullViewportHeight,
  }) {
    final widgets = <Widget>[];
    final buffer = <RuleItem>[];
    bool isFirstSegment = true;

    void flushGrid() {
      if (buffer.isEmpty) return;
      final segment = List<RuleItem>.from(buffer);
      buffer.clear();
      if (!isFirstSegment) widgets.add(SizedBox(height: mainAxisSpacing));
      widgets.add(FeatureGuideAnchor(
        anchorId: FeatureGuideAnchors.homeFirstItem,
        enabled: isFirstSegment,
        child: Padding(
          padding: EdgeInsets.only(
            left: horizontalPadding,
            right: horizontalPadding,
            top: isFirstSegment ? topGapAfterHero : 0.0,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth),
              child: LayoutBuilder(
                builder: (ctx, c) => StaggeredGrid.count(
                  crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                  mainAxisSpacing: mainAxisSpacing,
                  crossAxisSpacing: crossAxisSpacing,
                  children: ColTypeResolver.buildFlowTiles(
                    context: ctx,
                    items: segment,
                    availableWidth: c.maxWidth,
                    activePlaybackUrl: activePlaybackUrl,
                    onItemTap: onItemTap,
                    onPlayMedia: onPlayMedia,
                    onLongPress: onLongPress,
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
      isFirstSegment = false;
    }

    for (final item in items) {
      if (MediaWebviewTile.isFullBleedWebviewItem(item)) {
        flushGrid();
        if (!isFirstSegment) widgets.add(SizedBox(height: mainAxisSpacing));
        widgets.add(MediaWebviewTile.buildEmbeddedWebviewItem(
          context, item, onPlayMedia,
          onItemTap: onItemTap,
          availableViewportHeight: fullViewportHeight,
          fullBleedDesktop: fullBleedDesktop,
        ));
        isFirstSegment = false;
      } else {
        buffer.add(item);
      }
    }
    flushGrid();
    return widgets;
  }
}
