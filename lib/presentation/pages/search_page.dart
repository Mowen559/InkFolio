import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../core/router/hiker_action.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import 'search/search_app_bar.dart';
import 'search/search_engine_controller.dart';
import 'search/search_history_view.dart';
import 'search/search_rule_filter_bar.dart';
import 'search/search_scope.dart';
import 'search/search_scope_selector_dialog.dart';
import 'search/search_state_views.dart';

export 'search/search_scope.dart';

/// 移动端与 PC/TV 端海阔原生级多源聚合搜索中心 (Group Search Engine)
class SearchPage extends StatefulWidget {
  final HikerRule? rule;
  final String? initialKeyword;
  final Future<List<String>> Function(String keyword)? suggestionFetcher;
  final bool enableDatabase;

  const SearchPage({
    super.key,
    this.rule,
    this.initialKeyword,
    this.suggestionFetcher,
    this.enableDatabase = true,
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
  SearchScope _currentScope = SearchScope.all();
  HikerRule? _activeViewingRule;

  List<String> _historyKeywords = [];
  List<String> _suggestions = [];
  bool _showSuggestions = false;
  Timer? _suggestionDebounce;
  int _suggestionRequestId = 0;

  Map<String, List<RuleItem>> get _ruleResultsMap => _engineController.ruleResultsMap;
  Map<RuleItem, HikerRule> get _itemRuleMap => _engineController.itemRuleMap;
  bool _isSearching = false;
  bool _hasSearched = false;
  String _lastInputText = '';

  @override
  void initState() {
    super.initState();
    _currentScope = widget.rule != null ? SearchScope.single(widget.rule!) : SearchScope.all();
    _activeViewingRule = widget.rule;
    if (widget.initialKeyword != null && widget.initialKeyword!.isNotEmpty) {
      _searchController.text = widget.initialKeyword!;
      _lastInputText = widget.initialKeyword!;
    }
    _loadHistoryAndRules();
    _searchController.addListener(_onSearchControllerChanged);
    _searchFocusNode = FocusNode(onKeyEvent: _handleSearchInputKeyEvent)..addListener(_onSearchFocusChanged);
    _actionFocusNode = FocusNode(onKeyEvent: _handleActionKeyEvent)..addListener(_onSearchFocusChanged);

    if (_searchController.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _performSearch(_searchController.text));
    }
  }

  void _onSearchFocusChanged() {
    if (mounted) setState(() {});
  }

  KeyEventResult _moveFocusVertically(FocusNode node, LogicalKeyboardKey key) {
    final direction = key == LogicalKeyboardKey.arrowDown ? TraversalDirection.down : TraversalDirection.up;
    if (!node.focusInDirection(direction)) {
      if (key == LogicalKeyboardKey.arrowDown) {
        FocusScope.of(context).nextFocus();
      } else {
        FocusScope.of(context).previousFocus();
      }
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _handleSearchInputKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      return _moveFocusVertically(node, key);
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      final textLen = _searchController.text.length;
      final sel = _searchController.selection;
      if (textLen == 0 || (sel.isValid && sel.baseOffset >= textLen)) {
        _actionFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
    }
    if (key == LogicalKeyboardKey.escape) {
      _searchFocusNode.unfocus();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleActionKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _searchFocusNode.requestFocus();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown || key == LogicalKeyboardKey.arrowUp) {
      return _moveFocusVertically(node, key);
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.numpadEnter) {
      _performSearch(_searchController.text);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _engineController.dispose();
    _suggestionDebounce?.cancel();
    _searchController.removeListener(_onSearchControllerChanged);
    _searchController.dispose();
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _actionFocusNode.removeListener(_onSearchFocusChanged);
    _searchFocusNode.dispose();
    _actionFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadHistoryAndRules() async {
    if (!widget.enableDatabase) return;
    final history = await AppDatabase.instance.getSearchHistory();
    final rules = await AppDatabase.instance.getAllRules();
    final groups = await AppDatabase.instance.getAllRuleGroups();
    if (!mounted) return;
    setState(() {
      _historyKeywords = history;
      _availableRules = rules;
      _availableGroups = groups;
      if (_currentScope.type == SearchScopeType.single && _currentScope.rule != null) {
        final matches = rules.where((r) => r.id == _currentScope.rule!.id);
        if (matches.isNotEmpty) {
          _currentScope = SearchScope.single(matches.first);
        }
      }
    });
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
    _suggestionDebounce = Timer(const Duration(milliseconds: 180), () => _fetchSuggestions(text, requestId));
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

  Future<void> _performSearch(String keyword) async {
    final clean = keyword.trim();
    if (clean.isEmpty) return;
    _engineController.cancelSearches();
    final epoch = _engineController.currentEpoch;

    _suggestionDebounce?.cancel();
    _suggestionRequestId++;
    _searchFocusNode.unfocus();
    setState(() {
      _isSearching = true;
      _hasSearched = true;
      _showSuggestions = false;
      _suggestions = [];
      _engineController.clearResults();
      _activeViewingRule = _currentScope.type == SearchScopeType.single ? _currentScope.rule : null;
    });

    if (widget.enableDatabase) {
      await AppDatabase.instance.addSearchHistory(clean);
      _loadHistoryAndRules();
    }

    if (!mounted || epoch != _engineController.currentEpoch) return;
    final scopeRules = _engineController.getScopeRules(_currentScope, _availableRules);
    final targetRules = _engineController.getSearchableRules(scopeRules);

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
        if (mounted) setState(() {});
      },
    );

    if (mounted && epoch == _engineController.currentEpoch) {
      setState(() => _isSearching = false);
    }
  }

  void _switchScope(SearchScope newScope) {
    setState(() {
      _currentScope = newScope;
      _activeViewingRule = newScope.type == SearchScopeType.single ? newScope.rule : null;
    });
    final currentText = _searchController.text.trim();
    if (currentText.isNotEmpty) _performSearch(currentText);
  }

  void _handleItemTap(RuleItem item, List<RuleItem> currentItems) {
    final parentRule = _itemRuleMap[item] ?? _activeViewingRule ?? (_availableRules.isNotEmpty ? _availableRules.first : null);
    if (parentRule == null) return;
    HikerActionDispatcher.dispatchClick(
      context: context,
      item: item,
      rule: parentRule,
      onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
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
            _ruleResultsMap['aggregate'] = List<RuleItem>.from(aggList)..addAll(newItems);
          }
        });
      },
      onPlayVideo: (url, title) {
        Navigator.of(context).pushNamed(
          '/player',
          arguments: {'videoUrl': url, 'title': title, 'ruleTitle': parentRule.title, 'detailUrl': item.url},
        );
      },
      currentItems: currentItems,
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
        hintText: _engineController.getSearchHint(_currentScope, _availableRules),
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
                    scopeRules: _engineController.getScopeRules(_currentScope, _availableRules),
                    activeViewingRule: _activeViewingRule,
                    ruleResultsMap: _ruleResultsMap,
                    onSelectAll: () => setState(() => _activeViewingRule = null),
                    onSelectRule: (r) => setState(() => _activeViewingRule = r),
                    onLongPressRule: (r) => _switchScope(SearchScope.single(r)),
                  ),
                Expanded(
                  child: _isSearching && displayItems.isEmpty
                      ? const SearchSearchingState()
                      : displayItems.isNotEmpty
                          ? SearchResultsGrid(
                              items: displayItems,
                              isTv: isTv,
                              isExpanded: isExpanded,
                              onItemTap: (item) => _handleItemTap(item, displayItems),
                            )
                          : _hasSearched
                              ? SearchEmptyState(
                                  currentScope: _currentScope,
                                  queryText: _searchController.text.trim(),
                                  onSwitchToGlobal: () => _switchScope(SearchScope.all()),
                                )
                              : SearchHistoryView(
                                  historyKeywords: _historyKeywords,
                                  onSelectKeyword: (kw) {
                                    _searchController.text = kw;
                                    _performSearch(kw);
                                  },
                                  onClearHistory: () async {
                                    await AppDatabase.instance.clearSearchHistory();
                                    _loadHistoryAndRules();
                                  },
                                  onDeleteHistoryKeyword: (kw) async {
                                    await AppDatabase.instance.removeSearchHistory(kw);
                                    _loadHistoryAndRules();
                                  },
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
