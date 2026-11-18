import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../core/engine/hiker_isolate_runner.dart';
import '../../core/router/hiker_action.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/network/http_client.dart';
import '../components/col_type_resolver.dart';
import 'search/search_scope.dart';
import 'search/search_scope_selector_dialog.dart';
import 'search/search_rule_filter_bar.dart';
import 'search/search_history_view.dart';

export 'search/search_scope.dart';

/// 移动端与 PC/TV 端海阔原生级多源聚合搜索中心 (Group Search Engine)
/// 100% 对齐海阔 Android 原生架构：
/// 1. 【全网多规则并发聚合】：并发抓取多个规则的 search_find，流式聚合呈现在全网 Tab 与各规则专属 Tab；
/// 2. 【搜索足迹历史持久化】：本地 SQLite 严格记录历史搜索词，支持点击直搜与一键清空；
/// 3. 【实时搜索联想词建议】：键入即时呈现百度联想热搜词；
/// 4. 【全自适应 60 栅格卡片流】：与首页同构支持电影海报、方卡、文字等全 ColType 解析。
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
  final _activeSearches = <HikerIsolateRunner>{};
  int _searchEpoch = 0;

  void _cancelSearches() {
    _searchEpoch++;
    for (final engine in _activeSearches) {
      engine.dispose();
    }
    _activeSearches.clear();
  }

  List<HikerRule> _availableRules = [];
  List<String> _availableGroups = [];

  // 当前搜索范围与正在查看的规则
  SearchScope _currentScope = SearchScope.all();
  HikerRule? _activeViewingRule; // null 表示查看当前范围的聚合总结果，非 null 表示仅查看该单小程序的返回条目

  List<String> _historyKeywords = [];
  List<String> _suggestions = [];
  bool _showSuggestions = false;
  Timer? _suggestionDebounce;
  int _suggestionRequestId = 0;

  // 搜索结果：key 为 rule.id 或 'aggregate' 代表当前范围的聚合池
  final Map<String, List<RuleItem>> _ruleResultsMap = {};
  final Map<RuleItem, HikerRule> _itemRuleMap = HashMap<RuleItem, HikerRule>.identity();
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
    _cancelSearches();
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
      // 保持当前单小程序规则引用的新鲜度
      if (_currentScope.type == SearchScopeType.single && _currentScope.rule != null) {
        final matches = rules.where((r) => r.id == _currentScope.rule!.id);
        if (matches.isNotEmpty) {
          _currentScope = SearchScope.single(matches.first);
        }
      }
    });
  }

  /// 获取当前指定范围下的规则列表
  List<HikerRule> _getScopeRules(SearchScope scope) {
    switch (scope.type) {
      case SearchScopeType.single:
        return scope.rule != null ? [scope.rule!] : [];
      case SearchScopeType.group:
        final g = scope.groupName ?? '默认';
        return _availableRules.where((r) {
          final ruleGroup = (r.group ?? '').trim();
          final effectiveGroup = ruleGroup.isEmpty ? '默认' : ruleGroup;
          return effectiveGroup == g;
        }).toList();
      case SearchScopeType.all:
        return _availableRules;
    }
  }

  /// 过滤出具备搜索能力（拥有 search_url 或 search_find）的规则
  List<HikerRule> _getSearchableRules(List<HikerRule> rules) {
    final filtered = rules.where((r) {
      return (r.searchUrl != null && r.searchUrl!.trim().isNotEmpty) ||
          (r.searchFind != null && r.searchFind!.trim().isNotEmpty);
    }).toList();
    if (filtered.isEmpty && rules.isNotEmpty) {
      return rules;
    }
    return filtered;
  }

  /// 获取搜索输入框的动态占位提示
  String _getSearchHint() {
    switch (_currentScope.type) {
      case SearchScopeType.single:
        return '在「${_currentScope.rule?.title ?? '单小程序'}」中搜索...';
      case SearchScopeType.group:
        final count = _getScopeRules(_currentScope).length;
        return '在「${_currentScope.groupName}」分组中搜索 ($count 个小程序)...';
      case SearchScopeType.all:
        return '全网多源聚合深度检索 (电影/剧集/小说/漫画)...';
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

    if (!_showSuggestions && mounted) {
      setState(() => _showSuggestions = true);
    }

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
          : await _fetchBaiduSuggestions(kw);
      if (!mounted ||
          !_showSuggestions ||
          requestId != _suggestionRequestId ||
          _searchController.text.trim() != kw) {
        return;
      }
      setState(() => _suggestions = list);
    } catch (_) {}
  }

  Future<List<String>> _fetchBaiduSuggestions(String kw) async {
    final uri =
        'https://suggestion.baidu.com/su?wd=${Uri.encodeComponent(kw)}&action=opensearch&ie=utf-8';
    final response = await AppHttpClient.instance.fetchText(uri, silent: true);
    if (response.startsWith('[')) {
      final raw = jsonDecode(response) as List;
      if (raw.length >= 2 && raw[1] is List) {
        return (raw[1] as List).map((e) => e.toString()).take(8).toList();
      }
    }
    return const [];
  }

  /// 执行搜索（支持全网多源聚合、按分组聚合搜索、单个小程序独占搜索）
  Future<void> _performSearch(String keyword) async {
    final clean = keyword.trim();
    if (clean.isEmpty) return;
    _cancelSearches();
    final epoch = _searchEpoch;

    _suggestionDebounce?.cancel();
    _suggestionRequestId++;
    _searchFocusNode.unfocus();
    setState(() {
      _isSearching = true;
      _showSuggestions = false;
      _suggestions = [];
      _ruleResultsMap.clear();
      _itemRuleMap.clear();
      _ruleResultsMap['aggregate'] = [];
      _activeViewingRule = _currentScope.type == SearchScopeType.single ? _currentScope.rule : null;
    });

    // 记录历史
    if (widget.enableDatabase) {
      await AppDatabase.instance.addSearchHistory(clean);
      _loadHistoryAndRules();
    }

    if (!mounted || epoch != _searchEpoch) return;
    // 确定当前待搜索的规则池 (单小程序 vs 整个分组 vs 全网)
    final scopeRules = _getScopeRules(_currentScope);
    final targetRules = _getSearchableRules(scopeRules);

    if (targetRules.isEmpty) {
      if (mounted) {
        setState(() => _isSearching = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('当前范围（${_currentScope.label}）暂无可用的小程序规则')),
        );
      }
      return;
    }

    // Stream completed sources with bounded QuickJS concurrency.
    var nextRule = 0;
    await Future.wait(targetRules.take(3).map((_) async {
      while (mounted && epoch == _searchEpoch && nextRule < targetRules.length) {
        await _searchSingleRule(targetRules[nextRule++], clean, epoch);
      }
    }));

    if (mounted && epoch == _searchEpoch) {
      setState(() {
        _isSearching = false;
      });
    }
  }

  Future<void> _searchSingleRule(HikerRule rule, String keyword, int epoch) async {
    final engine = HikerIsolateRunner(rule: rule, timeout: const Duration(seconds: 40));
    _activeSearches.add(engine);
    try {
      String searchUrl = rule.searchUrl ?? 'hiker://empty';
      if (searchUrl.contains('**')) {
        searchUrl = searchUrl.replaceAll('**', keyword);
      } else if (searchUrl.contains('fypage')) {
        searchUrl = searchUrl.replaceAll('fypage', '1');
      }

      await engine.initSandbox(
        currentUrl: searchUrl,
        page: 1,
        keyword: keyword,
        input: searchUrl,
        myType: 'search',
      );

      String searchCode = rule.searchFind ?? '';
      if (searchCode.isEmpty) {
        searchCode = "\$.require('search').searchOne(MY_RULE, MY_KEYWORD, 1)";
      }

      final items = await engine.executeCode(searchCode);
      if (mounted && epoch == _searchEpoch && items.isNotEmpty) {
        setState(() {
          for (final it in items) {
            _itemRuleMap[it] = rule;
          }
          _ruleResultsMap[rule.id] = items;
          // 合并进当前聚合结果池
          final allList = _ruleResultsMap['aggregate'] ?? [];
          _ruleResultsMap['aggregate'] = List<RuleItem>.from(allList)..addAll(items);
        });
      }
    } catch (e) {
      debugPrint('[SearchPage] search rule "${rule.title}" error: $e');
    } finally {
      _activeSearches.remove(engine);
      engine.dispose();
    }
  }

  /// 弹出搜索范围与模式选择器 (全网聚合 vs 整个分组 vs 单个小程序)
  Future<void> _showScopeSelectorDialog() async {
    await SearchScopeSelectorDialog.show(
      context: context,
      currentScope: _currentScope,
      availableRules: _availableRules,
      availableGroups: _availableGroups,
      onScopeSelected: _switchScope,
    );
  }

  void _switchScope(SearchScope newScope) {
    setState(() {
      _currentScope = newScope;
      _activeViewingRule = newScope.type == SearchScopeType.single ? newScope.rule : null;
    });
    // 如果输入框已有关键词，切换范围后自动触发重新搜索
    final currentText = _searchController.text.trim();
    if (currentText.isNotEmpty) {
      _performSearch(currentText);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);
    final canPop = Navigator.of(context).canPop();

    // 计算当前展示的条目列表 (聚合视图 vs 单小程序视图)
    List<RuleItem> displayItems = [];
    if (_activeViewingRule == null) {
      displayItems = _ruleResultsMap['aggregate'] ?? [];
    } else {
      displayItems = _ruleResultsMap[_activeViewingRule!.id] ?? [];
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TapRegion(
          groupId: _searchTapGroupId,
          child: Container(
            height: 40,
            margin: EdgeInsets.only(left: canPop ? 0 : 14, right: 8),
            decoration: BoxDecoration(
              color: isDark
                  ? theme.colorScheme.surfaceContainerHighest.withOpacity(0.35)
                  : theme.colorScheme.surfaceContainerHighest.withOpacity(0.65),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
              ),
            ),
            child: Row(
              children: [
                const SizedBox(width: 12),
                Icon(Icons.search_rounded, size: 19, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _searchController,
                    focusNode: _searchFocusNode,
                    autofocus: false,
                    style: const TextStyle(fontSize: 13.5),
                    decoration: InputDecoration(
                      filled: false,
                      isDense: true,
                      contentPadding: EdgeInsets.zero,
                      hintText: _getSearchHint(),
                      hintStyle: TextStyle(fontSize: 13, color: theme.hintColor.withOpacity(0.7)),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                    onChanged: _onUserSearchInputChanged,
                    onSubmitted: _performSearch,
                  ),
                ),
                if (_searchController.text.isNotEmpty)
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 18),
                    visualDensity: VisualDensity.compact,
                    constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    padding: EdgeInsets.zero,
                    onPressed: () {
                      _searchController.clear();
                      _dismissSuggestions(clearList: true);
                    },
                  ),
              ],
            ),
          ),
        ),
        actions: [
          // 整合式搜索与范围切换组合胶囊 (解决三者挤压，点击搜索直接执行，点击展开图标呼出选择器)
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Container(
              height: 36,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary,
                borderRadius: BorderRadius.circular(18),
                boxShadow: [
                  BoxShadow(
                    color: theme.colorScheme.primary.withOpacity(0.22),
                    blurRadius: 5,
                    offset: const Offset(0, 1.5),
                  ),
                ],
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // 1. 搜索触发区：点击执行搜索
                  FilledButton(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 11),
                      shape: const RoundedRectangleBorder(
                        borderRadius: BorderRadius.horizontal(left: Radius.circular(18)),
                      ),
                      minimumSize: const Size(0, 36),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    onPressed: () => _performSearch(_searchController.text),
                    child: Text(
                      '搜索',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.onPrimary,
                      ),
                    ),
                  ),

                  // 优雅细分割线
                  Container(
                    width: 1,
                    height: 16,
                    color: theme.colorScheme.onPrimary.withOpacity(0.28),
                  ),

                  // 2. 展开切换范围弹窗区：展示当前范围并触发选择弹窗
                  InkWell(
                    onTap: _showScopeSelectorDialog,
                    borderRadius: const BorderRadius.horizontal(right: Radius.circular(18)),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(7, 0, 8, 0),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _currentScope.icon,
                            size: 13,
                            color: theme.colorScheme.onPrimary.withOpacity(0.9),
                          ),
                          const SizedBox(width: 3),
                          Text(
                            _currentScope.shortLabel,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.onPrimary,
                            ),
                          ),
                          const SizedBox(width: 1),
                          Icon(
                            Icons.arrow_drop_down_rounded,
                            size: 18,
                            color: theme.colorScheme.onPrimary,
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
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
                // 1. 规则筛选标签栏 (当前范围聚合 vs 组内各个小程序)
                if (_currentScope.type != SearchScopeType.single)
                  SearchRuleFilterBar(
                    currentScope: _currentScope,
                    scopeRules: _getScopeRules(_currentScope),
                    activeViewingRule: _activeViewingRule,
                    ruleResultsMap: _ruleResultsMap,
                    onSelectAll: () => setState(() => _activeViewingRule = null),
                    onSelectRule: (r) => setState(() => _activeViewingRule = r),
                    onLongPressRule: (r) => _switchScope(SearchScope.single(r)),
                  ),

                // 2. 搜索中状态 / 搜索结果 / 默认历史与推荐
                Expanded(
                  child: _isSearching && displayItems.isEmpty
                      ? _buildSearchingState(theme)
                      : displayItems.isNotEmpty
                          ? _buildResultsGrid(displayItems, isTv, isExpanded)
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

          // 3. 实时搜索联想词下拉浮层
          if (_showSuggestions && _suggestions.isNotEmpty)
            _buildSuggestionsOverlay(theme, isDark),
        ],
      ),
    );
  }


  /// 搜索结果 60 栅格列表
  Widget _buildResultsGrid(List<RuleItem> items, bool isTv, bool isExpanded) {
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(horizontal: isTv ? 24 : (isExpanded ? 20 : 12), vertical: 8),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: isTv ? 1680 : double.infinity,
          ),
          child: LayoutBuilder(
            builder: (ctx, constraints) {
              return StaggeredGrid.count(
                crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                mainAxisSpacing: isTv ? 14 : 8,
                crossAxisSpacing: isTv ? 14 : 8,
                children: ColTypeResolver.buildFlowTiles(
                  context: context,
                  items: items,
                  availableWidth: constraints.maxWidth,
                  onItemTap: (item) {
                    final parentRule = _itemRuleMap[item] ?? _activeViewingRule ?? (_availableRules.isNotEmpty ? _availableRules.first : null);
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
                          arguments: {
                            'videoUrl': url,
                            'title': title,
                            'ruleTitle': parentRule.title,
                            'detailUrl': item.url,
                          },
                        );
                      },
                    );
                  },
                ),
              );
            },
          ),
        ),
      ),
    );
  }


  /// 搜索联想词下拉浮层
  Widget _buildSuggestionsOverlay(ThemeData theme, bool isDark) {
    return Positioned(
      top: 0,
      left: 14,
      right: 14,
      child: TapRegion(
        groupId: _searchTapGroupId,
        onTapOutside: (_) {
          _searchFocusNode.unfocus();
          _dismissSuggestions();
        },
        child: Material(
          elevation: 8,
          borderRadius: BorderRadius.circular(16),
          color: isDark ? theme.colorScheme.surface : theme.cardColor,
          child: Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark ? Colors.white.withOpacity(0.1) : Colors.black.withOpacity(0.08),
              ),
            ),
            child: ListView.separated(
              shrinkWrap: true,
              padding: const EdgeInsets.symmetric(vertical: 4),
              itemCount: _suggestions.length,
              separatorBuilder: (_, __) => Divider(height: 1, color: theme.dividerColor.withOpacity(0.2)),
              itemBuilder: (ctx, i) {
                final s = _suggestions[i];
                return ListTile(
                  dense: true,
                  leading: Icon(Icons.search_rounded, size: 18, color: theme.hintColor),
                  title: Text(s, style: const TextStyle(fontSize: 13.5)),
                  trailing: const Icon(Icons.north_west_rounded, size: 14, color: Colors.grey),
                  onTap: () {
                    _searchController.text = s;
                    _performSearch(s);
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchingState(ThemeData theme) {
    return Center(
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
}
