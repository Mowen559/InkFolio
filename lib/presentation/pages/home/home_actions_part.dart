part of '../home_page.dart';

/// 首页规则加载初始化、切换、条目交互、上下文菜单与过盾/规则选择弹窗切片
extension _HomeActionsPart on _HomePageState {
  Future<void> _refreshRulesList() async {
    try {
      final dbRules = await AppDatabase.instance.getAllRules();
      final activeId = await AppDatabase.instance.getActiveRuleId();
      if (!mounted) return;
      _mutateState(() {
        _rules = dbRules;
        if (activeId != null && _rules.any((r) => r.id == activeId)) {
          final target = _rules.firstWhere((r) => r.id == activeId);
          if (_currentRule?.id != target.id) {
            _currentRule = target;
            _initCategorySelection();
            _executeCurrentRule();
          }
        } else if (_currentRule == null || !_rules.any((r) => r.id == _currentRule?.id)) {
          if (_rules.isNotEmpty) {
            _currentRule = _rules.first;
            _initCategorySelection();
            _executeCurrentRule();
          } else {
            _currentRule = null;
            _pageStack.clear();
          }
        }
      });
    } catch (e) {
      debugPrint('[HomePage] _refreshRulesList error: $e');
    }
  }

  Future<void> _loadRulesAndInit() async {
    _mutateState(() => _isLoading = true);
    try {
      try {
        final builtin = await AppDatabase.instance.getRuleByTitle('模板汇盒');
        if (builtin != null && (builtin.url == 'hiker://empty##模板汇盒' || builtin.author == '官方精选')) {
          await AppDatabase.instance.deleteRule(builtin.id);
        }
      } catch (e) {
        debugPrint('[HomePage] 清理内置模板汇盒异常: $e');
      }

      final rules = await AppDatabase.instance.getAllRules();
      _rules = List<HikerRule>.from(rules);

      if (_rules.isNotEmpty) {
        final activeId = await AppDatabase.instance.getActiveRuleId();
        _currentRule = (activeId != null && _rules.any((r) => r.id == activeId))
            ? _rules.firstWhere((r) => r.id == activeId)
            : _rules.first;
        _initCategorySelection();
        await _executeCurrentRule();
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
      if (mounted) _mutateState(() => _isLoading = false);
    } finally {
      if (mounted && _pageStack.isNotEmpty) {
        _mutateState(() => _isLoading = false);
      }
    }
  }

  void _switchRule(HikerRule rule) {
    final isSameRule = _currentRule?.id == rule.id;
    final hasValidContent = _pageStack.isNotEmpty && _pageStack.first.items.isNotEmpty;
    if (isSameRule && _pageStack.length <= 1 && hasValidContent) return;
    if (isSameRule && _isExecutingRule) return;

    AppDatabase.instance.setActiveRuleId(rule.id);
    AgentContextRegistry.instance.updateMetadata('home_root', ruleTitle: rule.title);
    _mutateState(() {
      _currentRule = rule;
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
    if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }
    _executeCurrentRule(forceRefresh: false);
  }

  /// 透明感知 WAF 盾与验证码，自动唤起过盾半屏浮层并在验证通过后自愈刷新
  void _checkAndAutoPromptCaptcha(HikerRule targetRule, List<RuleItem> items, String? detectedCaptchaUrl) {
    if (_isCaptchaPrompting || !mounted) return;

    String? captchaTargetUrl = detectedCaptchaUrl;
    if (captchaTargetUrl == null || captchaTargetUrl.isEmpty) {
      final shieldItem = items.firstWhere(
        (it) =>
            it.extra['isCaptchaShield'] == true ||
            it.extra['captchaUrl'] != null ||
            (RegExp(r'(?:点击过盾|人机验证|触发安全验证|5秒盾|过盾自愈)', caseSensitive: false).hasMatch(it.title) &&
                it.url != null &&
                it.url!.startsWith('http')),
        orElse: () => RuleItem.empty(),
      );
      if (shieldItem.title.isNotEmpty) {
        captchaTargetUrl = shieldItem.extra['captchaUrl']?.toString() ?? shieldItem.url;
      }
    }

    if (captchaTargetUrl == null || captchaTargetUrl.isEmpty) return;

    final uri = Uri.tryParse(captchaTargetUrl);
    final host = uri?.host.toLowerCase() ?? '';
    final now = DateTime.now().millisecondsSinceEpoch;
    if (host.isNotEmpty && host == _lastPromptedCaptchaHost && (now - _lastPromptedCaptchaTime < 15000)) {
      return;
    }

    _lastPromptedCaptchaHost = host;
    _lastPromptedCaptchaTime = now;
    _isCaptchaPrompting = true;

    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) {
        _isCaptchaPrompting = false;
        return;
      }
      try {
        await HikerBrowserService.instance.openCaptchaModal(
          context,
          url: captchaTargetUrl!,
          title: '源站安全人机验证',
          ruleTitle: targetRule.title,
          ua: targetRule.ua,
          onVerified: () {
            if (mounted) _refreshCurrentFrame();
          },
        );
      } finally {
        _isCaptchaPrompting = false;
      }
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
    if (rawUrl == 'toast://请认真阅读以上内容' || item.title.contains('秒后继续') || item.title.contains('我同意以上要求')) {
      final ruleVersion = _currentRule!.version;
      AppDatabase.instance.putVar('${_currentRule!.title}@first', ruleVersion);
      AppDatabase.instance.clearRuleCache('${_currentRule!.id}_$_selectedFilterValue');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已确认使用条款，正在进入主页...'), duration: Duration(seconds: 1)),
      );
      _executeCurrentRule(filter: _selectedFilterValue, forceRefresh: true);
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

    final currentTargetUrl = _pageStack.isNotEmpty ? _pageStack.last.targetUrl : _currentRule?.url;
    HikerActionDispatcher.dispatchClick(
      context: context,
      item: item,
      rule: _currentRule!,
      onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
      onRefresh: _refreshCurrentFrame,
      onBack: (refresh) {
        if (!mounted) return;
        if (_pageStack.length > 1) {
          _popFrame();
          if (refresh) _refreshCurrentFrame();
        } else if (refresh) {
          _refreshCurrentFrame();
        }
      },
      onUpdateItems: (items) {
        if (mounted && _pageStack.isNotEmpty) {
          _mutateState(() {
            _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: items);
          });
        }
      },
      onReplaceSingleItem: (oldItem, newItem) {
        if (mounted && _pageStack.isNotEmpty) {
          final currentItems = List<RuleItem>.from(_pageStack.last.items);
          final idx = currentItems.indexWhere(
            (it) => identical(it, oldItem) || (it.title == oldItem.title && it.url == oldItem.url),
          );
          if (idx != -1) {
            currentItems[idx] = newItem;
            _mutateState(() {
              _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: currentItems);
            });
          }
        }
      },
      onUiAction: (action) {
        if (mounted && _pageStack.isNotEmpty) {
          final updated = HikerUiActions.applyActions(_pageStack.last.items, [action]);
          _mutateState(() {
            _pageStack[_pageStack.length - 1] = _pageStack.last.copyWith(items: updated);
          });
        }
      },
      onForwardSubpage: (it, path, targetUrl, {inlineRule}) =>
          _forwardToSubpage(it, path, targetUrl, inlineRule: inlineRule),
      onForwardDetail: (it, targetUrl, {inlineRule}) =>
          _forwardToDetail(it, targetUrl, inlineRule: inlineRule),
      onSwitchRule: (ruleTitle, category) async {
        final target = await AppDatabase.instance.getRuleByTitle(ruleTitle);
        if (target != null && mounted) {
          _switchRule(target);
          if (category != null && category.isNotEmpty) {
            _executeCurrentRule(filter: category);
          }
        }
      },
      onPlayVideo: (url, title) {
        if (!context.mounted) return;
        final topFrame = _pageStack.isNotEmpty ? _pageStack.last : null;
        final isDetailFrame = topFrame?.entry == 'detail' || _pageStack.length > 1;
        final rawFrameTitle = HikerRichText.getPlainText(topFrame?.pageTitle ?? '').trim();
        final currentRuleName = (_currentRule?.title ?? '').trim();
        final seriesTitle = (isDetailFrame &&
                rawFrameTitle.isNotEmpty &&
                rawFrameTitle.toLowerCase() != currentRuleName.toLowerCase())
            ? rawFrameTitle
            : '';
        final cleanEp = HikerRichText.getPlainText(title).trim();
        final displayTitle = (seriesTitle.isNotEmpty && cleanEp.isNotEmpty && !cleanEp.contains(seriesTitle))
            ? '$seriesTitle - $cleanEp'
            : (cleanEp.isNotEmpty ? cleanEp : (seriesTitle.isNotEmpty ? seriesTitle : '正在播放'));
        final playlist = topFrame != null
            ? EpisodeCluster.buildPlayerPlaylist(topFrame.items, item)
            : (episodes: const <Map<String, String>>[], initialIndex: 0);
        final sourceUrl = (item.url ?? '').trim().isNotEmpty ? item.url! : url;
        final inlineRule = (isDetailFrame && (topFrame!.inlineRule ?? '').trim().isNotEmpty)
            ? topFrame.inlineRule
            : null;
        final detailExtra = (isDetailFrame &&
                ((topFrame!.pageParams != null && topFrame.pageParams!.isNotEmpty) ||
                    (topFrame.parentItem != null && topFrame.parentItem!.extra.isNotEmpty)))
            ? (topFrame.pageParams ?? topFrame.parentItem!.extra)
            : null;

        if (!DeviceProfile.isTv(context) && _pageStack.length > 1 && topFrame != null) {
          if (_activeInlinePlayback?.frameSessionId == topFrame.sessionId && _inlineBridge.isAttached) {
            _inlineBridge.switchEpisode(
              playlist.initialIndex,
              url,
              episodes: playlist.episodes.isNotEmpty ? playlist.episodes : null,
              title: displayTitle,
              sourceUrl: sourceUrl,
            );
            _mutateState(() {
              _activeInlinePlayback = _activeInlinePlayback!.copyWithEpisode(
                videoUrl: url,
                sourceUrl: sourceUrl,
                title: displayTitle,
                episodes: playlist.episodes.isNotEmpty ? playlist.episodes : null,
                initialEpisodeIndex: playlist.initialIndex,
              );
            });
            return;
          }
          _mutateState(() {
            _activeInlinePlayback = InlinePlaybackRequest(
              sessionKey: topFrame.sessionId,
              frameSessionId: topFrame.sessionId,
              videoUrl: url,
              sourceUrl: sourceUrl,
              title: displayTitle,
              seriesTitle: seriesTitle.isNotEmpty ? seriesTitle : null,
              ruleTitle: _currentRule?.title,
              detailUrl: topFrame.targetUrl,
              detailInlineRule: inlineRule,
              detailExtra: detailExtra,
              episodes: playlist.episodes.isNotEmpty ? playlist.episodes : null,
              initialEpisodeIndex: playlist.initialIndex,
            );
          });
          return;
        }

        debugPrint('[HomePage] onPlayVideo 启动独立播放器: url=$url, title=$displayTitle');
        Navigator.of(context).pushNamed(
          '/player',
          arguments: {
            'videoUrl': url,
            if ((item.url ?? '').trim().isNotEmpty) 'sourceUrl': item.url,
            'title': displayTitle,
            if (seriesTitle.isNotEmpty) 'seriesTitle': seriesTitle,
            'ruleTitle': _currentRule?.title,
            'detailUrl': isDetailFrame ? topFrame!.targetUrl : item.url,
            if (inlineRule != null) 'detailInlineRule': inlineRule,
            if (detailExtra != null) 'detailExtra': detailExtra,
            if (playlist.episodes.isNotEmpty) 'episodes': playlist.episodes,
            if (playlist.episodes.isNotEmpty) 'initialEpisodeIndex': playlist.initialIndex,
          },
        );
      },
      currentUrl: currentTargetUrl,
      currentHtml: _jsEngine?.preloadedHtml,
      currentItems: _pageStack.isNotEmpty ? _pageStack.last.items : null,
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
            builder: (_) => RulesManagerPage(
              onRuleSelected: (rule) {
                Navigator.of(context).pop();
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
}
