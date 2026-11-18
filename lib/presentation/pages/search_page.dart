import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/router/hiker_action.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import 'search/search_app_bar.dart';
import 'search/search_engine_controller.dart';
import 'search/search_history_view.dart';
import 'search/search_rule_filter_bar.dart';
import 'search/search_scope.dart';
import 'search/search_scope_selector_dialog.dart';

export 'search/search_scope.dart';

/// 移动端与 PC/TV 端多源聚合搜索中心 (Group Search Engine)
///
/// 并发检索调度与 UI 组件已解耦至 [SearchEngineController]、[SearchTopAppBar] 与 [SearchSuggestionsOverlay]。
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
  final FocusNode _searchFocusNode = FocusNode();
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

  bool _isSearching = false;
  String _lastInputText = '';

  @override
  void initState() {
    super.initState();
    if (widget.rule != null) {
      _currentScope = SearchScope.single(widget.rule!);
      _activeViewingRule = widget.rule;
    } else {
      _currentScope = SearchScope.all();
      _activeViewingRule = null;
    }
    if (widget.initialKeyword != null && widget.initialKeyword!.isNotEmpty) {
      _searchController.text = widget.initialKeyword!;
      _lastInputText = widget.initialKeyword!;
    }
    _loadHistoryAndRules();
    _searchController.addListener(_onSearchControllerChanged);

    if (_searchController.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _performSearch(_searchController.text);
      });
    }
  }

  @override
  void dispose() {
    _engineController.dispose();
    _suggestionDebounce?.cancel();
    _searchController.removeListener(_onSearchControllerChanged);
    _searchController.dispose();
    _searchFocusNode.dispose();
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
    _suggestionDebounce = Timer(const Duration(milliseconds: 180), () {
      _fetchSuggestions(text, requestId);
    });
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
      _showSuggestions = false;
      _suggestions = [];
      _engineController.ruleResultsMap.clear();
      _engineController.itemRuleMap.clear();
      _engineController.ruleResultsMap['aggregate'] = [];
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
      setState(() => _isSearching = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('当前范围（${_currentScope.label}）暂无可用的小程序规则')),
      );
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

  Future<void> _showScopeSelectorDialog() => SearchScopeSelectorDialog.show(
        context: context,
        currentScope: _currentScope,
        availableRules: _availableRules,
        availableGroups: _availableGroups,
        onScopeSelected: _switchScope,
      );

  void _switchScope(SearchScope newScope) {
    setState(() {
      _currentScope = newScope;
      _activeViewingRule = newScope.type == SearchScopeType.single ? newScope.rule : null;
    });
    final currentText = _searchController.text.trim();
    if (currentText.isNotEmpty) _performSearch(currentText);
  }

  void _handleResultItemTap(RuleItem item) {
    final parentRule = _engineController.itemRuleMap[item] ??
        _activeViewingRule ??
        (_availableRules.isNotEmpty ? _availableRules.first : null);
    if (parentRule == null) return;

    HikerActionDispatcher.dispatchClick(
      context: context,
      item: item,
      rule: parentRule,
      onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
      onRefresh: () {
        if (_searchController.text.trim().isNotEmpty) {
          _performSearch(_searchController.text.trim());
        }
      },
      onBack: (refresh) {
        if (refresh && _searchController.text.trim().isNotEmpty) {
          _performSearch(_searchController.text.trim());
        } else if (mounted && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      },
      onUpdateItems: (newItems) {
        setState(() {
          _engineController.ruleResultsMap[parentRule.id] = newItems;
          for (final it in newItems) {
            _engineController.itemRuleMap[it] = parentRule;
          }
          if (_activeViewingRule == null) {
            final aggList = _engineController.ruleResultsMap['aggregate'] ?? [];
            _engineController.ruleResultsMap['aggregate'] = List<RuleItem>.from(aggList)..addAll(newItems);
          }
        });
      },
      onPlayVideo: (url, title) {
        Navigator.of(context).pushNamed(
          '/player',
          arguments: {
            'videoUrl': url,
            'title': title,
            'ruleTitle': parentRule.title,
            'detailUrl': item.url,
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);

    final displayItems = _activeViewingRule == null
        ? (_engineController.ruleResultsMap['aggregate'] ?? const <RuleItem>[])
        : (_engineController.ruleResultsMap[_activeViewingRule!.id] ?? const <RuleItem>[]);

    return Scaffold(
      appBar: SearchTopAppBar(
        tapGroupId: _searchTapGroupId,
        controller: _searchController,
        focusNode: _searchFocusNode,
        hintText: _engineController.getSearchHint(_currentScope, _availableRules),
        currentScope: _currentScope,
        onChanged: _onUserSearchInputChanged,
        onSubmitted: _performSearch,
        onClear: () {
          _searchController.clear();
          _dismissSuggestions(clearList: true);
        },
        onSearchPressed: () => _performSearch(_searchController.text),
        onScopeTap: _showScopeSelectorDialog,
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
                    ruleResultsMap: _engineController.ruleResultsMap,
                    onSelectAll: () => setState(() => _activeViewingRule = null),
                    onSelectRule: (r) => setState(() => _activeViewingRule = r),
                    onLongPressRule: (r) => _switchScope(SearchScope.single(r)),
                  ),
                Expanded(
                  child: _isSearching && displayItems.isEmpty
                      ? _buildSearchingState(theme)
                      : displayItems.isNotEmpty
                          ? SearchResultsGrid(
                              items: displayItems,
                              isTv: isTv,
                              isExpanded: isExpanded,
                              onItemTap: _handleResultItemTap,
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

  Widget _buildSearchingState(ThemeData theme) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: theme.colorScheme.primary),
            const SizedBox(height: 16),
            Text(
              '全网多源聚合深度检索中...',
              style: TextStyle(fontSize: 13, color: theme.hintColor),
            ),
          ],
        ),
      );
}
