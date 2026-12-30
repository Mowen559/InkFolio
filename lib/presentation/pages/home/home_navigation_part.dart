part of '../home_page.dart';

/// 主视口页面转发、二级子页/详情/搜索栈帧调度与刷新切片
extension _HomeNavigationPart on _HomePageState {
  void _recordAndResetScrollForNewFrame() {
    _focusMemory.capture();
    if (_pageStack.isNotEmpty && _scrollController.hasClients) {
      _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(scrollOffset: _scrollController.offset);
      if (_scrollController.offset > 0) _scrollController.jumpTo(0);
    }
  }

  void _scheduleAsyncFrameTabExtract(String sessionId) {
    if (_pageStack.isEmpty) return;
    final top = _pageStack.last;
    if (!AppSettings.instance.isAggregationEnabledForRule(top.rule.title)) return;
    if (_tabProbingFrameIds.contains(sessionId)) return;
    if (top.sessionId != sessionId || top.isLoading || top.multiLineData != null) return;
    if (!MultiLineTabExtractor.detectTabLineControls(top.items).hasTabLines) return;
    _tabProbingFrameIds.add(sessionId);
    _asyncFrameTabTimer?.cancel();
    _asyncFrameTabTimer = Timer(const Duration(milliseconds: 50), () async {
      try {
        if (!mounted || _pageStack.isEmpty || _pageStack.last.sessionId != sessionId) return;
        final currentTop = _pageStack.last;
        if (currentTop.multiLineData != null) return;
        final payload = await HomeDetailAggregationHelper.extractForFrame(
          rule: currentTop.rule, frame: currentTop, items: currentTop.items,
          detailCode: currentTop.resolvedCode ?? currentTop.inlineRule, preloadedHtml: currentTop.parentHtml,
          isCancelled: () => !mounted || _pageStack.isEmpty || _pageStack.last.sessionId != sessionId,
        );
        if (!mounted || _pageStack.isEmpty || _pageStack.last.sessionId != sessionId) return;
        if (payload != null && payload.isValid) {
          final updatedFrame = _pageStack.last.copyWith(multiLineData: payload);
          final warmed = HomeDetailAggregationHelper.prewarmFrameViewport(
            frame: updatedFrame, rule: updatedFrame.rule,
            isFullscreenWebview: HomeInlinePlayerHost.isFullscreenWebviewFrame(updatedFrame, updatedFrame.items),
          );
          _mutateState(() {
            _pageStack[_pageStack.length - 1] = updatedFrame;
            final curReq = _activeInlinePlayback;
            if (curReq != null && curReq.frameSessionId == sessionId && warmed != null && warmed.fusedEpisodes.isNotEmpty) {
              final mergedEps = warmed.fusedEpisodes.map((f) => <String, String>{
                'title': f.displayTitle, 'url': f.toFusedPlaybackPayload(),
                'primaryUrl': f.primaryUrl, 'lineCount': f.lineCount.toString(),
              }).toList();
              _activeInlinePlayback = curReq.copyWithEpisode(
                videoUrl: curReq.videoUrl, sourceUrl: curReq.sourceUrl, title: curReq.title,
                episodes: mergedEps, initialEpisodeIndex: curReq.initialEpisodeIndex,
              );
            }
          });
          if (!_hasActiveInlinePlayer &&
              HomeDetailResumeHelper.canAutoPlayHomeDetail(_pageStack.last, _pageStack.last.items, _pageStack.last.rule.title)) {
            _maybeAutoPlayDetailFrame(sessionId, _pageStack.last.items);
          }
        }
      } finally {
        _tabProbingFrameIds.remove(sessionId);
        if (mounted) _mutateState(() {});
      }
    });
  }

  (String, String?) _extractEffectiveUrlAndRule(String targetUrl, String? inlineRule) {
    String effectiveTargetUrl = targetUrl;
    String? effectiveInlineRule = inlineRule;
    if (effectiveTargetUrl.contains('@rule=')) {
      final parts = effectiveTargetUrl.split('@rule=');
      effectiveTargetUrl = parts[0].trim();
      if ((effectiveInlineRule == null || effectiveInlineRule.isEmpty) && parts.length > 1) {
        effectiveInlineRule = parts.sublist(1).join('@rule=').trim();
      }
    }
    return (effectiveTargetUrl, effectiveInlineRule);
  }

  void _attachFrameEngineCallbacks(
    HikerIsolateRunner engine,
    PageFrame frame, {
    required String entry,
    String? path,
    required VoidCallback onRefreshFrame,
  }) {
    engine.onPageTitleChanged = (newTitle) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        _mutateState(() => _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(pageTitle: newTitle));
      }
    };
    engine.onInitialResult = (initialItems) {
      if (!mounted || _pageStack.isEmpty || _pageStack.last.sessionId != frame.sessionId) return;
      final top = _pageStack.last;
      final holdAgg = HomeDetailAggregationHelper.shouldHoldDetailLoadingForAggregation(
        rule: top.rule, frame: top, isFullscreenWebview: HomeInlinePlayerHost.isFullscreenWebviewFrame(top, initialItems),
      );
      final displayable = RuleItemFilter.filterDisplayItems(
        items: initialItems, isRootHome: false,
        hideRuleSearch: AppSettings.instance.isHideRuleSearchInputForRule(top.rule.title), entry: entry, path: path,
      );
      final clearLoading = !holdAgg && displayable.isNotEmpty;
      _mutateState(() {
        _pageStack[_pageStack.length - 1] = top.copyWith(items: initialItems, isLoading: !clearLoading);
        if (clearLoading) _isLoading = false;
      });
    };
    engine.onRefresh = () {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        onRefreshFrame();
      }
    };
    engine.onUiAction = (action) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        final updated = HikerUiActions.applyActions(_pageStack.last.items, [action]);
        _mutateState(() => _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: updated));
        _scheduleAsyncFrameTabExtract(frame.sessionId);
      }
    };
    engine.onBack = (refresh) {
      if (mounted && _pageStack.length > 1) {
        _popFrame();
        if (refresh) _refreshCurrentFrame();
      }
    };
  }

  Future<String> _resolveSubpageCode(
    HikerIsolateRunner engine,
    HikerRule rule,
    String path,
    String? inlineRule,
  ) async {
    String code = '';
    if (inlineRule != null && inlineRule.trim().isNotEmpty) {
      code = HikerJsEngine.cleanJsCodePrefix(inlineRule);
    }
    if (code.isEmpty) {
      final subPageInfo = await engine.getSubPage(path);
      code = subPageInfo?['rule']?.toString() ?? (await engine.getSubPageRule(path)) ?? '';
    }
    if (code.isEmpty && rule.pages != null) {
      try {
        final pagesList = jsonDecode(rule.pages!);
        if (pagesList is List) {
          for (final p in pagesList) {
            if (p is Map && (p['path'] == path || p['name'] == path)) {
              code = p['rule']?.toString() ?? '';
              break;
            }
          }
        }
      } catch (_) {}
    }
    return code;
  }

  Future<String> _resolveDetailCode(
    HikerIsolateRunner engine,
    HikerRule rule,
    String targetUrl,
    String? inlineRule,
  ) async {
    String code = '';
    if (inlineRule != null && inlineRule.trim().isNotEmpty) {
      code = HikerJsEngine.cleanJsCodePrefix(inlineRule);
    }
    if (code.isEmpty && targetUrl.startsWith('hiker://page/')) {
      final path = targetUrl.replaceFirst(RegExp(r'^hiker:\/\/page\/'), '').split('?')[0].split('#')[0].trim();
      code = (await engine.getSubPageRule(path)) ?? '';
    }
    if (code.isEmpty) code = rule.detailFindRule ?? '';
    if (code.isEmpty) {
      code = (await engine.getSubPageRule('erji')) ?? (await engine.getSubPageRule('二级')) ?? (await engine.getSubPageRule('detail')) ?? '';
    }
    if (code.isEmpty && rule.pages != null) {
      try {
        final pagesList = jsonDecode(rule.pages!);
        if (pagesList is List) {
          for (final p in pagesList.whereType<Map>()) {
            final pName = p['name']?.toString() ?? '', pPath = p['path']?.toString() ?? '';
            if (pName.contains('二级') || pName.contains('详情') || pPath == 'erji' || pPath == 'detail') {
              code = p['rule']?.toString() ?? '';
              if (code.isNotEmpty) break;
            }
          }
        }
      } catch (_) {}
    }
    return code;
  }

  Future<void> _executeFrameSandbox({
    required PageFrame targetFrame,
    required String targetUrl,
    required Map<String, dynamic>? pageParams,
    required String entry,
    String? path,
    required VoidCallback onRefreshFrame,
    required Future<String> Function(HikerIsolateRunner engine) resolveCode,
    required VoidCallback onEmptyCode,
  }) async {
    final engine = HikerIsolateRunner.acquire(rule: targetFrame.rule);
    _attachFrameEngineCallbacks(engine, targetFrame, entry: entry, path: path, onRefreshFrame: onRefreshFrame);

    try {
      await engine.initSandbox(currentUrl: targetUrl, page: 1, input: targetUrl, initialPageParams: pageParams);
      final code = await resolveCode(engine);
      if (code.isEmpty) { onEmptyCode(); return; }

      final resultItems = await engine.executeCode(code);
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == targetFrame.sessionId) {
        final currentItems = _pageStack.last.items;
        final finalItems = resultItems.isNotEmpty ? resultItems : currentItems;
        final frameRule = _pageStack.last.rule;
        final cachedPayload = await HomeDetailAggregationHelper.extractCachedForFrame(
          rule: frameRule, frame: _pageStack.last, items: finalItems, existingEngine: engine,
        );
        if (!mounted || _pageStack.isEmpty || _pageStack.last.sessionId != targetFrame.sessionId) return;
        final nextFrame = _pageStack.last.copyWith(
          items: finalItems, pageParams: engine.pageParams, parentHtml: engine.preloadedHtml,
          resolvedCode: code, isLoading: false, varRevision: IsolateAssetsAndStorage.variableWriteRevision, multiLineData: cachedPayload,
        );
        final isFs = HomeInlinePlayerHost.isFullscreenWebviewFrame(nextFrame, finalItems);
        final warmed = HomeDetailAggregationHelper.prewarmFrameViewport(
          frame: nextFrame, rule: frameRule, isFullscreenWebview: isFs,
        );
        final preReq = isFs ? null : await DetailAutoPlayResolver.tryPreResolveHomeFrameRequest(
          frame: nextFrame, isTv: DeviceProfile.isTv(context), hasActiveInlinePlayer: _hasActiveInlinePlayer,
          autoPlayedFrameIds: _autoPlayedFrameIds, detailExtra: HomeInlinePlayerHost.buildDetailExtra(nextFrame, true),
          precomputedFusedEpisodes: warmed?.fusedEpisodes,
        );
        if (!mounted || _pageStack.isEmpty || _pageStack.last.sessionId != targetFrame.sessionId) return;
        _mutateState(() {
          _pageStack[_pageStack.length - 1] = nextFrame;
          _isLoading = false;
          if (preReq != null && !_hasActiveInlinePlayer) _activeInlinePlayback = preReq;
        });
        if (preReq == null && HomeDetailResumeHelper.canAutoPlayHomeDetail(_pageStack.last, finalItems, nextFrame.rule.title)) {
          _maybeAutoPlayDetailFrame(targetFrame.sessionId, finalItems);
        }
        if (cachedPayload == null) _scheduleAsyncFrameTabExtract(targetFrame.sessionId);
      }
    } catch (e) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == targetFrame.sessionId) {
        _mutateState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            isLoading: false,
            errorMessage: e.toString(),
          );
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    } finally {
      engine.recycleOrDispose();
    }
  }

  /// 转发至子页面 (hiker://page/{path})
  Future<void> _forwardToSubpage(RuleItem item, String path, String targetUrl, {String? inlineRule}) async {
    if (_currentRule == null) return;
    final (effectiveUrl, effectiveInline) = _extractEffectiveUrlAndRule(targetUrl, inlineRule);
    final lockKey = 'frame_sub:${_currentRule!.id}:$path:$effectiveUrl';
    await SafeNavigator.runWithNavLock<void>(lockKey, () async {
      final top = _pageStack.isNotEmpty ? _pageStack.last : null;
      if (top != null && top.entry == 'subpage' && top.rule.id == _currentRule!.id && top.subpagePath == path && top.targetUrl == effectiveUrl) {
        await _refreshSubpageFrame(top);
        return;
      }
      if (_hasActiveInlinePlayer) _inlineBridge.pause();
      _recordAndResetScrollForNewFrame();
      final pageParams = HikerActionDispatcher.extractPageParams(item, effectiveUrl, top?.pageParams);
      final pageTitle = HikerActionDispatcher.resolvePageTitle(item, path, targetUrl: effectiveUrl, rule: _currentRule, subpagePath: path, defaultLabel: '子页面');
      final targetRes = await DslHikerInteropHelper.resolveSubpageTarget(context, fallbackRule: _currentRule!, subpageUrl: effectiveUrl, cleanPath: path, fallbackTitle: pageTitle);
      if (targetRes.forwardedToDeepApp || !mounted) return;
      final subpageFrame = PageFrame(
        sessionId: 'subpage_${DateTime.now().millisecondsSinceEpoch}',
        rule: targetRes.effectiveRule, entry: 'subpage', targetUrl: effectiveUrl, inlineRule: effectiveInline,
        pageTitle: pageTitle, subpagePath: path, parentItem: item, pageParams: pageParams, items: const [], isLoading: true,
      );
      _mutateState(() { _pageStack.add(subpageFrame); _isLoading = true; _errorMessage = null; });
      final sandboxUrl = HikerActionDispatcher.resolveSubpageExecutionUrl(effectiveUrl, item);
      await _executeFrameSandbox(
        targetFrame: subpageFrame, targetUrl: sandboxUrl, pageParams: pageParams, entry: 'subpage', path: path,
        onRefreshFrame: () => _refreshSubpageFrame(_pageStack.last),
        resolveCode: (engine) => _resolveSubpageCode(engine, subpageFrame.rule, path, effectiveInline),
        onEmptyCode: () => throw Exception('子页面 [$path] 未配置执行脚本'),
      );
    });
  }

  /// 转发至影视二级详情选集页 (Detail In-Viewport)
  Future<void> _forwardToDetail(RuleItem item, String targetUrl, {String? inlineRule}) async {
    if (_currentRule == null) return;
    final (effectiveUrl, effectiveInline) = _extractEffectiveUrlAndRule(targetUrl, inlineRule);
    final lockKey = 'frame_detail:${_currentRule!.id}:$effectiveUrl';
    await SafeNavigator.runWithNavLock<void>(lockKey, () async {
      final top = _pageStack.isNotEmpty ? _pageStack.last : null;
      if (top != null && top.entry == 'detail' && top.rule.id == _currentRule!.id && top.targetUrl == effectiveUrl) {
        await _refreshDetailFrame(top);
        return;
      }
      if (_hasActiveInlinePlayer) _inlineBridge.pause();
      _recordAndResetScrollForNewFrame();
      final pageParams = HikerActionDispatcher.extractPageParams(item, effectiveUrl, top?.pageParams);
      final detailFrame = PageFrame(
        sessionId: 'detail_${DateTime.now().millisecondsSinceEpoch}',
        rule: _currentRule!, entry: 'detail', targetUrl: effectiveUrl, inlineRule: effectiveInline,
        pageTitle: HikerActionDispatcher.resolvePageTitle(item, effectiveUrl, targetUrl: effectiveUrl, rule: _currentRule, defaultLabel: '详情页'),
        parentItem: item, pageParams: pageParams, items: const [], isLoading: true,
      );
      _mutateState(() { _pageStack.add(detailFrame); _isLoading = true; _errorMessage = null; });
      await _executeFrameSandbox(
        targetFrame: detailFrame, targetUrl: effectiveUrl, pageParams: pageParams, entry: 'detail',
        onRefreshFrame: () => _refreshDetailFrame(_pageStack.last),
        resolveCode: (engine) => _resolveDetailCode(engine, detailFrame.rule, effectiveUrl, effectiveInline),
        onEmptyCode: () { _popFrame(); _handlePlayMedia(effectiveUrl, item.title); },
      );
    });
  }

  /// 原地刷新子页面栈帧 (不新增栈深度)
  Future<void> _refreshSubpageFrame(PageFrame frame) async {
    if (frame.subpagePath == null) return;
    final path = frame.subpagePath!;

    _mutateState(() {
      _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(isLoading: true);
      _isLoading = true;
      _errorMessage = null;
    });

    final pageParams = frame.pageParams ?? HikerActionDispatcher.extractPageParams(frame.parentItem, frame.targetUrl);
    final sandboxUrl = HikerActionDispatcher.resolveSubpageExecutionUrl(frame.targetUrl, frame.parentItem);
    await _executeFrameSandbox(
      targetFrame: frame,
      targetUrl: sandboxUrl,
      pageParams: pageParams,
      entry: 'subpage',
      path: path,
      onRefreshFrame: () => _refreshSubpageFrame(_pageStack.last),
      resolveCode: (engine) => _resolveSubpageCode(engine, frame.rule, path, frame.inlineRule),
      onEmptyCode: () => throw Exception('子页面 [$path] 未配置执行脚本'),
    );
  }

  /// 原地刷新影视详情选集栈帧
  Future<void> _refreshDetailFrame(PageFrame frame) async {
    _mutateState(() {
      _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(isLoading: true);
      _isLoading = true;
      _errorMessage = null;
    });
    final pageParams = frame.pageParams ?? HikerActionDispatcher.extractPageParams(frame.parentItem, frame.targetUrl);
    final sandboxUrl = HikerActionDispatcher.resolveSubpageExecutionUrl(frame.targetUrl, frame.parentItem);
    await _executeFrameSandbox(
      targetFrame: frame, targetUrl: sandboxUrl, pageParams: pageParams, entry: 'detail',
      onRefreshFrame: () => _refreshDetailFrame(_pageStack.last),
      resolveCode: (engine) => _resolveDetailCode(engine, frame.rule, frame.targetUrl, frame.inlineRule),
      onEmptyCode: () { _popFrame(); _handlePlayMedia(frame.targetUrl, frame.pageTitle); },
    );
  }

  /// 智能刷新当前视口栈帧 (多级子页面感知，返回 Future 便于切线等动作等待实际刷新完成)
  Future<void> _refreshCurrentFrame() async {
    if (!mounted) return;
    if (_pageStack.length > 1) {
      final top = _pageStack.last;
      if (top.entry == 'subpage' && top.subpagePath != null) {
        await _refreshSubpageFrame(top);
        return;
      } else if (top.entry == 'detail') {
        await _refreshDetailFrame(top);
        return;
      } else if (top.entry == 'search' && (top.searchKeyword ?? '').isNotEmpty) {
        await _refreshSearchFrame(top);
        return;
      }
    }
    await _executeCurrentRule(filter: _selectedFilterValue, forceRefresh: true);
  }

  /// 原地刷新规则内搜索结果栈帧
  Future<void> _refreshSearchFrame(PageFrame frame) async {
    if (_currentRule == null) return;
    final kw = frame.searchKeyword ?? '';
    if (kw.isEmpty) return;

    _mutateState(() {
      _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(isLoading: true);
      _isLoading = true;
      _errorMessage = null;
    });
    final engine = HikerIsolateRunner(rule: _currentRule!);
    try {
      String searchUrl = (_currentRule!.searchUrl ?? '').trim();
      if (searchUrl.contains('**')) {
        searchUrl = searchUrl.replaceAll('**', Uri.encodeComponent(kw));
      }
      if (searchUrl.contains('fypage')) {
        searchUrl = searchUrl.replaceAll('fypage', '1');
      }
      if (searchUrl.isEmpty) {
        searchUrl = _currentRule!.url;
      }
      await engine.initSandbox(
        currentUrl: searchUrl,
        page: 1,
        input: kw,
        keyword: kw,
        myType: 'search',
      );

      String searchFind = (_currentRule!.searchFind ?? '').trim();
      if (searchFind.isEmpty) {
        if (searchUrl.startsWith('hiker://page/')) {
          final subPath = searchUrl.replaceFirst(RegExp(r'^hiker:\/\/page\/'), '').split('?')[0].split('#')[0].trim();
          searchFind = (await engine.getSubPageRule(subPath)) ?? '';
        }
        if (searchFind.isEmpty && (_currentRule!.findRule ?? '').trim().isNotEmpty) searchFind = _currentRule!.findRule!.trim();
      }

      final resultItems = searchFind.isNotEmpty ? await engine.executeCode(searchFind) : <RuleItem>[];
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        _mutateState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(
            items: resultItems,
            pageParams: engine.pageParams,
          );
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted && _pageStack.isNotEmpty && _pageStack.last.sessionId == frame.sessionId) {
        _mutateState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    } finally {
      engine.recycleOrDispose();
    }
  }

  void _refreshFrameIfVariablesChanged() {
    if (_pageStack.isEmpty) return;
    if (_pageStack.last.varRevision == IsolateAssetsAndStorage.variableWriteRevision) return;
    if (_pageStack.length == 1 && _currentRule != null) {
      unawaited(AppDatabase.instance.clearRuleCache('${_currentRule!.id}_$_selectedFilterValue'));
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _refreshCurrentFrame();
    });
  }

  /// 弹出当前视口栈顶，退回上一层视口，并在子页变更过规则变量时静默刷新
  void _popFrame() {
    _focusMemory.capture();
    if (_pageStack.length <= 1) return;
    _mutateState(() {
      final popped = _pageStack.removeLast();
      _autoPlayedFrameIds.remove(popped.sessionId);
      _tabProbingFrameIds.remove(popped.sessionId);
      _asyncFrameTabTimer?.cancel();
      _isResolvingAutoPlay = false;
      if (_activeInlinePlayback?.frameSessionId == popped.sessionId) {
        _inlineBridge.pause();
        _activeInlinePlayback = null;
      }
      _isLoading = _pageStack.last.isLoading;
      _errorMessage = _pageStack.last.errorMessage;
    });

    if (_pageStack.isNotEmpty) {
      final prevScroll = _pageStack.last.scrollOffset;
      final restoredFrame = _pageStack.last.sessionId;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !DeviceProfile.isTv(context) && _pageStack.isNotEmpty && _pageStack.last.sessionId == restoredFrame && _scrollController.hasClients && prevScroll > 0) {
          _scrollController.jumpTo(prevScroll.clamp(0, _scrollController.position.maxScrollExtent));
        }
      });
      _refreshFrameIfVariablesChanged();
    }
  }

  /// 一键回到规则根首页栈帧，并在变量变更后自动失效缓存刷新
  void _popToRootFrame() {
    if (_pageStack.length <= 1) return;
    if (_hasActiveInlinePlayer) _inlineBridge.pause();
    _mutateState(() {
      _activeInlinePlayback = null;
      while (_pageStack.length > 1) {
        _pageStack.removeLast();
      }
      _isLoading = _pageStack.isNotEmpty ? _pageStack.last.isLoading : false;
      _errorMessage = _pageStack.isNotEmpty ? _pageStack.last.errorMessage : null;
    });
    _refreshFrameIfVariablesChanged();
  }
}
