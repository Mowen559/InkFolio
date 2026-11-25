part of '../home_page.dart';

/// 首页规则分类解析、SWR 缓存执行、自动分页与自建分页流式加载切片
extension _HomeExecutionPart on _HomePageState {
  /// 判断当前规则是否具备外壳自动分页能力 (url 或 classUrl 声明了 fypage 占位符)
  bool get _currentRuleSupportsPaging {
    final rule = _currentRule;
    if (rule == null) return false;
    return rule.url.contains('fypage') || (rule.classUrl ?? '').contains('fypage');
  }

  /// 从当前展示条目末尾智能识别是否存在规则自建的“下一页”分页按钮
  RuleItem? _findNextPageItem(List<RuleItem> items) {
    if (items.isEmpty) return null;
    final searchWindow = items.length > 8 ? items.sublist(items.length - 8) : items;
    for (final it in searchWindow.reversed) {
      final title = it.title.trim();
      final isPageButton = it.colType == ArticleColType.scrollButton ||
          it.colType == ArticleColType.flexButton ||
          it.colType == ArticleColType.text1 ||
          it.colType == ArticleColType.text2;
      if (isPageButton && (title.contains('下一页') || title.toLowerCase().contains('next page'))) {
        final url = (it.url ?? '').trim();
        if (url.isNotEmpty && url != 'hiker://empty') {
          return it;
        }
      }
    }
    return null;
  }

  bool _isTransientCacheItems(List<RuleItem> items) {
    return items.any((it) =>
        it.title.contains('秒后继续') ||
        it.url == 'toast://请认真阅读以上内容' ||
        it.title.contains('规则执行异常') ||
        it.title == '暂无内容' ||
        it.title.contains('Python 爬虫执行失败') ||
        it.title.contains('运行异常'));
  }

  /// 规则首页执行与加载 (构建或重置栈底首页栈帧)
  Future<void> _executeCurrentRule({
    String? filter,
    bool forceRefresh = false,
    bool isUserInitiated = true,
  }) async {
    final targetRule = _currentRule;
    if (targetRule == null) return;

    final activeCate = filter ?? _selectedFilterValue;
    final now = DateTime.now();

    if (_lastExecutionTime != null && now.difference(_lastExecutionTime!).inMilliseconds < 300) {
      if (_activeExecutingRuleId == targetRule.id && _activeExecutingCate == activeCate) {
        return;
      }
    }

    if (_isExecutingRule && !forceRefresh && _activeExecutingRuleId == targetRule.id && _activeExecutingCate == activeCate) {
      return;
    }

    _lastExecutionTime = now;
    _activeExecutingRuleId = targetRule.id;
    _activeExecutingCate = activeCate;
    final int myEpoch = ++_executionEpoch;
    _isExecutingRule = true;

    final cacheKey = '${targetRule.id}_$activeCate';
    final ruleFingerprint = targetRule.computeFingerprint();

    bool hasRenderedFromCache = false;
    if (!forceRefresh) {
      final cachedRecord = await AppDatabase.instance.getRuleCache(
        cacheKey,
        expectedFingerprint: ruleFingerprint,
      );
      if (myEpoch != _executionEpoch || !mounted) return;
      if (cachedRecord != null && cachedRecord['items_json'] != null) {
        try {
          final rawList = jsonDecode(cachedRecord['items_json'] as String) as List;
          final cachedItems = rawList.map((e) => RuleItem.fromJson(Map<String, dynamic>.from(e))).toList();
          final duplicateInputs = cachedItems.where((it) => it.colType == ArticleColType.input).length > 1;
          if (_isTransientCacheItems(cachedItems) || duplicateInputs) {
            await AppDatabase.instance.clearRuleCache(cacheKey);
          } else if (cachedItems.isNotEmpty && mounted) {
            _mutateState(() {
              _currentPage = 1;
              _hasMore = true;
              _setOrUpdateHomeFrame(cachedItems, activeCate);
              _isLoading = false;
              _errorMessage = null;
            });
            hasRenderedFromCache = true;
          }
        } catch (_) {}
      }
    }

    if (myEpoch != _executionEpoch || !mounted) return;
    final hasExistingContent = _pageStack.isNotEmpty && _pageStack.first.items.isNotEmpty;

    if (!hasRenderedFromCache) {
      _mutateState(() {
        if (hasExistingContent) {
          _isRefreshing = true;
        } else {
          _isLoading = true;
        }
        _errorMessage = null;
      });
    }

    if (forceRefresh) {
      unawaited(_jsEngine?.dispatchLifecycleEvent('onRefresh'));
    } else {
      unawaited(_jsEngine?.dispatchLifecycleEvent('onClose'));
    }
    _jsEngine?.dispose();

    final engine = HikerIsolateRunner(rule: targetRule);
    _jsEngine = engine;
    _wireHomeEngineCallbacks(engine, activeCate, myEpoch);

    try {
      final (targetUrl, primaryCate) = _resolveHomeTargetUrl(targetRule, activeCate, filter);
      await engine.initSandbox(
        currentUrl: targetUrl,
        page: 1,
        input: targetUrl,
        myCate: primaryCate,
      );

      if (myEpoch != _executionEpoch || !mounted) return;

      final items = await engine.executeHome();
      if (myEpoch != _executionEpoch || !mounted) return;

      if (items.isEmpty) {
        await _handleEmptyHomeResult(targetRule, cacheKey, activeCate, engine.detectedCaptchaUrl, hasExistingContent);
        return;
      }

      _mutateState(() {
        _currentPage = 1;
        _hasMore = true;
        _setOrUpdateHomeFrame(items, activeCate);
        _isLoading = false;
        _isRefreshing = false;
      });
      debugPrint('[HomePage][Epoch $myEpoch][${targetRule.title}] 规则执行成功完成，渲染 ${items.length} 个条目');

      _persistHomeCacheSnapshot(targetRule, cacheKey, ruleFingerprint, items);
      _checkAndAutoPromptCaptcha(targetRule, items, engine.detectedCaptchaUrl);
    } catch (e) {
      if (engine.detectedCaptchaUrl != null && engine.detectedCaptchaUrl!.isNotEmpty) {
        _checkAndAutoPromptCaptcha(targetRule, const [], engine.detectedCaptchaUrl);
      }
      _handleHomeExecutionError(e, targetRule, hasRenderedFromCache, myEpoch);
    } finally {
      _isExecutingRule = false;
      _activeExecutingRuleId = null;
      _activeExecutingCate = null;
      if (myEpoch != _executionEpoch) {
        engine.dispose();
      }
    }
  }

  void _wireHomeEngineCallbacks(HikerIsolateRunner engine, String activeCate, int myEpoch) {
    engine.onInitialResult = (initialItems) {
      if (mounted && myEpoch == _executionEpoch) {
        _mutateState(() {
          _currentPage = 1;
          _hasMore = true;
          _setOrUpdateHomeFrame(initialItems, activeCate);
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    };
    engine.onUiAction = (action) {
      if (mounted && myEpoch == _executionEpoch && _pageStack.isNotEmpty) {
        final updatedItems = HikerUiActions.applyActions(_pageStack.last.items, [action]);
        _mutateState(() {
          _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: updatedItems);
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    };
    engine.onRefresh = () {
      if (!mounted || myEpoch != _executionEpoch) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_isExecutingRule && myEpoch == _executionEpoch) {
          _executeCurrentRule(
            filter: _selectedFilterValue,
            forceRefresh: true,
            isUserInitiated: false,
          );
        }
      });
    };
  }

  (String, String) _resolveHomeTargetUrl(HikerRule targetRule, String activeCate, String? filter) {
    String defaultCate = '';
    if (targetRule.classUrl != null && targetRule.classUrl!.isNotEmpty) {
      final parts = targetRule.classUrl!.split('@@')[0].split('&');
      if (parts.isNotEmpty) defaultCate = parts[0].trim();
    }
    final filterSelection = HikerUrlResolver.resolveFilterSelection(
      fallbackFilter: activeCate,
      selectedMap: (filter == null || filter == _selectedFilterValue) ? _selectedFilterMap : const {},
      defaultCategory: defaultCate,
    );
    final targetUrl = HikerUrlResolver.resolveHikerUrl(
      targetRule.url,
      page: 1,
      category: filterSelection.category,
      allFilter: filterSelection.allFilter,
      defaultCategory: defaultCate,
      extraParams: filterSelection.extraParams,
    );
    return (targetUrl, filterSelection.category);
  }

  Future<void> _handleEmptyHomeResult(
    HikerRule targetRule,
    String cacheKey,
    String activeCate,
    String? detectedCaptchaUrl,
    bool hasExistingContent,
  ) async {
    if (detectedCaptchaUrl != null && detectedCaptchaUrl.isNotEmpty) {
      _checkAndAutoPromptCaptcha(targetRule, const [], detectedCaptchaUrl);
    }
    final cachedRecord = await AppDatabase.instance.getRuleCache(cacheKey);
    if (cachedRecord != null && cachedRecord['items_json'] != null) {
      try {
        final rawList = jsonDecode(cachedRecord['items_json'] as String) as List;
        final cachedItems = rawList.map((e) => RuleItem.fromJson(Map<String, dynamic>.from(e))).toList();
        if (cachedItems.isNotEmpty && mounted) {
          _mutateState(() {
            _currentPage = 1;
            _hasMore = true;
            _setOrUpdateHomeFrame(cachedItems, activeCate);
            _isLoading = false;
            _isRefreshing = false;
          });
          return;
        }
      } catch (_) {}
    }
    if (hasExistingContent) {
      _mutateState(() {
        _isLoading = false;
        _isRefreshing = false;
      });
      return;
    }
    _mutateState(() {
      _currentPage = 1;
      _hasMore = true;
      _setOrUpdateHomeFrame(const [], activeCate);
      _isLoading = false;
      _isRefreshing = false;
    });
  }

  void _persistHomeCacheSnapshot(
    HikerRule targetRule,
    String cacheKey,
    String ruleFingerprint,
    List<RuleItem> items,
  ) {
    final currentSnapshot = _pageStack.isNotEmpty ? _pageStack.first.items : items;
    if (currentSnapshot.isEmpty || _isTransientCacheItems(currentSnapshot)) return;

    final itemsJson = jsonEncode(currentSnapshot.map((e) => e.toJson()).toList());
    unawaited(() async {
      try {
        await AppDatabase.instance.saveRuleCache(
          cacheKey,
          targetRule.title,
          itemsJson,
          fingerprint: ruleFingerprint,
        );
      } catch (cacheErr) {
        debugPrint('[HomePage] 写入 L1 缓存异常 (静默降级): $cacheErr');
      }
    }());
  }

  void _handleHomeExecutionError(
    Object e,
    HikerRule targetRule,
    bool hasRenderedFromCache,
    int myEpoch,
  ) {
    if (!mounted || myEpoch != _executionEpoch) return;
    if (!hasRenderedFromCache) {
      _mutateState(() {
        _errorMessage = e.toString();
        _isLoading = false;
        _isRefreshing = false;
      });
    } else {
      _mutateState(() {
        _isLoading = false;
        _isRefreshing = false;
      });
      debugPrint('[HomePage][${targetRule.title}] SWR 后台异步更新异常: $e');
      try {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('后台更新未完成 ($e)，当前展示本地快照'),
            duration: const Duration(seconds: 3),
            action: SnackBarAction(
              label: '重试',
              onPressed: () => _executeCurrentRule(forceRefresh: true),
            ),
          ),
        );
      } catch (_) {}
    }
  }

  /// 设置或就地刷新栈底首页栈帧
  void _setOrUpdateHomeFrame(List<RuleItem> items, String activeCate) {
    final homeFrame = PageFrame(
      sessionId: 'home_${_currentRule!.id}',
      rule: _currentRule!,
      entry: 'home',
      targetUrl: _currentRule!.url,
      pageTitle: _currentRule!.title,
      items: items,
      selectedCategory: activeCate,
      pageParams: _jsEngine?.rule.id == _currentRule?.id ? _jsEngine?.pageParams : null,
    );
    if (_pageStack.isEmpty) {
      _pageStack.add(homeFrame);
    } else {
      _pageStack[0] = homeFrame;
    }
  }

  /// 海阔规范分页加载更多 (滚动触底触发)
  Future<void> _loadMore() async {
    if (_isLoadingMore || !_hasMore || !_currentRuleSupportsPaging || _currentRule == null || _pageStack.isEmpty) {
      return;
    }

    final targetFrame = _pageStack.first;
    final nextPage = _currentPage + 1;
    _mutateState(() => _isLoadingMore = true);

    try {
      final activeCate = _selectedFilterValue;
      String defaultCate = '';
      if (_currentRule!.classUrl != null && _currentRule!.classUrl!.isNotEmpty) {
        final parts = _currentRule!.classUrl!.split('@@')[0].split('&');
        if (parts.isNotEmpty) defaultCate = parts[0].trim();
      }
      final filterSelection = HikerUrlResolver.resolveFilterSelection(
        fallbackFilter: activeCate,
        selectedMap: _selectedFilterMap,
        defaultCategory: defaultCate,
      );
      final targetUrl = HikerUrlResolver.resolveHikerUrl(
        _currentRule!.url,
        page: nextPage,
        category: filterSelection.category,
        allFilter: filterSelection.allFilter,
        defaultCategory: defaultCate,
        extraParams: filterSelection.extraParams,
      );

      final nextItems = await HikerIsolateRunner.execute(
        rule: _currentRule!,
        currentUrl: targetUrl,
        page: nextPage,
        input: targetUrl,
        myCate: filterSelection.category,
        initialPageParams: targetFrame.pageParams,
      );

      if (!mounted) return;
      if (nextItems.isEmpty) {
        _mutateState(() => _hasMore = false);
        return;
      }

      final filteredNextItems = nextItems.where((it) {
        return it.colType != ArticleColType.scrollButton &&
            it.colType != ArticleColType.flexButton &&
            it.colType != ArticleColType.input &&
            it.colType != ArticleColType.x5WebviewSingle;
      }).toList();

      final existingKeys = targetFrame.items.map((e) => '${e.title}_${e.url ?? ""}').toSet();
      final deduplicated = filteredNextItems
          .where((it) => !existingKeys.contains('${it.title}_${it.url ?? ""}'))
          .toList();

      final hasSubstantiveNewItems = deduplicated.any((it) =>
          it.colType != ArticleColType.line &&
          it.colType != ArticleColType.lineBlank &&
          it.colType != ArticleColType.blankBlock &&
          it.colType != ArticleColType.bigBlankBlock);

      if (deduplicated.isEmpty || !hasSubstantiveNewItems) {
        _mutateState(() => _hasMore = false);
        return;
      }

      _mutateState(() {
        _currentPage = nextPage;
        _pageStack[0] = targetFrame.copyWith(items: List<RuleItem>.from(targetFrame.items)..addAll(deduplicated));
      });
    } catch (e) {
      debugPrint('[HomePage] _loadMore error: $e');
    } finally {
      if (mounted) _mutateState(() => _isLoadingMore = false);
    }
  }

  /// 触底自动触发规则自建的“下一页”分页按钮
  Future<void> _triggerAutoNextPage(RuleItem nextPageItem) async {
    if (_isAutoPaging || _isLoadingMore || _isExecutingRule || _pageStack.isEmpty) return;
    _isAutoPaging = true;
    _mutateState(() => _isLoadingMore = true);

    try {
      final targetFrame = _pageStack.last;
      final currentTargetUrl = targetFrame.targetUrl;

      await HikerActionDispatcher.dispatchClick(
        context: context,
        item: nextPageItem,
        rule: _currentRule!,
        onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
        onRefresh: () {},
        onPlayVideo: (v, t) => _handlePlayMedia(v, t),
        currentUrl: currentTargetUrl,
        currentItems: _pageStack.last.items,
      );

      final nextEngine = HikerIsolateRunner(rule: _currentRule!);
      List<RuleItem> nextItems = [];
      try {
        await nextEngine.initSandbox(
          currentUrl: currentTargetUrl,
          page: 1,
          input: currentTargetUrl,
          myCate: targetFrame.selectedCategory ?? _selectedFilterValue,
          initialPageParams: targetFrame.pageParams,
        );
        if (targetFrame.entry == 'home') {
          nextItems = await nextEngine.executeHome();
        } else if (targetFrame.entry == 'subpage' && targetFrame.subpagePath != null) {
          final code = await nextEngine.getSubPageRule(targetFrame.subpagePath!);
          if (code != null && code.isNotEmpty) {
            nextItems = await nextEngine.executeCode(code);
          }
        }
      } finally {
        nextEngine.dispose();
      }

      if (mounted && nextItems.isNotEmpty && _pageStack.isNotEmpty && _pageStack.last.sessionId == targetFrame.sessionId) {
        final newBodyItems = nextItems.where((it) {
          final isHeaderControl = (it.colType == ArticleColType.scrollButton && !it.title.contains('页')) ||
              it.colType == ArticleColType.input;
          return !isHeaderControl;
        }).toList();

        final existingList = List<RuleItem>.from(targetFrame.items);
        existingList.removeWhere((it) {
          final isPager = (it.colType == ArticleColType.scrollButton ||
                  it.colType == ArticleColType.flexButton ||
                  it.colType == ArticleColType.text1 ||
                  it.colType == ArticleColType.text2) &&
              (it.title.contains('下一页') || it.title.contains('上一页'));
          return isPager;
        });

        final existingKeys = existingList
            .where((e) => e.colType.name.startsWith('movie') || e.colType.name.startsWith('card') || e.colType.name.startsWith('pic'))
            .map((e) => '${e.title}_${e.url ?? ""}')
            .toSet();

        final deduplicatedNew = newBodyItems.where((it) {
          if (it.colType.name.startsWith('movie') || it.colType.name.startsWith('card') || it.colType.name.startsWith('pic')) {
            return !existingKeys.contains('${it.title}_${it.url ?? ""}');
          }
          return true;
        }).toList();

        final combined = existingList..addAll(deduplicatedNew.isNotEmpty ? deduplicatedNew : newBodyItems);
        _mutateState(() {
          _pageStack[_pageStack.length - 1] = targetFrame.copyWith(items: combined);
        });
      }
    } catch (e) {
      debugPrint('[HomePage] _triggerAutoNextPage error: $e');
    } finally {
      if (mounted) _mutateState(() => _isLoadingMore = false);
      Future.delayed(const Duration(milliseconds: 1000), () {
        if (mounted) _isAutoPaging = false;
      });
    }
  }
}
