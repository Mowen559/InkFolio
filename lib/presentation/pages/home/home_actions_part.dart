part of '../home_page.dart';

/// 首页规则加载初始化、切换、条目交互、上下文菜单与过盾/规则选择弹窗切片
extension _HomeActionsPart on _HomePageState {
  Future<HikerRule> _hydrateRuleIfNeeded(HikerRule rule) async {
    if (rule.findRule != null || rule.pages != null || rule.sourceJson != null) return rule;
    return (await AppDatabase.instance.getRuleById(rule.id)) ?? rule;
  }

  Future<void> _refreshRulesList() async {
    try {
      final pendingOpen = RuleImportService.changeNotifier.consumePendingOpenRule();
      final dbRules = await AppDatabase.instance.getAllRuleMetadata();
      final activeId = await AppDatabase.instance.getActiveRuleId();
      if (!mounted) return;
      if (pendingOpen != null) {
        final rawMatched = dbRules.firstWhere(
          (r) => r.id == pendingOpen.id || r.title == pendingOpen.title,
          orElse: () => pendingOpen,
        );
        final matched = await _hydrateRuleIfNeeded(rawMatched);
        if (!mounted) return;
        _closeMinusOnePanel();
        _mutateState(() {
          _rules = dbRules;
          if (_currentNavIndex != 0) _currentNavIndex = 0;
        });
        _switchRule(matched);
        return;
      }
      final hasActive = activeId != null && dbRules.any((r) => r.id == activeId);
      final currentRemoved = _currentRule != null && !dbRules.any((r) => r.id == _currentRule?.id);
      final HikerRule? nextMeta = hasActive
          ? dbRules.firstWhere((r) => r.id == activeId)
          : (currentRemoved ? (dbRules.isNotEmpty ? dbRules.first : null) : _currentRule);
      final clearingEmpty = dbRules.isEmpty || (currentRemoved && nextMeta == null);
      final switched = nextMeta != null && _currentRule?.id != nextMeta.id;
      HikerRule? hydratedNext = switched ? await _hydrateRuleIfNeeded(nextMeta) : null;
      bool updatedActiveSameId = false;
      if (!switched && nextMeta != null && _currentRule != null && _currentRule!.id == nextMeta.id) {
        final refreshed = await AppDatabase.instance.getRuleById(nextMeta.id);
        if (refreshed != null && RuleMergeStrategy.hasDefinitionChanged(_currentRule!, refreshed)) {
          hydratedNext = refreshed;
          updatedActiveSameId = true;
        }
      }
      if (!mounted) return;
      _mutateState(() {
        _rules = dbRules;
        if (clearingEmpty || switched || updatedActiveSameId) {
          _currentRule = (switched || updatedActiveSameId) ? hydratedNext : null;
          if (clearingEmpty || switched) {
            _pageStack.clear();
            _activeInlinePlayback = null;
            _autoPlayedFrameIds.clear();
            _tabProbingFrameIds.clear();
          }
          if (switched || (updatedActiveSameId && _pageStack.length <= 1)) {
            _initCategorySelection();
            _executeCurrentRule(forceRefresh: updatedActiveSameId, purgeTransientSearch: true);
          }
        }
      });
    } catch (e) {
      debugPrint('[HomePage] _refreshRulesList error: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('⚠️ 刷新小程序列表失败: $e')));
    }
  }

  Future<void> _loadRulesAndInit() async {
    _mutateState(() { _isLoading = true; _errorMessage = null; });
    try {
      try {
        final builtin = await AppDatabase.instance.getRuleByTitle('模板汇盒');
        if (builtin != null && (builtin.url == 'hiker://empty##模板汇盒' || builtin.author == '官方精选')) {
          await AppDatabase.instance.deleteRule(builtin.id);
        }
      } catch (e) {
        debugPrint('[HomePage] 清理内置模板汇盒异常: $e');
      }

      final rules = await AppDatabase.instance.getAllRuleMetadata();
      _rules = List<HikerRule>.from(rules);

      if (_rules.isNotEmpty) {
        await UserSlotMountStore.instance.ensureLoaded();
        final activeId = await AppDatabase.instance.getActiveRuleId();
        final homeRule = resolveActiveHomeSurfaceRule(_rules);
        final selectedMeta = homeRule ?? ((activeId != null && _rules.any((r) => r.id == activeId)) ? _rules.firstWhere((r) => r.id == activeId) : _rules.first);
        _currentRule = await _hydrateRuleIfNeeded(selectedMeta);
        if (!mounted) return;
        if (_currentRule != null) {
          unawaited(RecentRulesStore.instance.recordVisit(_currentRule!));
        }
        _initCategorySelection();
        await _executeCurrentRule(purgeTransientSearch: true);
      } else {
        _currentRule = null;
        if (mounted) {
          _mutateState(() {
            _pageStack.clear();
            _isLoading = false;
          });
        }
      }
    } catch (e, stack) {
      debugPrint('_loadRulesAndInit error: $e\n$stack');
      if (mounted) _mutateState(() { _errorMessage = '读取本地小程序列表失败: $e'; _isLoading = false; });
    } finally {
      if (mounted && _pageStack.isNotEmpty) {
        _mutateState(() => _isLoading = false);
      }
    }
  }

  void _switchRule(HikerRule rule, {bool asHomeSurface = false}) {
    final selectionEpoch = ++_ruleSelectionEpoch;
    _focusMemory.capture();
    final prevRule = _currentRule;
    final isSameRule = prevRule?.id == rule.id;
    final hasRuleUpdated = prevRule != null && RuleMergeStrategy.hasDefinitionChanged(prevRule, rule);
    final hasValidContent = _pageStack.isNotEmpty && _pageStack.first.items.isNotEmpty;
    final isTransientHome = hasValidContent && RulePageCacheLifecycle.isTransientSnapshot(_pageStack.first.items);
    if (isSameRule && !hasRuleUpdated && _pageStack.length <= 1 && hasValidContent && !isTransientHome) return;
    if (isSameRule && !hasRuleUpdated && _isExecutingRule) return;
    if (rule.findRule == null && rule.pages == null && rule.sourceJson == null) {
      unawaited(_hydrateRuleIfNeeded(rule).then((full) {
        if (mounted && selectionEpoch == _ruleSelectionEpoch) _switchRule(full, asHomeSurface: asHomeSurface);
      }));
      return;
    }
    final isConfiguredHomeSurface = asHomeSurface || resolveActiveHomeSurfaceRule(_rules)?.id == rule.id;
    if (!isConfiguredHomeSurface && tryOpenCapabilityBaseHost(context, rule)) return;
    if (!isSameRule && prevRule != null) unawaited(RulePageCacheLifecycle.purgeTransientSearchVars(prevRule.title));

    AppDatabase.instance.setActiveRuleId(rule.id);
    unawaited(RecentRulesStore.instance.recordVisit(rule));
    AgentContextRegistry.instance.updateMetadata('home_root', ruleTitle: rule.title);
    _mutateState(() {
      rule.nativeJavaCompatibility = null; _currentRule = rule;
      _currentPage = 1;
      _isLoading = true;
      _errorMessage = null;
      _activeInlinePlayback = null;
      _homeSearchController.clear();
      if (!isSameRule) {
        _pageStack.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
        HikerImageFallbackFetcher.instance.clearMemory();
      } else {
        while (_pageStack.length > 1) {
          _pageStack.removeLast();
        }
      }
      _initCategorySelection();
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    _executeCurrentRule(forceRefresh: isTransientHome, purgeTransientSearch: true);
  }

  /// 透明感知 WAF 盾与验证码，自动唤起过盾半屏浮层并在验证通过后自愈刷新
  void _checkAndAutoPromptCaptcha(HikerRule targetRule, List<RuleItem> items, String? detectedCaptchaUrl) {
    if (_isCaptchaPrompting || !mounted) return;

    final shieldItem = items.firstWhere(
      (it) => it.extra['isCaptchaShield'] == true || it.extra['captchaUrl'] != null || RegExp(r'(?:点击过盾|人机验证|触发安全验证|5秒盾|过盾自愈)', caseSensitive: false).hasMatch(it.title),
      orElse: () => RuleItem.empty(),
    );
    final hasShieldItem = shieldItem.title.isNotEmpty;
    final captchaTargetUrl = HomeShieldBanner.resolveCaptchaTargetUrl(
      shieldItem: hasShieldItem ? shieldItem : null,
      rule: hasShieldItem ? targetRule : null,
      detectedCaptchaUrl: detectedCaptchaUrl,
    );
    if (captchaTargetUrl.isEmpty) return;

    final uri = Uri.tryParse(captchaTargetUrl);
    final host = uri?.host.toLowerCase() ?? '';
    final now = DateTime.now().millisecondsSinceEpoch;
    if (host.isNotEmpty && host == _lastPromptedCaptchaHost && (now - _lastPromptedCaptchaTime < 15000)) return;
    _lastPromptedCaptchaHost = host;
    _lastPromptedCaptchaTime = now;
    _isCaptchaPrompting = true;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) { _isCaptchaPrompting = false; return; }
      try {
        await HikerBrowserService.instance.openCaptchaModal(
          context, url: captchaTargetUrl, title: '源站安全人机验证', ruleTitle: targetRule.title,
          ua: HomeShieldBanner.resolveCaptchaUa(shieldItem: hasShieldItem ? shieldItem : null, rule: targetRule),
          onVerified: () { if (mounted) _refreshCurrentFrame(); },
        );
      } finally { _isCaptchaPrompting = false; }
    });
  }

  void _showItemContextMenu(RuleItem item) {
    HikerItemContextMenu.show(
      context: context,
      item: item,
      rule: _currentRule,
      onExecuteAction: _handleItemTap,
    );
  }

  void _handlePlayMedia(String streamUrl, String title) {
    HikerMediaRouter.openDetected(
      context,
      streamUrl,
      title: title,
      rule: _currentRule,
      detailUrl: _pageStack.lastOrNull?.targetUrl,
    );
  }

  void _handleItemTap(RuleItem item) {
    final rawUrl = (item.url ?? '').trim();
    final hasExecutableScript = rawUrl.contains('@lazyRule=') ||
        rawUrl.contains('lazyRule=') ||
        rawUrl.contains('@rule=');
    if (!hasExecutableScript &&
        (rawUrl == 'toast://请认真阅读以上内容' ||
            item.title.contains('秒后继续') ||
            item.title.contains('我同意以上要求'))) {
      final ruleVersion = _currentRule!.version;
      AppDatabase.instance.putVar('${_currentRule!.title}@first', ruleVersion);
      AppDatabase.instance.putVar('${_currentRule!.title}@firstopen', ruleVersion);
      AppDatabase.instance.clearRuleCache('${_currentRule!.id}_$_selectedFilterValue');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已确认使用条款，正在进入主页...'), duration: Duration(seconds: 1)),
      );
      _executeCurrentRule(filter: _selectedFilterValue, forceRefresh: true, purgeTransientSearch: true);
      return;
    }

    if (item.colType == ArticleColType.input && (rawUrl == 'hiker://empty' || rawUrl.isEmpty)) {
      final currentFrameItems = _pageStack.isNotEmpty ? _pageStack.last.items : const <RuleItem>[];
      final nextActionItem = currentFrameItems.cast<RuleItem?>().firstWhere(
        (it) {
          if (it == null || it == item) return false;
          final u = (it.url ?? '').trim();
          if (u.isEmpty || u == 'hiker://empty') return false;
          if (it.colType == ArticleColType.pic1Full || it.colType == ArticleColType.pic1Center) return false;
          return u.contains('@lazyRule=') || u.contains('@rule=') || u.contains('toast://') || u.startsWith('http');
        },
        orElse: () => null,
      );
      if (nextActionItem != null) {
        _handleItemTap(nextActionItem);
        return;
      }
    }

    final directFused = HomeDetailAggregationHelper.extractDirectFusedPayload(item);
    if (directFused != null) {
      _dispatchPlayVideoForItem(item, directFused, item.title);
      return;
    }

    final topFrame = _pageStack.isNotEmpty ? _pageStack.last : null;
    final dispatchItem = ComicContextHelper.prepareFrameClickItem(
      item: item,
      topFrame: topFrame,
      resolvedSeriesTitle: topFrame != null ? HomeInlinePlayerHost.resolveSeriesTitle(topFrame) : null,
      isFrameContext: _pageStack.length > 1,
    );
    final currentTargetUrl = topFrame?.targetUrl ?? _currentRule?.url;
    unawaited(PlayerLaunchGuard.runGuardedAction(
      () async {
        final tapGen = PlayerLaunchGuard.currentGeneration;
        await HikerActionDispatcher.dispatchClick(
          context: context, item: dispatchItem, rule: topFrame?.rule ?? _currentRule!,
          onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v), onRefresh: _refreshCurrentFrame,
          onBack: (refresh) {
            if (!mounted) return;
            if (_pageStack.length > 1) { _popFrame(); if (refresh) _refreshCurrentFrame(); } else if (refresh) { _refreshCurrentFrame(); }
          },
          onUpdateItems: (items) { if (mounted && _pageStack.isNotEmpty) _mutateState(() => _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: items)); },
          onReplaceSingleItem: (oldItem, newItem) {
            if (mounted && _pageStack.isNotEmpty) {
              final currentItems = List<RuleItem>.from(_pageStack.last.items);
              final idx = currentItems.indexWhere((it) => identical(it, oldItem) || (it.title == oldItem.title && it.url == oldItem.url));
              if (idx != -1) { currentItems[idx] = newItem; _mutateState(() => _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: currentItems)); }
            }
          },
          onUiAction: (action) { if (mounted && _pageStack.isNotEmpty) _enqueueHomeUiAction(action); },
          onForwardSubpage: (it, path, targetUrl, {inlineRule}) => _forwardToSubpage(it, path, targetUrl, inlineRule: inlineRule),
          onForwardDetail: (it, targetUrl, {inlineRule}) => _forwardToDetail(it, targetUrl, inlineRule: inlineRule),
          onSwitchRule: (ruleTitle, category) async {
            final target = await AppDatabase.instance.getRuleByTitle(ruleTitle);
            if (target != null && mounted) { _switchRule(target); if (category != null && category.isNotEmpty) _executeCurrentRule(filter: category); }
          },
          onPlayVideo: (url, title) { if (PlayerLaunchGuard.isCurrentGeneration(tapGen)) _dispatchPlayVideoForItem(dispatchItem, url, title); },
          currentUrl: currentTargetUrl, currentHtml: _jsEngine?.preloadedHtml, currentItems: topFrame?.items,
        );
      },
      dedupeKey: 'home:${item.title}:$rawUrl',
    ));
  }

  void _dispatchPlayVideoForItem(RuleItem item, String url, String title) {
    if (!context.mounted) return;
    final topFrame = _pageStack.isNotEmpty ? _pageStack.last : null;
    final frameRule = topFrame?.rule ?? _currentRule;
    final inlineReq = HomeDetailAggregationHelper.buildInlineRequestIfAllowed(
      rule: frameRule,
      topFrame: topFrame,
      item: item,
      url: url,
      title: title,
      isTv: DeviceProfile.isTv(context),
      stackDepth: _pageStack.length,
    );
    if (inlineReq != null && topFrame != null) {
      final wasAlreadyInline = _activeInlinePlayback?.frameSessionId == topFrame.sessionId;
      final wasAlreadyCinema = HomeInlinePlayerHost.isCinemaDetailFrame(
        frame: topFrame,
        items: topFrame.items,
        canPopStack: _pageStack.length > 1,
        isTv: DeviceProfile.isTv(context),
        hasActiveInlinePlayer: wasAlreadyInline,
      );
      _isResolvingAutoPlay = false;
      if (wasAlreadyInline && _inlineBridge.isAttached) {
        _inlineBridge.switchEpisode(
          inlineReq.initialEpisodeIndex,
          inlineReq.videoUrl,
          episodes: inlineReq.episodes,
          title: inlineReq.title,
          sourceUrl: inlineReq.sourceUrl,
        );
      }
      _mutateState(() => _activeInlinePlayback = inlineReq);
      if (!wasAlreadyInline && !wasAlreadyCinema) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _scrollController.hasClients && _scrollController.offset > 0) _scrollController.jumpTo(0);
        });
      }
      return;
    }

    final resolved = HomeDetailAggregationHelper.resolvePlayPayloadAndPlaylist(
      topFrame: topFrame,
      item: item,
      fallbackUrl: url,
      ruleTitle: frameRule?.title,
    );
    final isDetailFrame = topFrame?.entry == 'detail' || topFrame?.entry == 'sdetail' || _pageStack.length > 1;
    final seriesTitle = HomeInlinePlayerHost.resolveSeriesTitle(topFrame);
    final inlineRule = (isDetailFrame && (topFrame!.inlineRule ?? '').trim().isNotEmpty) ? topFrame.inlineRule : null;
    PlayerLaunchGuard.pushNamedVideoPlayer(
      context,
      arguments: {
        'videoUrl': resolved.effectiveUrl,
        if ((item.url ?? '').trim().isNotEmpty) 'sourceUrl': item.url,
        'title': HomeDetailAggregationHelper.formatTitle(topFrame, title, frameRule?.title),
        if (seriesTitle.isNotEmpty) 'seriesTitle': seriesTitle,
        'ruleTitle': frameRule?.title,
        'detailUrl': isDetailFrame ? topFrame!.targetUrl : item.url,
        if (inlineRule != null) 'detailInlineRule': inlineRule,
        if (HomeInlinePlayerHost.buildDetailExtra(topFrame, isDetailFrame) case final extra?) 'detailExtra': extra,
        if (resolved.episodes.isNotEmpty) 'episodes': resolved.episodes,
        if (resolved.episodes.isNotEmpty) 'initialEpisodeIndex': resolved.initialIndex,
      },
    );
  }

  Future<void> _showRulePickerSheet() async {
    await _refreshRulesList();
    if (!mounted) return;
    await HomeRulePickerSheet.show(
      context,
      rules: _rules,
      currentRule: _currentRule,
      onSelectRule: _switchRule,
      onOpenRulesManager: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (routeCtx) => RulesManagerPage(
              onRuleSelected: (rule) {
                SafeNavigator.safePop(routeCtx);
                _switchRule(rule);
              },
            ),
          ),
        );
      },
    );
  }

  /// 动态提取多维度分类 (支持海阔新式 @@ 规范与传统 area/year/sort 字段规范)
  List<FilterDimension> get _currentRuleFilterDimensions {
    if (_currentRule == null) return [];
    final rawNames = _currentRule!.className?.trim() ?? '';
    final rawUrls = _currentRule!.classUrl?.trim() ?? '';
    if (rawNames.isEmpty || rawUrls.isEmpty) return [];
    if (rawNames.contains('@@') || rawUrls.contains('@@')) {
      return FilterDimension.parseHikerDimensions(rawNames, rawUrls);
    }

    if (_currentRule!.sourceJson != null && _currentRule!.sourceJson!.isNotEmpty) {
      try {
        final rawMap = jsonDecode(_currentRule!.sourceJson!) as Map<String, dynamic>;
        final areaName = rawMap['area_name']?.toString().trim();
        final areaUrl = rawMap['area_url']?.toString().trim();
        final yearName = rawMap['year_name']?.toString().trim();
        final yearUrl = rawMap['year_url']?.toString().trim();
        final sortName = rawMap['sort_name']?.toString().trim();
        final sortUrl = rawMap['sort_url']?.toString().trim();

        final hasArea = areaName != null && areaName.isNotEmpty && areaUrl != null && areaUrl.isNotEmpty;
        final hasYear = yearName != null && yearName.isNotEmpty && yearUrl != null && yearUrl.isNotEmpty;
        final hasSort = sortName != null && sortName.isNotEmpty && sortUrl != null && sortUrl.isNotEmpty;

        if (hasArea || hasYear || hasSort) {
          return FilterDimension.parseClassicDimensions(
            classNames: rawNames,
            classUrls: rawUrls,
            areaNames: areaName,
            areaUrls: areaUrl,
            yearNames: yearName,
            yearUrls: yearUrl,
            sortNames: sortName,
            sortUrls: sortUrl,
          );
        }
      } catch (_) {}
    }
    return [];
  }

  /// 动态提取单维度分类
  List<FilterOption> get _currentRuleFilterOptions {
    if (_currentRule == null) return [];
    final rawNames = _currentRule!.className?.trim() ?? '';
    final rawUrls = _currentRule!.classUrl?.trim() ?? '';
    if (rawNames.isEmpty || rawUrls.isEmpty) return [];

    final names = rawNames.split('&');
    final urls = rawUrls.split('&');
    final count = names.length < urls.length ? names.length : urls.length;
    if (count == 0) return [];

    return List.generate(count, (i) => FilterOption(label: names[i].trim(), value: urls[i].trim()));
  }

  void _initCategorySelection() {
    final dims = _currentRuleFilterDimensions;
    if (dims.isNotEmpty) {
      _selectedFilterMap = {};
      for (final dim in dims) {
        if (dim.options.isNotEmpty) {
          _selectedFilterMap[dim.key] = dim.options.first.value;
        }
      }
      _selectedFilterValue = dims.map((d) => _selectedFilterMap[d.key] ?? '').join('*');
    } else {
      final opts = _currentRuleFilterOptions;
      _selectedFilterValue = opts.isNotEmpty ? opts.first.value : '';
      _selectedFilterMap.clear();
    }
  }

  void _onFilterSelected(FilterOption option) {
    if (_selectedFilterValue == option.value) return;
    _mutateState(() {
      _selectedFilterValue = option.value;
      _isRefreshing = true;
    });
    _executeCurrentRule(filter: option.value);
  }

  void _onMultiFilterChanged(Map<String, String> values) {
    final dims = _currentRuleFilterDimensions;
    final combined = dims.map((d) => values[d.key] ?? '').join('*');
    if (_selectedFilterValue == combined) return;
    _mutateState(() {
      _selectedFilterMap = Map.from(values);
      _selectedFilterValue = combined;
      _isRefreshing = true;
    });
    _executeCurrentRule(filter: combined);
  }

  /// 详情栈帧加载完成后按聚合模式与历史进度自动起播（保留完整多线载荷）
  Future<void> _maybeAutoPlayDetailFrame(String sessionId, List<RuleItem> items, {bool forceManual = false}) async {
    if (!mounted || _pageStack.isEmpty || _pageStack.last.sessionId != sessionId) return;
    final topFrame = _pageStack.last;
    await DetailAutoPlayResolver.dispatchHomeFrameAutoPlay(
      context: context, topFrame: topFrame, ruleTitle: topFrame.rule.title, items: items,
      isTv: DeviceProfile.isTv(context), forceManual: forceManual,
      hasActiveInlinePlayer: _hasActiveInlinePlayer, autoPlayedFrameIds: _autoPlayedFrameIds,
      detailExtra: HomeInlinePlayerHost.buildDetailExtra(topFrame, true),
      isCurrentFrameActive: () => mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == sessionId,
      onStartInline: (req) => _mutateState(() => _activeInlinePlayback = req),
      onPlayerReturned: () => _detailResumeTracker.invalidate(sessionId, () { if (mounted) _mutateState(() {}); }),
    );
  }
}
