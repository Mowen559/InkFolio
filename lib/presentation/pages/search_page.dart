import 'dart:async';
import 'package:flutter/material.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../core/agent/agent_context_registry.dart';
import '../../core/database/app_database.dart';
import '../../core/rules/secret_space_service.dart';
import '../../core/device/device_profile.dart';
import 'search/search_app_bar.dart';
import 'search/search_discovery_loader.dart';
import 'search/search_engine_controller.dart';
import 'search/search_featured_hero_gate.dart';
import 'search/search_history_view.dart';
import 'search/search_hot_sidebar.dart';
import 'search/search_results_body.dart';
import 'search/search_rule_filter_bar.dart';
import 'search/search_scope.dart';
import 'search/search_scope_selector_dialog.dart';
import 'search/search_state_views.dart';
import 'search/search_top_hit_hydrator.dart';

export 'search/search_scope.dart';

/// 移动端与 PC/TV 端海阔原生级多源聚合搜索中心 (Group Search Engine)
class SearchPage extends StatefulWidget {
  final HikerRule? rule;
  final String? initialKeyword;
  final Future<List<String>> Function(String keyword)? suggestionFetcher;
  final Future<SearchDiscoveryBundle> Function()? discoveryLoader;
  final SearchDiscoveryBundle? initialDiscovery;
  final bool enableDatabase;
  final List<HikerRule>? customRules;
  final String? customScopeLabel;

  const SearchPage({
    super.key,
    this.rule,
    this.initialKeyword,
    this.suggestionFetcher,
    this.discoveryLoader,
    this.initialDiscovery,
    this.enableDatabase = true,
    this.customRules,
    this.customScopeLabel,
  });

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  static const Object _searchTapGroupId = 'search_input_and_suggestions';

  final TextEditingController _searchController = TextEditingController();
  late final FocusNode _searchFocusNode;
  late final FocusNode _actionFocusNode;
  final SearchEngineController _engineController = SearchEngineController();

  List<HikerRule> _availableRules = [];
  List<String> _availableGroups = [];
  Future<void>? _pendingRuleCatalogLoad;
  int _availableRulesEpoch = -1;
  bool _isRefreshingRules = false;
  SearchScope _currentScope = SearchScope.all();
  HikerRule? _activeViewingRule;

  List<String> _historyKeywords = [];
  SearchDiscoveryBundle _discoveryBundle = SearchDiscoveryBundle.empty;
  bool _isLoadingDiscovery = false;
  List<String> _suggestions = [];
  bool _showSuggestions = false;
  Timer? _suggestionDebounce;
  Timer? _resultsFlushTimer;
  int _suggestionRequestId = 0;

  Map<String, List<RuleItem>> get _ruleResultsMap =>
      _engineController.ruleResultsMap;
  Map<RuleItem, HikerRule> get _itemRuleMap => _engineController.itemRuleMap;
  RuleItem? _topHitItem;
  SearchTopHitDetail? _topHitDetail;
  int _topHitHydrationEpoch = 0;
  final FocusNode _heroPlayFocusNode = FocusNode();
  bool _isSearching = false;
  bool _hasSearched = false;
  String _lastInputText = '';
  int _searchPage = 1;
  bool _searchHasMore = true;
  bool _isLoadingMoreSearch = false;
  String _activeSearchKeyword = '';

  HikerRule? get _searchPaginationRule {
    if (!_hasSearched) return null;
    if (_currentScope.type == SearchScopeType.single) {
      return _currentScope.rule;
    }
    return _activeViewingRule;
  }

  @override
  void initState() {
    super.initState();
    _discoveryBundle = widget.initialDiscovery ?? SearchDiscoveryBundle.empty;
    final hasCustom =
        widget.customRules != null && widget.customRules!.isNotEmpty;
    _currentScope = hasCustom
        ? SearchScope.custom(
            widget.customScopeLabel ?? '聚合搜索', widget.customRules!)
        : (widget.rule != null
            ? SearchScope.single(widget.rule!)
            : SearchScope.all());
    _activeViewingRule = hasCustom ? null : widget.rule;
    if (widget.initialKeyword != null && widget.initialKeyword!.isNotEmpty) {
      _searchController.text = widget.initialKeyword!;
      _lastInputText = widget.initialKeyword!;
    }
    _isLoadingDiscovery = widget.initialDiscovery == null &&
        (widget.enableDatabase || widget.discoveryLoader != null);
    _loadHistoryAndRules();
    if (widget.discoveryLoader != null && widget.initialDiscovery == null) {
      unawaited(_loadPluginDiscovery());
    }
    _searchController.addListener(_onSearchControllerChanged);
    _searchFocusNode = FocusNode(
      onKeyEvent: (node, event) => SearchTopAppBar.handleInputKeyEvent(
        context: context,
        node: node,
        event: event,
        controller: _searchController,
        actionFocusNode: _actionFocusNode,
      ),
    )..addListener(_onSearchFocusChanged);
    _actionFocusNode = FocusNode(
      onKeyEvent: (node, event) => SearchTopAppBar.handleActionKeyEvent(
        context: context,
        node: node,
        event: event,
        searchFocusNode: _searchFocusNode,
        onSubmit: () => _performSearch(_searchController.text),
      ),
    )..addListener(_onSearchFocusChanged);

    if (_searchController.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _performSearch(_searchController.text));
    }
    AgentContextRegistry.instance.register(AgentPageHandle(token: 'search_active', route: '/search', ruleTitle: _activeViewingRule?.title, onBack: () async => mounted ? await Navigator.of(context).maybePop() : false));
  }

  void _onSearchFocusChanged() { if (mounted) setState(() {}); }

  @override
  void dispose() {
    AgentContextRegistry.instance.unregister('search_active');
    _engineController.dispose();
    _suggestionDebounce?.cancel();
    _resultsFlushTimer?.cancel();
    _searchController.removeListener(_onSearchControllerChanged);
    _searchController.dispose();
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _actionFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    _actionFocusNode.dispose();
    _heroPlayFocusNode.dispose();
    super.dispose();
  }

  void _loadHistoryAndRules() {
    if (!widget.enableDatabase) return;
    unawaited(_refreshSearchHistory());
    _pendingRuleCatalogLoad = _refreshRuleCatalog();
    unawaited(_pendingRuleCatalogLoad!);
  }

  Future<void> _refreshSearchHistory() async {
    try {
      final history = await AppDatabase.instance.getSearchHistory();
      if (mounted) setState(() => _historyKeywords = history);
    } catch (_) {}
  }

  Future<void> _refreshRuleCatalog() async {
    if (_isRefreshingRules) return;
    _isRefreshingRules = true;
    try {
      final readEpoch = AppDatabase.ruleCacheEpoch;
      final results = await Future.wait<dynamic>([
        AppDatabase.instance.getAllRules(),
        AppDatabase.instance.getAllRuleGroups(),
      ]);
      final rules = SecretSpaceService.instance
          .filterVisibleRules(results[0] as List<HikerRule>);
      final groups = results[1] as List<String>;
      _availableRulesEpoch = readEpoch;
      if (!mounted) return;
      setState(() {
        _availableRules = rules;
        _availableGroups = groups;
        if (_currentScope.type == SearchScopeType.single &&
            _currentScope.rule != null) {
          final matches = rules.where((r) => r.id == _currentScope.rule!.id);
          if (matches.isNotEmpty) {
            _currentScope = SearchScope.single(matches.first);
          }
        }
      });
      if (widget.initialDiscovery == null &&
          (_discoveryBundle.isEmpty || widget.discoveryLoader != null)) {
        unawaited(_loadPluginDiscovery());
      } else if (mounted && _isLoadingDiscovery) {
        setState(() => _isLoadingDiscovery = false);
      }
    } catch (_) {
      if (mounted && _isLoadingDiscovery) {
        setState(() => _isLoadingDiscovery = false);
      }
    } finally {
      _isRefreshingRules = false;
    }
  }

  Future<void> _loadPluginDiscovery() async {
    if (mounted && !_isLoadingDiscovery) {
      setState(() => _isLoadingDiscovery = true);
    }
    try {
      final bundle = widget.discoveryLoader != null
          ? await widget.discoveryLoader!()
          : await SearchDiscoveryLoader.loadFromRules(_availableRules);
      if (mounted && !bundle.isEmpty) {
        setState(() => _discoveryBundle = bundle);
      }
    } catch (_) {
    } finally {
      if (mounted && _isLoadingDiscovery) {
        setState(() => _isLoadingDiscovery = false);
      }
    }
  }

  void _onSearchControllerChanged() {
    final raw = _searchController.text;
    if (raw != _lastInputText) {
      _lastInputText = raw;
      if (mounted) setState(() {});
    }
  }

  void _onUserSearchInputChanged(String raw) {
    _suggestionDebounce?.cancel();
    final requestId = ++_suggestionRequestId;
    final text = raw.trim();
    if (text.isEmpty) {
      if (mounted && (_suggestions.isNotEmpty || _showSuggestions)) {
        setState(() {
          _suggestions = [];
          _showSuggestions = false;
        });
      }
      return;
    }
    if (!_showSuggestions && mounted) setState(() => _showSuggestions = true);
    _suggestionDebounce = Timer(const Duration(milliseconds: 180),
        () => _fetchSuggestions(text, requestId));
  }

  void _dismissSuggestions({bool clearList = false}) {
    _suggestionDebounce?.cancel();
    _suggestionRequestId++;
    if (!mounted) return;
    if (_showSuggestions || (clearList && _suggestions.isNotEmpty)) {
      setState(() {
        _showSuggestions = false;
        if (clearList) _suggestions = [];
      });
    }
  }

  Future<void> _fetchSuggestions(String kw, int requestId) async {
    try {
      final list = widget.suggestionFetcher != null
          ? await widget.suggestionFetcher!(kw)
          : await SearchEngineController.fetchBaiduSuggestions(kw);
      if (!mounted ||
          !_showSuggestions ||
          requestId != _suggestionRequestId ||
          _searchController.text.trim() != kw) {
        return;
      }
      setState(() => _suggestions = list);
    } catch (_) {}
  }

  List<RuleItem> _currentDisplayItems() => _activeViewingRule == null
      ? (_ruleResultsMap['aggregate'] ?? const [])
      : (_ruleResultsMap[_activeViewingRule!.id] ?? const []);

  void _ensureTopHitHydration(List<RuleItem> displayItems) {
    final top = displayItems.isNotEmpty ? displayItems.first : null;
    if (identical(top, _topHitItem)) return;
    _topHitItem = top;
    final hydrationEpoch = ++_topHitHydrationEpoch;
    if (top == null) {
      _topHitDetail = null;
      return;
    }
    final parentRule = _itemRuleMap[top] ??
        _activeViewingRule ??
        (_availableRules.isNotEmpty ? _availableRules.first : null);
    if (parentRule == null) {
      _topHitDetail = null;
      return;
    }
    final initial = _currentScope.type == SearchScopeType.custom &&
            SearchFeaturedHeroGate.isNonCinemaCustomLabel(
                _currentScope.customLabel)
        ? null
        : SearchTopHitHydrator.tryBuildFeaturedDetail(
            item: top, rule: parentRule);
    _topHitDetail = initial;
    if (initial != null && initial.needsAsyncHydration) {
      unawaited(
        SearchTopHitHydrator.hydrateAsync(
          base: initial,
          isCancelled: () =>
              !mounted || hydrationEpoch != _topHitHydrationEpoch,
        ).then((hydrated) {
          if (!mounted || hydrationEpoch != _topHitHydrationEpoch) return;
          setState(() {
            _topHitDetail = hydrated ?? _topHitDetail?.stopLoading();
          });
        }),
      );
    }
  }

  Future<void> _performSearch(String keyword) async {
    final clean = keyword.trim();
    if (clean.isEmpty) return;
    _engineController.cancelSearches();
    final epoch = _engineController.currentEpoch;

    _suggestionDebounce?.cancel();
    _resultsFlushTimer?.cancel();
    _searchFocusNode.unfocus();
    setState(() {
      _isSearching = true;
      _hasSearched = true;
      _showSuggestions = false;
      _suggestions = [];
      _searchPage = 1;
      _searchHasMore = true;
      _isLoadingMoreSearch = false;
      _activeSearchKeyword = clean;
      _engineController.clearResults();
      _ensureTopHitHydration(const []);
      _activeViewingRule = _currentScope.type == SearchScopeType.single
          ? _currentScope.rule
          : null;
    });

    if (widget.enableDatabase) {
      unawaited(_recordSearchHistory(clean));
      if (_availableRules.isEmpty &&
          _currentScope.type != SearchScopeType.single &&
          _currentScope.type != SearchScopeType.custom) {
        await _pendingRuleCatalogLoad;
      }
      if (_availableRulesEpoch >= 0 &&
          _availableRulesEpoch != AppDatabase.ruleCacheEpoch) {
        unawaited(_refreshRuleCatalog());
      }
    }

    if (!mounted || epoch != _engineController.currentEpoch) return;
    final scopeRules =
        _engineController.getScopeRules(_currentScope, _availableRules);
    final targetRules =
        _engineController.getSearchableRules(scopeRules, scope: _currentScope);

    if (targetRules.isEmpty) {
      if (mounted) {
        setState(() => _isSearching = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('当前范围（${_currentScope.label}）暂无可用的小程序规则')),
        );
      }
      return;
    }

    await _engineController.executeConcurrentSearch(
      targetRules: targetRules,
      keyword: clean,
      epoch: epoch,
      isMounted: () => mounted,
      onResultsUpdated: () {
        if (!mounted || (_resultsFlushTimer?.isActive ?? false)) return;
        _resultsFlushTimer = Timer(const Duration(milliseconds: 150), () {
          if (mounted && epoch == _engineController.currentEpoch) {
            setState(() => _ensureTopHitHydration(_currentDisplayItems()));
          }
        });
      },
    );

    _resultsFlushTimer?.cancel();
    if (mounted && epoch == _engineController.currentEpoch) {
      setState(() {
        _isSearching = false;
        _ensureTopHitHydration(_currentDisplayItems());
      });
    }
  }

  Future<void> _loadMoreSearchResults() async {
    if (_isSearching || _isLoadingMoreSearch || !_searchHasMore) return;
    final rule = _searchPaginationRule;
    final keyword = _activeSearchKeyword.trim();
    if (rule == null || keyword.isEmpty) return;
    final epoch = _engineController.currentEpoch;
    final nextPage = _searchPage + 1;
    setState(() => _isLoadingMoreSearch = true);
    try {
      final items = await _engineController.fetchRulePage(
        rule: rule,
        keyword: keyword,
        page: nextPage,
      );
      if (!mounted || epoch != _engineController.currentEpoch) return;
      if (items.isEmpty) {
        setState(() => _searchHasMore = false);
        return;
      }
      _engineController.appendRuleResults(rule, items);
      if (!mounted || epoch != _engineController.currentEpoch) return;
      setState(() {
        _searchPage = nextPage;
        _ensureTopHitHydration(_currentDisplayItems());
      });
    } finally {
      if (mounted) {
        setState(() => _isLoadingMoreSearch = false);
      }
    }
  }

  Future<void> _recordSearchHistory(String keyword) async {
    try {
      await AppDatabase.instance.addSearchHistory(keyword);
    } catch (_) {}
    unawaited(_refreshSearchHistory());
  }

  void _switchScope(SearchScope newScope) {
    setState(() {
      _currentScope = newScope;
      _activeViewingRule =
          newScope.type == SearchScopeType.single ? newScope.rule : null;
    });
    final currentText = _searchController.text.trim();
    if (currentText.isNotEmpty) _performSearch(currentText);
  }

  void _handleItemTap(RuleItem item, List<RuleItem> currentItems) {
    final parentRule = _itemRuleMap[item] ??
        _activeViewingRule ??
        (_availableRules.isNotEmpty ? _availableRules.first : null);
    if (parentRule == null) return;
    SearchPlaybackLauncher.openDetail(
      context: context,
      item: item,
      parentRule: parentRule,
      currentItems: currentItems,
      hydratedDeepAppItem:
          identical(item, _topHitItem) ? _topHitDetail?.deepAppItem : null,
      onRefresh: () {
        final kw = _searchController.text.trim();
        if (kw.isNotEmpty) _performSearch(kw);
      },
      onUpdateItems: (newItems) {
        setState(() {
          _ruleResultsMap[parentRule.id] = newItems;
          for (final it in newItems) {
            _itemRuleMap[it] = parentRule;
          }
          if (_activeViewingRule == null) {
            final aggList = _ruleResultsMap['aggregate'] ?? [];
            _ruleResultsMap['aggregate'] = List<RuleItem>.from(aggList)
              ..addAll(newItems);
          }
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);
    final displayItems = _activeViewingRule == null
        ? (_ruleResultsMap['aggregate'] ?? [])
        : (_ruleResultsMap[_activeViewingRule!.id] ?? []);

    return Scaffold(
      appBar: SearchTopAppBar(
        tapGroupId: _searchTapGroupId,
        controller: _searchController,
        focusNode: _searchFocusNode,
        actionFocusNode: _actionFocusNode,
        hintText:
            _engineController.getSearchHint(_currentScope, _availableRules),
        currentScope: _currentScope,
        onChanged: _onUserSearchInputChanged,
        onSubmitted: _performSearch,
        onClear: () {
          _searchController.clear();
          _engineController.cancelSearches();
          _engineController.clearResults();
          setState(() {
            _isSearching = false;
            _hasSearched = false;
            _activeViewingRule = null;
            _ensureTopHitHydration(const []);
          });
          _dismissSuggestions(clearList: true);
        },
        onSearchPressed: () => _performSearch(_searchController.text),
        onScopeTap: () => SearchScopeSelectorDialog.show(
          context: context,
          currentScope: _currentScope,
          availableRules: _availableRules,
          availableGroups: _availableGroups,
          onScopeSelected: _switchScope,
        ),
      ),
      body: Stack(
        children: [
          GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () {
              _searchFocusNode.unfocus();
              _dismissSuggestions();
            },
            child: Column(
              children: [
                if (_currentScope.type != SearchScopeType.single)
                  SearchRuleFilterBar(
                    currentScope: _currentScope,
                    scopeRules: _engineController.getSearchableRules(
                      _engineController.getScopeRules(
                          _currentScope, _availableRules),
                      scope: _currentScope,
                    ),
                    activeViewingRule: _activeViewingRule,
                    ruleResultsMap: _ruleResultsMap,
                    onSelectAll: () => setState(() {
                      _activeViewingRule = null;
                      _ensureTopHitHydration(_currentDisplayItems());
                    }),
                    onSelectRule: (r) => setState(() {
                      _activeViewingRule = r;
                      _ensureTopHitHydration(_currentDisplayItems());
                    }),
                    onLongPressRule: (r) => _switchScope(SearchScope.single(r)),
                  ),
                Expanded(
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification.metrics.axis == Axis.vertical &&
                          notification.metrics.maxScrollExtent > 0 &&
                          notification.metrics.pixels >=
                              notification.metrics.maxScrollExtent - 320) {
                        unawaited(_loadMoreSearchResults());
                      }
                      return false;
                    },
                    child: _isSearching && displayItems.isEmpty
                        ? const SearchSearchingState()
                        : displayItems.isNotEmpty
                            ? SearchResultsBody(
                                items: displayItems,
                                topHitDetail: _topHitDetail,
                                primaryPlayFocusNode: _heroPlayFocusNode,
                                isTv: isTv,
                                isExpanded: isExpanded,
                                hotKeywords:
                                    SearchHotSidebar.buildMergedKeywords(
                                        _historyKeywords,
                                        pluginKeywords:
                                            _discoveryBundle.hotKeywords),
                                activeKeyword: _searchController.text,
                                onOpenTopDetail: () => _handleItemTap(
                                    displayItems.first, displayItems),
                                onPlayEpisode: (ep) {
                                  final detail = _topHitDetail;
                                  if (detail != null) {
                                    SearchPlaybackLauncher.playEpisode(
                                        context: context,
                                        detail: detail,
                                        episode: ep);
                                  }
                                },
                                onItemTap: (item) =>
                                    _handleItemTap(item, displayItems),
                                onSelectHotKeyword: (kw) {
                                  _searchController.text = kw;
                                  _performSearch(kw);
                                },
                              )
                            : _hasSearched
                                ? SearchEmptyState(
                                    currentScope: _currentScope,
                                    queryText: _searchController.text.trim(),
                                    onSwitchToGlobal: () =>
                                        _switchScope(SearchScope.all()))
                                : SearchHistoryView(
                                    historyKeywords: _historyKeywords,
                                    discovery: _discoveryBundle,
                                    isLoadingDiscovery: _isLoadingDiscovery,
                                    onSelectKeyword: (kw) {
                                      _searchController.text = kw;
                                      _performSearch(kw);
                                    },
                                    onClearHistory: () async {
                                      await AppDatabase.instance
                                          .clearSearchHistory();
                                      await _refreshSearchHistory();
                                    },
                                    onDeleteHistoryKeyword: (kw) async {
                                      await AppDatabase.instance
                                          .removeSearchHistory(kw);
                                      await _refreshSearchHistory();
                                    },
                                  ),
                  ),
                ),
              ],
            ),
          ),
          if (_showSuggestions && _suggestions.isNotEmpty)
            SearchSuggestionsOverlay(
              tapGroupId: _searchTapGroupId,
              suggestions: _suggestions,
              onTapOutside: () {
                _searchFocusNode.unfocus();
                _dismissSuggestions();
              },
              onSelectSuggestion: (s) {
                _searchController.text = s;
                _performSearch(s);
              },
            ),
        ],
      ),
    );
  }
}
