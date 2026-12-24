part of 'deep_page_renderer.dart';

extension DeepPageBuildPart on _DeepPageRendererState {
  Widget _buildDeepPageRoot(BuildContext context) {
    _renderNodeCount = 0;
    final mobileTree = widget.pkg.resolveMobileNode(widget.root);
    final isFreeformShell =
        mobileTree.type == 'SidebarShell' || widget.pkg.isAppShell;
    final isCinema =
        widget.pkg.styleRecipe.preset == 'cinema' && !isFreeformShell;

    return Theme(
        data: DslV3StyleTokens.applyBrandAccent(
            Theme.of(context), widget.pkg.styleRecipe.brandAccent),
        child: DslCinemaThemeScope(
          enabled: isCinema,
          child: DslEditorialThemeScope(
            surfaceMode: widget.pkg.styleRecipe.surfaceMode,
            enabled: !isCinema,
            child: DslDetailContextScope.fromState(
              state: widget.state,
              route: widget.route,
              child: LayoutBuilder(
                builder: (innerCtx, constraints) {
                  if (mobileTree.type == 'SidebarShell') {
                    Widget shellView = _buildBoxWidget(innerCtx, mobileTree,
                        stageFocusNode: _heroStageFocus);
                    if (widget.autoInfiniteScroll &&
                        widget.onReachBottom != null) {
                      shellView = NotificationListener<ScrollNotification>(
                        onNotification: (notif) {
                          if (!widget.loading &&
                              !widget.loadingMore &&
                              widget.hasMore &&
                              notif.metrics.maxScrollExtent > 0) {
                            if (notif.metrics.pixels >=
                                notif.metrics.maxScrollExtent - 380)
                              widget.onReachBottom!();
                          }
                          return false;
                        },
                        child: shellView,
                      );
                    }
                    return shellView;
                  }
                  final screenW = constraints.maxWidth.isFinite
                      ? constraints.maxWidth
                      : MediaQuery.sizeOf(innerCtx).width;
                  final isTv = DeviceProfile.isTv(innerCtx);
                  final isWide = screenW >= DeepBreakpoints.mediumMax;
                  final rawNodes = mobileTree.type == 'Page'
                      ? mobileTree.children
                      : [mobileTree];
                  final overlayNodes =
                      rawNodes.where((n) => n.type == 'BottomSheet').toList();
                  final floatingNavNodes = rawNodes
                      .where((n) =>
                          n.type == 'BottomNav' &&
                          (n.props['anchor'] ?? n.style['anchor']) ==
                              'bottomOverlay')
                      .toList();
                  final overlayIds = {...overlayNodes, ...floatingNavNodes}
                      .map((n) => n.id)
                      .toSet();
                  final contentNodes = rawNodes
                      .where((n) => !overlayIds.contains(n.id))
                      .toList();
                  final hasHero =
                      contentNodes.any((n) => n.type == 'HeroBanner');
                  final filterBars =
                      contentNodes.where((n) => n.type == 'FilterBar').toList();

                  DeepNodeDefinition? sidebarCatNode;
                  var sidebarCats = const <Map<dynamic, dynamic>>[];
                  var activeCatVal = '';
                  var activeCatLabel = '';
                  if (isCinema &&
                      widget.immersiveTopBleed &&
                      hasHero &&
                      filterBars.isNotEmpty &&
                      (isWide || isTv)) {
                    sidebarCatNode = filterBars.length >= 2
                        ? filterBars[1]
                        : filterBars.first;
                    final catProps = _resolveProps(sidebarCatNode);
                    sidebarCats = catProps['options'] is List
                        ? (catProps['options'] as List)
                            .whereType<Map>()
                            .toList()
                        : const [];
                    activeCatVal = catProps['activeValue']?.toString() ?? '';
                    for (final c in sidebarCats) {
                      if ('${c['value'] ?? ''}' == activeCatVal) {
                        activeCatLabel = '${c['label'] ?? ''}';
                        break;
                      }
                    }
                  }
                  _syncSidebarNodes(sidebarCats.length);

                  final sidebarW =
                      sidebarCats.isNotEmpty ? (isTv ? 156.0 : 142.0) : 0.0;
                  final topSafe = MediaQuery.of(innerCtx).viewPadding.top +
                      (isTv ? 58.0 : 46.0);

                  final isViewportPage = mobileTree.type == 'Page' &&
                      DslV3StyleTokens.containsViewportWebEmbed(mobileTree);
                  Widget scrollBody;
                  if (isViewportPage) {
                    final upgraded = QuarkBrowserShell.tryBuildLegacyUpgrade(
                      pkg: widget.pkg,
                      root: mobileTree,
                      state: widget.state,
                      route: widget.route,
                      registry: widget.webRegistry,
                      onEmitEvent: (acts, {event}) =>
                          widget.onTriggerActions(acts, event: event),
                    );
                    final isQuarkDirect = contentNodes.any((n) =>
                        n.type == 'WebEmbed' &&
                        '${n.props['chrome'] ?? ''}'.trim().toLowerCase() ==
                            'quark');
                    if (upgraded != null) {
                      scrollBody = SafeArea(top: false, bottom: true, child: upgraded);
                    } else if (isQuarkDirect) {
                      final directNode = contentNodes.first;
                      final routeUrl =
                          '${widget.route['initialUrl'] ?? widget.route['url'] ?? ''}'
                              .trim();
                      final patchedNode = routeUrl.isEmpty
                          ? directNode
                          : DeepNodeDefinition(
                              id: directNode.id,
                              type: directNode.type,
                              props: {...directNode.props, 'url': routeUrl},
                              events: directNode.events,
                            );
                      scrollBody = SafeArea(
                        top: false,
                        bottom: true,
                        child: _buildBoxWidget(innerCtx, patchedNode,
                            stageFocusNode: _heroStageFocus,
                            boundedViewport: true),
                      );
                    } else {
                      final pagePad = isTv ? 24.0 : 12.0;
                      scrollBody = SafeArea(
                        top: false,
                        bottom: true,
                        child: Padding(
                          padding: EdgeInsets.fromLTRB(pagePad, 10, pagePad, 10),
                          child: DslV3StyleTokens.buildColumn(
                            children: contentNodes,
                            props: const {'gap': 8},
                            boundedViewport: true,
                            renderChild: (c) => _buildBoxWidget(
                              innerCtx,
                              c,
                              stageFocusNode: _heroStageFocus,
                              boundedViewport:
                                  DslV3StyleTokens.containsViewportWebEmbed(c) ||
                                      (c.style['flex'] is num &&
                                          (c.style['flex'] as num) > 0),
                            ),
                          ),
                        ),
                      );
                    }
                  } else {
                    scrollBody = CustomScrollView(
                      controller: widget.scrollController,
                      cacheExtent: 900,
                      physics: const AlwaysScrollableScrollPhysics(),
                      slivers: _buildVirtualizedSlivers(
                        innerCtx,
                        mobileTree,
                        stageWidth: screenW - sidebarW,
                        sidebarCatNode: sidebarCatNode,
                        onJumpLeftSidebar: sidebarCats.isNotEmpty
                            ? () =>
                                _focusSelectedSidebar(sidebarCats, activeCatVal)
                            : null,
                        activeChannelTitle: activeCatLabel,
                      ),
                    );

                    if (widget.onRefresh != null) {
                      scrollBody = RefreshIndicator(
                          onRefresh: widget.onRefresh!, child: scrollBody);
                    }

                    if (widget.autoInfiniteScroll &&
                        widget.onReachBottom != null) {
                      scrollBody = NotificationListener<ScrollNotification>(
                        onNotification: (notif) {
                          if (!widget.loading &&
                              !widget.loadingMore &&
                              widget.hasMore &&
                              notif.metrics.maxScrollExtent > 0) {
                            if (notif.metrics.pixels >=
                                notif.metrics.maxScrollExtent - 380) {
                              widget.onReachBottom!();
                            }
                          }
                          return false;
                        },
                        child: scrollBody,
                      );
                    }
                  }

                  final mainViewport = Stack(
                    children: [
                      scrollBody,
                      for (final sheet in overlayNodes)
                        Positioned.fill(
                          child: _buildBoxWidget(innerCtx, sheet,
                              stageFocusNode: _heroStageFocus,
                              boundedViewport: true),
                        ),
                      for (final nav in floatingNavNodes)
                        Positioned(
                          left: 12,
                          right: 12,
                          bottom:
                              MediaQuery.of(innerCtx).viewPadding.bottom + 8,
                          child: _buildBoxWidget(innerCtx, nav,
                              stageFocusNode: _heroStageFocus,
                              boundedViewport: true),
                        ),
                      if (isCinema && widget.immersiveTopBleed)
                        Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          height: topSafe + 12,
                          child: IgnorePointer(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Theme.of(innerCtx)
                                        .scaffoldBackgroundColor
                                        .withOpacity(0.82),
                                    Colors.transparent
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (widget.loading &&
                          (widget.state['items'] is! List ||
                              (widget.state['items'] as List).isEmpty))
                        const Positioned(
                          top: 0,
                          left: 0,
                          right: 0,
                          child: LinearProgressIndicator(
                              minHeight: 2.0,
                              backgroundColor: Colors.transparent),
                        ),
                    ],
                  );

                  if (sidebarCats.isEmpty) return mainViewport;

                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      DslCinemaSidebar(
                        categories: sidebarCats,
                        activeCategory: activeCatVal,
                        topSafe: topSafe,
                        isTv: isTv,
                        focusNodes: _sidebarFocusNodes,
                        onFocusRightStage: () => _heroStageFocus.requestFocus(),
                        onSelectCategory: (val, label) => widget
                            .onTriggerActions(sidebarCatNode!.onChange,
                                event: {'value': val, 'label': label}),
                      ),
                      Expanded(child: mainViewport),
                    ],
                  );
                },
              ),
            ),
          ),
        ));
  }
}
