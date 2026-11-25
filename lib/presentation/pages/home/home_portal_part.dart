part of '../home_page.dart';

/// 首页主视口内容构建、栈内返回头、嵌入式 WebView 与 60 栅格流体布局切片
extension _HomePortalPart on _HomePageState {
  /// 栈帧沉浸式页内返回导航栏
  Widget _buildStackNavHeader({PageFrame? currentFrame, required ThemeData theme, required bool isDark}) {
    final isTv = DeviceProfile.isTv(context);
    final isDesktop = DeviceProfile.isDesktop(context);
    if (isTv || isDesktop) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
      child: Row(
        children: [
          TvFocusable(
            onTap: _popFrame,
            borderRadius: BorderRadius.circular(20),
            scaleMultiplier: 1.08,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: isDark
                    ? theme.colorScheme.surfaceContainerHigh.withOpacity(0.55)
                    : theme.colorScheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: theme.colorScheme.outlineVariant.withOpacity(0.35), width: 0.8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.arrow_back_ios_new_rounded, size: 15, color: theme.colorScheme.onSurface),
                  const SizedBox(width: 6),
                  Text(
                    '返回',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: theme.colorScheme.onSurface),
                  ),
                ],
              ),
            ),
          ),
          if (_pageStack.length > 2) ...[
            const SizedBox(width: 8),
            TvFocusable(
              onTap: () {
                _mutateState(() {
                  while (_pageStack.length > 1) {
                    _pageStack.removeLast();
                  }
                  _isLoading = _pageStack.isNotEmpty ? _pageStack.last.isLoading : false;
                  _errorMessage = _pageStack.isNotEmpty ? _pageStack.last.errorMessage : null;
                });
              },
              borderRadius: BorderRadius.circular(20),
              scaleMultiplier: 1.08,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: theme.colorScheme.outlineVariant.withOpacity(0.35), width: 0.8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.home_outlined, size: 16, color: theme.colorScheme.onSurface),
                    const SizedBox(width: 4),
                    Text(
                      '主页',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: theme.colorScheme.onSurface),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (currentFrame?.pageTitle != null && currentFrame!.pageTitle.isNotEmpty) ...[
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                currentFrame.pageTitle,
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: theme.colorScheme.onSurface),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildHomePortal() {
    if (_isLoading && _pageStack.isEmpty) {
      return HomeStateViews.buildLoading(context);
    }
    if (_errorMessage != null && _pageStack.isEmpty) {
      return HomeStateViews.buildError(
        context,
        ruleTitle: _currentRule?.title,
        errorMessage: _errorMessage,
        onRetry: () => _executeCurrentRule(forceRefresh: true),
        onSwitchRule: _showRulePickerSheet,
      );
    }

    final currentFrame = _pageStack.isNotEmpty ? _pageStack.last : null;
    final currentItems = currentFrame?.items ?? const [];
    final canPopStack = _pageStack.length > 1;
    final isRootHome = !canPopStack && (currentFrame == null || currentFrame.entry == 'home');
    final hideRuleSearch = AppSettings.instance.hideRuleSearchInput;

    final isImmersiveSubpage = canPopStack &&
        ((currentFrame?.targetUrl ?? '').contains('#immersiveTheme#') ||
            (currentFrame?.subpagePath ?? '').toLowerCase().contains('player') ||
            (currentItems.length == 1 && currentItems.first.colType == ArticleColType.x5WebviewSingle));

    final displayItems = RuleItemFilter.filterDisplayItems(
      items: currentItems,
      isRootHome: isRootHome,
      hideRuleSearch: hideRuleSearch,
      entry: currentFrame?.entry,
      path: currentFrame?.subpagePath,
    );

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final frameLoading = currentFrame?.isLoading ?? false;
    final frameError = currentFrame?.errorMessage;
    final effectiveLoading = _isLoading || frameLoading;

    final loadingMsg = switch (currentFrame?.entry) {
      'detail' || 'sdetail' => '正在加载详情内容与选集...',
      'subpage' => '正在载入子页面...',
      'search' => '正在检索匹配内容...',
      _ => '正在装配视界数据...',
    };

    if (displayItems.isEmpty && effectiveLoading) {
      return _wrapWithSubpageHeader(
        canPopStack && !isImmersiveSubpage,
        currentFrame,
        theme,
        isDark,
        HomeStateViews.buildLoading(context, message: loadingMsg),
      );
    }

    if (displayItems.isEmpty && frameError != null) {
      return _wrapWithSubpageHeader(
        canPopStack && !isImmersiveSubpage,
        currentFrame,
        theme,
        isDark,
        HomeStateViews.buildError(
          context,
          ruleTitle: _currentRule?.title,
          errorMessage: frameError,
          onRetry: _refreshCurrentFrame,
          onSwitchRule: _showRulePickerSheet,
        ),
      );
    }

    if (displayItems.isEmpty && !effectiveLoading) {
      return _wrapWithSubpageHeader(
        canPopStack && !isImmersiveSubpage,
        currentFrame,
        theme,
        isDark,
        HomeStateViews.buildEmpty(
          context,
          ruleTitle: _currentRule?.title,
          isSubpage: canPopStack,
          onBack: _popFrame,
          onRefresh: canPopStack ? _refreshCurrentFrame : () => _executeCurrentRule(forceRefresh: true),
          onOpenMarket: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const MarketPage())),
          onSwitchRule: _showRulePickerSheet,
          onOpenSettings: () => _mutateState(() => _currentNavIndex = 3),
        ),
      );
    }

    final embeddedWebview = _buildEmbeddedWebviewIfMatched(displayItems, isImmersiveSubpage);
    if (embeddedWebview != null) return embeddedWebview;

    return _buildPortalGridContent(
      context: context,
      theme: theme,
      isDark: isDark,
      currentFrame: currentFrame,
      displayItems: displayItems,
      canPopStack: canPopStack,
      isRootHome: isRootHome,
      isImmersiveSubpage: isImmersiveSubpage,
      effectiveLoading: effectiveLoading,
      loadingMsg: loadingMsg,
    );
  }

  Widget _wrapWithSubpageHeader(
    bool showHeader,
    PageFrame? currentFrame,
    ThemeData theme,
    bool isDark,
    Widget child,
  ) {
    if (!showHeader) return child;
    return Column(
      children: [
        _buildStackNavHeader(currentFrame: currentFrame, theme: theme, isDark: isDark),
        Expanded(child: child),
      ],
    );
  }

  Widget? _buildEmbeddedWebviewIfMatched(List<RuleItem> displayItems, bool isImmersiveSubpage) {
    final isSingleWebview = displayItems.length == 1 && displayItems.first.colType == ArticleColType.x5WebviewSingle;
    final hasContentItems = displayItems.any((it) =>
        it.colType != ArticleColType.x5WebviewSingle &&
        it.colType != ArticleColType.scrollButton &&
        it.colType != ArticleColType.flexButton &&
        it.colType != ArticleColType.input &&
        it.colType != ArticleColType.blankBlock);
    final isFloatWebview = !hasContentItems &&
        displayItems.any((it) =>
            it.colType == ArticleColType.x5WebviewSingle &&
            it.desc != null &&
            (it.desc!.contains('float') ||
                it.desc!.contains('100%') ||
                it.desc!.contains('screen') ||
                it.desc!.contains('flex') ||
                it.desc!.contains('full')));
    final webItem = isSingleWebview
        ? displayItems.first
        : displayItems.cast<RuleItem?>().firstWhere((it) => it?.colType == ArticleColType.x5WebviewSingle, orElse: () => null);
    final webUrl = (webItem?.url ?? '').trim();
    final hasWebSource = webUrl.isNotEmpty ||
        (webItem?.extra['html'] != null && webItem!.extra['html'].toString().trim().isNotEmpty) ||
        (webItem?.extra['js'] != null && webItem!.extra['js'].toString().trim().isNotEmpty);
    if (!(isSingleWebview || isFloatWebview || isImmersiveSubpage) || webItem == null || !hasWebSource) {
      return null;
    }
    return HikerEmbeddedWebview(
      url: webUrl,
      ruleTitle: _currentRule?.title ?? webItem.title,
      extra: webItem.extra,
      onMediaDetected: (streamUrl) => _handlePlayMedia(streamUrl, _currentRule?.title ?? webItem.title),
      onBack: () {
        if (_pageStack.length > 1) {
          _popFrame();
        } else {
          Navigator.of(context).maybePop();
        }
      },
    );
  }

  Widget _buildPortalGridContent({
    required BuildContext context,
    required ThemeData theme,
    required bool isDark,
    required PageFrame? currentFrame,
    required List<RuleItem> displayItems,
    required bool canPopStack,
    required bool isRootHome,
    required bool isImmersiveSubpage,
    required bool effectiveLoading,
    required String loadingMsg,
  }) {
    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);
    final filterDimensions = _currentRuleFilterDimensions;
    final filterOptions = _currentRuleFilterOptions;
    final isHomeEntry = currentFrame?.entry == 'home';
    final hasCustomButtons = displayItems.any((it) => it.colType == ArticleColType.scrollButton);
    final showShield = HomeShieldBanner.shouldShow(displayItems, currentRule: _currentRule);

    final heroExtraction = ImmersiveHeroExtraction.extract(
      displayItems,
      filterOptions: (isHomeEntry && !hasCustomButtons && filterDimensions.length <= 1) ? filterOptions : const [],
      selectedFilterValue: _selectedFilterValue,
      enabled: isRootHome && !showShield,
    );
    final useImmersiveHero = heroExtraction.hasImmersiveHero && heroExtraction.heroItem != null;
    final gridItems = useImmersiveHero ? heroExtraction.remainingItems : displayItems;

    final isCompactScreen = DeviceProfile.isCompact(context);
    final double statusBarTop = MediaQuery.of(context).viewPadding.top;
    final double titleBarSafeTop =
        (isCompactScreen && !isTv ? statusBarTop : 0) + (isTv ? 56.0 : (isCompactScreen ? 48.0 : 42.0));

    return Column(
      children: [
        if (canPopStack && !isImmersiveSubpage)
          _buildStackNavHeader(currentFrame: currentFrame, theme: theme, isDark: isDark),
        if (showShield)
          HomeShieldBanner(
            items: displayItems,
            currentRule: _currentRule,
            detectedCaptchaUrl: _jsEngine?.detectedCaptchaUrl,
            onVerified: () => _executeCurrentRule(forceRefresh: true),
          ),
        if (isHomeEntry && !hasCustomButtons && filterDimensions.length > 1)
          DynamicFilterBar(
            key: ValueKey('multi_filter_${_currentRule?.id}'),
            dimensions: filterDimensions,
            initialValues: _selectedFilterMap,
            onFilterChanged: _onMultiFilterChanged,
          )
        else if (isHomeEntry && !hasCustomButtons && filterOptions.isNotEmpty && !(useImmersiveHero && heroExtraction.usedExternalFilters))
          FilterBar(
            options: filterOptions,
            selectedValue: _selectedFilterValue,
            onSelected: _onFilterSelected,
          ),
        Expanded(
          child: (effectiveLoading && displayItems.isEmpty)
              ? HomeStateViews.buildLoading(context, message: loadingMsg)
              : Stack(
                  children: [
                    RefreshIndicator(
                      onRefresh: () => _executeCurrentRule(filter: _selectedFilterValue, forceRefresh: true),
                      child: SingleChildScrollView(
                        key: const PageStorageKey('home_scroll_view'),
                        controller: _scrollController,
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: useImmersiveHero
                            ? EdgeInsets.zero
                            : EdgeInsets.symmetric(horizontal: isTv ? 24 : (isExpanded ? 20 : 10), vertical: 6),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (useImmersiveHero)
                              HikerBannerCarousel(
                                item: heroExtraction.heroItem!,
                                customSlides: heroExtraction.heroSlides,
                                immersiveMode: true,
                                topSafePadding: titleBarSafeTop,
                                overlayNavItems: heroExtraction.overlayNavItems,
                                onOverlayNavTap: (nav) {
                                  if (nav.ruleItem != null) {
                                    _handleItemTap(nav.ruleItem!);
                                  } else if (nav.filterOption != null) {
                                    _onFilterSelected(nav.filterOption!);
                                  }
                                },
                                onItemClick: _handleItemTap,
                                onPlayMedia: (streamUrl) => _handlePlayMedia(streamUrl, ''),
                              ),
                            Padding(
                              padding: useImmersiveHero
                                  ? EdgeInsets.symmetric(horizontal: isTv ? 24 : (isExpanded ? 20 : 10), vertical: 8)
                                  : EdgeInsets.zero,
                              child: Center(
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(maxWidth: isTv ? 1680 : (isExpanded ? 1180 : double.infinity)),
                                  child: LayoutBuilder(
                                    builder: (ctx, constraints) {
                                      return Column(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          StaggeredGrid.count(
                                            crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                                            mainAxisSpacing: isTv ? 16 : 8,
                                            crossAxisSpacing: isTv ? 16 : 8,
                                            children: ColTypeResolver.buildFlowTiles(
                                              context: context,
                                              items: gridItems,
                                              availableWidth: constraints.maxWidth,
                                              onItemTap: _handleItemTap,
                                              onPlayMedia: (streamUrl) => _handlePlayMedia(streamUrl, ''),
                                              onLongPress: _showItemContextMenu,
                                            ),
                                          ),
                                          if (_isLoadingMore)
                                            Padding(
                                              padding: const EdgeInsets.symmetric(vertical: 18),
                                              child: Center(
                                                child: Row(
                                                  mainAxisSize: MainAxisSize.min,
                                                  children: [
                                                    SizedBox(
                                                      width: 16,
                                                      height: 16,
                                                      child: CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                        valueColor: AlwaysStoppedAnimation(theme.colorScheme.primary),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    Text('正在加载更多...', style: TextStyle(fontSize: 12.5, color: theme.hintColor)),
                                                  ],
                                                ),
                                              ),
                                            ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (_isRefreshing)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        child: SizedBox(
                          height: 2.5,
                          child: LinearProgressIndicator(
                            backgroundColor: Colors.transparent,
                            valueColor: AlwaysStoppedAnimation(theme.colorScheme.primary),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
      ],
    );
  }

  /// 响应式主视口：主门户全幅直出 + 局部浮层滑动负一屏 + 跨端接力浮窗
  Widget _buildResponsiveViewport({bool allowTopBleed = false}) {
    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);
    final canPopStack = _pageStack.length > 1;
    final screenWidth = MediaQuery.of(context).size.width;
    final double panelWidth = (isExpanded || isTv) ? 292.0 : math.min(screenWidth * 0.80, 310.0);

    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragUpdate: (canPopStack || isTv)
          ? null
          : (details) {
              _minusOneController.value = (_minusOneController.value + details.delta.dx / panelWidth).clamp(0.0, 1.0);
            },
      onHorizontalDragEnd: (canPopStack || isTv)
          ? null
          : (details) {
              final vx = details.velocity.pixelsPerSecond.dx;
              if (vx > 320 || (vx.abs() <= 320 && _minusOneController.value >= 0.35)) {
                _openMinusOnePanel();
              } else {
                _closeMinusOnePanel();
              }
            },
      child: Stack(
        fit: StackFit.expand,
        children: [
          SafeArea(
            top: !allowTopBleed,
            left: !allowTopBleed,
            right: !allowTopBleed,
            bottom: false,
            child: _buildHomePortal(),
          ),
          if (CloudHandoffService.instance.activePointer != null)
            Positioned(
              right: 16,
              bottom: 58,
              child: HomeHandoffBanner(
                key: ValueKey(
                  '${CloudHandoffService.instance.activePointer!.videoUrl}_${CloudHandoffService.instance.activePointer!.updatedAt}',
                ),
                pointer: CloudHandoffService.instance.activePointer!,
                onDismiss: () => CloudHandoffService.instance.dismissPointer(),
                onPlay: () {
                  final pointer = CloudHandoffService.instance.activePointer;
                  if (pointer == null) return;
                  CloudHandoffService.instance.dismissPointer();
                  Navigator.of(context).pushNamed(
                    '/player',
                    arguments: {
                      'videoUrl': pointer.videoUrl,
                      'title': '${pointer.seriesTitle} - ${pointer.episodeTitle}',
                      'ruleTitle': pointer.ruleTitle,
                      'detailUrl': pointer.detailUrl,
                      'initialPosition': pointer.positionSeconds > 3 ? Duration(seconds: pointer.positionSeconds) : null,
                    },
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
