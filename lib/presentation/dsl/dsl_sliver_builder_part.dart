part of 'deep_page_renderer.dart';

extension _DslSliverBuilderPart on _DeepPageRendererState {
  List<Widget> _buildVirtualizedSlivers(
    BuildContext context,
    DeepNodeDefinition mobileTree, {
    required double stageWidth,
    required DeepNodeDefinition? sidebarCatNode,
    required VoidCallback? onJumpLeftSidebar,
    required String activeChannelTitle,
  }) {
    final theme = Theme.of(context);
    final isWide = stageWidth >= 660;
    final sidePad = ((stageWidth - 1520) / 2).clamp(26.0, 2000.0);

    final rawNodes = (mobileTree.type == 'Page'
            ? mobileTree.children
            : [mobileTree])
        .where((n) =>
            n.type != 'BottomSheet' &&
            !(n.type == 'BottomNav' &&
                (n.props['anchor'] ?? n.style['anchor']) == 'bottomOverlay'))
        .where((n) =>
            n.visibleWhen == null ||
            DslActionConditionHelper.matches(n.visibleWhen, _scope()))
        .toList();
    final heroNodes = rawNodes.where((n) => n.type == 'HeroBanner').toList();
    final heroBind = heroNodes.isNotEmpty ? heroNodes.first.bind : null;
    final quickPlayFirst = _resolveQuickPlayFirst(mobileTree);

    final isCinemaPortal =
        widget.pkg.styleRecipe.preset == 'cinema' && !widget.pkg.isAppShell;
    final ordered = isCinemaPortal
        ? <DeepNodeDefinition>[
            ...heroNodes,
            ...rawNodes.where((n) => n.type == 'DetailHeader'),
            ...rawNodes.where((n) =>
                n.type != 'HeroBanner' &&
                n.type != 'DetailHeader' &&
                n.id != sidebarCatNode?.id &&
                !(widget.immersiveTopBleed && n.id == 'ysc_detail_back_row')),
          ]
        : rawNodes;

    final slivers = <Widget>[
      if (!widget.immersiveTopBleed)
        const SliverToBoxAdapter(child: SizedBox(height: 12)),
    ];

    void appendGridSliver(DeepNodeDefinition gridNode,
        {DeepNodeDefinition? headerSearchNode}) {
      final props = _resolveProps(gridNode);
      final bound = _resolveBind(gridNode);
      final fullList =
          bound is List ? bound.whereType<Map>().toList() : const <Map>[];
      // 宽屏巨幕海报坞已展示前 8 部大片时，下方「猜你在追」自动从第 9 部起排布，杜绝上下重复
      final skipHeroDock = isCinemaPortal &&
          isWide &&
          heroBind != null &&
          gridNode.bind == heroBind &&
          fullList.length > 10;
      final explicitOffset = int.tryParse('${props['offset'] ?? 0}') ?? 0;
      final baseOffset =
          (skipHeroDock ? 8 : explicitOffset).clamp(0, fullList.length);
      final afterOffset =
          baseOffset > 0 ? fullList.skip(baseOffset).toList() : fullList;
      final maxItems = int.tryParse('${props['maxItems'] ?? 0}') ?? 0;
      final list = maxItems > 0 && afterOffset.length > maxItems
          ? afterOffset.take(maxItems).toList()
          : afterOffset;

      final colsMap =
          props['columns'] is Map ? props['columns'] as Map : const {};
      final rawCols = DeviceProfile.resolveGridColumns(
        context,
        colsMap,
        availableWidth: stageWidth,
        desktopFallback: 5,
        minCols: 2,
        maxCols: 7,
      );
      final isMobilePosterGrid = stageWidth >= 300 &&
          (stageWidth < DeepBreakpoints.compactMax || DeviceProfile.isPhone(context));
      final cols = (isMobilePosterGrid && rawCols == 2) ? 3 : rawCols;

      if (isCinemaPortal && isWide && heroNodes.isNotEmpty) {
        final keyword = '${widget.state['keyword'] ?? ''}'.trim();
        final isHomeChannel = activeChannelTitle.isEmpty ||
            activeChannelTitle == '首页' ||
            activeChannelTitle == '最新热播' ||
            activeChannelTitle == '最新更新';
        final secTitle = keyword.isNotEmpty
            ? '搜索「$keyword」'
            : (isHomeChannel ? '猜你在追' : '$activeChannelTitle · 精选热映');
        slivers.add(
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: sidePad),
              child: _buildSectionHeader(
                context,
                {'title': secTitle},
                trailingWidget: headerSearchNode != null
                    ? SizedBox(
                        width: 268,
                        child: _buildBoxWidget(context, headerSearchNode))
                    : null,
              ),
            ),
          ),
        );
      }

      slivers.add(
        SliverPadding(
          padding: EdgeInsets.fromLTRB(sidePad, 0, sidePad, 18),
          sliver: SliverGrid(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols.clamp(2, 7),
              mainAxisSpacing: 20,
              crossAxisSpacing: 16,
              childAspectRatio: 0.62,
            ),
            delegate: list.isEmpty
                ? SliverChildBuilderDelegate(
                    (_, __) => Container(
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest
                            .withOpacity(0.35),
                        borderRadius: BorderRadius.circular(11),
                      ),
                    ),
                    childCount: widget.loading ? cols * 2 : 0,
                  )
                : SliverChildBuilderDelegate(
                    (ctx, idx) {
                      final typed = list
                          .map((e) => Map<String, dynamic>.from(e))
                          .toList();
                      return gridNode.itemTemplate != null
                          ? _buildBoxWidget(ctx, gridNode.itemTemplate!,
                              item: typed[idx],
                              index: baseOffset + idx,
                              siblingItems: typed)
                          : const SizedBox.shrink();
                    },
                    childCount: list.length,
                  ),
          ),
        ),
      );
    }

    for (var i = 0; i < ordered.length; i++) {
      final node = ordered[i];
      if (widget.autoInfiniteScroll && node.type == 'Pagination') continue;

      if (node.type == 'HeroBanner' && widget.immersiveTopBleed) {
        slivers.add(
          SliverToBoxAdapter(
            child: _buildBoxWidget(
              context,
              node,
              fullBleedHero: true,
              stageFocusNode: _heroStageFocus,
              onJumpLeftSidebar: onJumpLeftSidebar,
            ),
          ),
        );
        continue;
      }

      if (node.type == 'DetailHeader' && widget.immersiveTopBleed) {
        slivers.add(
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: _buildBoxWidget(context, node,
                  fullBleedHero: true, onQuickPlayFirst: quickPlayFirst),
            ),
          ),
        );
        continue;
      }

      if (isWide &&
          node.type == 'SearchBar' &&
          i + 1 < ordered.length &&
          ordered[i + 1].type == 'Grid') {
        appendGridSliver(ordered[i + 1], headerSearchNode: node);
        i++;
        continue;
      }

      if (isWide &&
          i + 1 < ordered.length &&
          ((node.type == 'SearchBar' && ordered[i + 1].type == 'FilterBar') ||
              (node.type == 'FilterBar' &&
                  ordered[i + 1].type == 'SearchBar'))) {
        final searchNode = node.type == 'SearchBar' ? node : ordered[i + 1];
        final filterNode = node.type == 'FilterBar' ? node : ordered[i + 1];
        i++;
        slivers.add(
          SliverToBoxAdapter(
            child: _constrainWidth(
              context,
              Row(
                children: [
                  Expanded(child: _buildBoxWidget(context, filterNode)),
                  const SizedBox(width: 14),
                  SizedBox(
                      width: 264, child: _buildBoxWidget(context, searchNode)),
                ],
              ),
              bottomGap: 8,
            ),
          ),
        );
        continue;
      }

      if (node.type == 'Grid') {
        appendGridSliver(node);
      } else if (node.type == 'Section' &&
          node.children.any((c) => c.type == 'Grid')) {
        final secProps = _resolveProps(node);
        if (secProps['hideWhenEmpty'] == true) {
          final hasBound = node.children.any((c) {
            final b = _resolveBind(c);
            return b is List && b.isNotEmpty;
          });
          if (!hasBound) continue;
        }
        if ((secProps['title']?.toString() ?? '').isNotEmpty && !isWide) {
          slivers.add(SliverToBoxAdapter(
              child: _constrainWidth(
                  context, _buildSectionHeader(context, secProps),
                  bottomGap: 2)));
        }
        for (final child in node.children) {
          if (widget.autoInfiniteScroll && child.type == 'Pagination') continue;
          if (child.type == 'Grid') {
            appendGridSliver(child);
          } else {
            slivers.add(SliverToBoxAdapter(
                child:
                    _constrainWidth(context, _buildBoxWidget(context, child))));
          }
        }
      } else {
        slivers.add(SliverToBoxAdapter(
            child: _constrainWidth(
                context,
                _buildBoxWidget(context, node,
                    onQuickPlayFirst:
                        node.type == 'DetailHeader' ? quickPlayFirst : null),
                bottomGap: node.type == 'DetailHeader' ? 14 : 10)));
      }
    }

    if (rawNodes.any((n) => n.type == 'DetailHeader')) {
      final rawDetail = widget.state['detail'];
      final effectiveDetail = rawDetail is Map && rawDetail.isNotEmpty
          ? Map<String, dynamic>.from(rawDetail)
          : widget.route;
      slivers.add(SliverToBoxAdapter(
        child: _constrainWidth(
            context, DslDetailCreditsAndReviews(detail: effectiveDetail),
            bottomGap: 0),
      ));
    }

    if (widget.autoInfiniteScroll) {
      final listData = widget.state['items'] is List
          ? (widget.state['items'] as List)
          : (widget.state['results'] is List
              ? (widget.state['results'] as List)
              : const []);
      final loadedCount = listData.length;
      final curPage = int.tryParse('${widget.state['page'] ?? 1}') ?? 1;
      slivers.add(
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 42),
            child: Center(
              child: widget.loadingMore
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: theme.colorScheme.primary)),
                        const SizedBox(width: 10),
                        Text('正在加载第 ${curPage + 1} 页...',
                            style: TextStyle(
                                fontSize: 12.5, color: theme.hintColor)),
                      ],
                    )
                  : Text(
                      widget.hasMore
                          ? (loadedCount > 0
                              ? '下滑自动加载更多 · 已呈现 $loadedCount 部'
                              : '')
                          : '— 已加载全部 · 共 $loadedCount 部 —',
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                    ),
            ),
          ),
        ),
      );
    } else {
      slivers.add(const SliverToBoxAdapter(child: SizedBox(height: 32)));
    }
    return slivers;
  }
}
