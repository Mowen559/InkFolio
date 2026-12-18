part of 'subpage_page.dart';

extension _SubpagePageActions on _SubpagePageState {
  Future<(HikerRule, String?)> _resolveEffectiveRule() {
    final cleanPath = _activeUrl
        .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
        .split('?')[0]
        .split('#')[0]
        .trim();
    return SubpageRuleResolver.resolve(
      activeUrl: _activeUrl,
      cleanPath: cleanPath.isNotEmpty ? cleanPath : widget.subpagePath,
      fallbackRule: _effectiveRule ?? widget.rule,
    );
  }

  void _handleSubpageItemTap(RuleItem item) {
    final activeRule = _effectiveRule ?? widget.rule;
    final targetUrl = (item.url ?? '').trim();
    if (_dispatchInputToNextAction(item, targetUrl, activeRule)) return;

    final detailTitle = HomeInlinePlayerHost.extractDramaTitleFromItems(_items);
    HikerActionDispatcher.dispatchClick(
      context: context,
      item: item.copyWith(
        extra: ComicContextHelper.buildClickExtra(
          item: item,
          seriesTitle: ComicContextHelper.resolveSeriesTitle(
            item,
            widget.parentItem,
            detailTitle,
            _pageTitle,
          ),
          detailUrl: _activeUrl,
          frameItems: _items,
          baseExtra: _jsEngine?.pageParams,
        ),
      ),
      rule: activeRule,
      onVarChanged: (k, v) =>
          HikerIsolateRunner.enqueueVarWrite(k, v, activeRule.title),
      onRefresh: _initSubpage,
      onBack: (refresh) {
        if (mounted) SafeNavigator.safePop(context, refresh);
      },
      onUpdateItems: (items) => _updateItems((_) => items),
      onUiAction: (action) {
        HikerUiActionBatcher.enqueueFor(
          this,
          action,
          (batch) => _updateItems(
            (items) => HikerUiActions.applyActions(items, batch),
          ),
        );
      },
      onPlayVideo: (videoUrl, title) =>
          _openSubpageVideo(item, activeRule, videoUrl, title),
      currentUrl: _activeUrl,
      currentHtml: _jsEngine?.preloadedHtml ?? widget.parentHtml,
      currentItems: _items,
    );
  }

  bool _dispatchInputToNextAction(
    RuleItem item,
    String targetUrl,
    HikerRule activeRule,
  ) {
    if (item.colType != ArticleColType.input ||
        (targetUrl != 'hiker://empty' && targetUrl.isNotEmpty)) {
      return false;
    }
    InteractiveInputTile.syncOnChange(
      item.extra['onChange']?.toString(),
      item.input ?? '',
      ruleTitle: activeRule.title,
    );
    final next = _items.cast<RuleItem?>().firstWhere(
          (it) => _isNextActionItem(it, item),
          orElse: () => null,
        );
    if (next == null) return false;
    _handleSubpageItemTap(next);
    return true;
  }

  bool _isNextActionItem(RuleItem? item, RuleItem current) {
    if (item == null || item == current) return false;
    final url = (item.url ?? '').trim();
    if (url.isEmpty || url == 'hiker://empty') return false;
    if (item.colType == ArticleColType.pic1Full ||
        item.colType == ArticleColType.pic1Center) {
      return false;
    }
    return url.contains('@lazyRule=') ||
        url.contains('@rule=') ||
        url.contains('toast://') ||
        url.startsWith('http');
  }

  void _openSubpageVideo(
    RuleItem item,
    HikerRule activeRule,
    String videoUrl,
    String title,
  ) {
    final safeUrl = videoUrl.trim();
    final safeTitle = title.trim().isNotEmpty ? title.trim() : item.title;
    if (HikerMediaRouter.tryDispatchAudio(
      context,
      url: safeUrl,
      title: safeTitle,
      rule: activeRule,
      detailUrl: _activeUrl,
      items: _items,
      anchorItem: item,
    )) {
      return;
    }
    final fusedUrl = EpisodeCluster.resolveFusedVideoUrl(
      _items,
      item,
      resolvedUrl: safeUrl,
    );
    final playlist = EpisodeCluster.buildPlayerPlaylist(_items, item);
    final pageSeries = PageTitleResolver.sanitize(_pageTitle) ?? '';
    final safeSeriesTitle =
        pageSeries.isNotEmpty && pageSeries != '子页面' ? pageSeries : null;
    final rawItemUrl = (item.url ?? '').trim();
    final pageParams = _jsEngine?.pageParams;
    final detailExtra = pageParams != null && pageParams.isNotEmpty
        ? Map<String, dynamic>.from(pageParams)
        : null;
    PlayerLaunchGuard.pushVideoPlayerRoute(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerPage(
          videoUrl: fusedUrl.isNotEmpty ? fusedUrl : safeUrl,
          sourceUrl: rawItemUrl.isNotEmpty ? rawItemUrl : null,
          title: safeTitle.isNotEmpty ? safeTitle : '播放',
          seriesTitle: safeSeriesTitle,
          ruleTitle: activeRule.title,
          detailUrl: _activeUrl,
          detailExtra: detailExtra,
          episodes: playlist.episodes.isNotEmpty ? playlist.episodes : null,
          initialEpisodeIndex: playlist.initialIndex,
        ),
      ),
    );
  }
}
