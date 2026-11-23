import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../core/router/hiker_action.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../components/col_type_resolver.dart';
import '../components/tv_focusable_card.dart';
import 'search/search_scope.dart';
import 'search/search_engine_controller.dart';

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
  late final FocusNode _searchFocusNode;
  late final FocusNode _actionFocusNode;
  final SearchEngineController _engineController = SearchEngineController();

  void _cancelSearches() {
    _engineController.cancelSearches();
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

  // 搜索结果：委托给 SearchEngineController 管理
  Map<String, List<RuleItem>> get _ruleResultsMap => _engineController.ruleResultsMap;
  Map<RuleItem, HikerRule> get _itemRuleMap => _engineController.itemRuleMap;
  bool _isSearching = false;
  bool _hasSearched = false;
  String _lastInputText = '';
  int _selectedRankCategoryIndex = 0;

  static const List<Map<String, dynamic>> _rankCategories = [
    {
      'title': '热播影视榜',
      'icon': Icons.movie_filter_rounded,
      'color': Colors.redAccent,
      'items': [
        {'title': '流浪地球 2', 'sub': '4K杜比 · 50岁以上出列', 'hot': '985万热度', 'tag': '科幻巨制', 'score': '9.3'},
        {'title': '繁花', 'sub': '王家卫执导 · 黄河路风云', 'hot': '942万热度', 'tag': '年代传奇', 'score': '9.2'},
        {'title': '沙丘 2', 'sub': 'IMAX全景声 · 厄拉科斯救世主', 'hot': '910万热度', 'tag': '史诗科幻', 'score': '9.0'},
        {'title': '奥本海默', 'sub': '诺兰执导 · 盗火者的宿命', 'hot': '886万热度', 'tag': '传记历史', 'score': '9.1'},
        {'title': '庆余年 第二季', 'sub': '范闲京都朝堂绝境破局', 'hot': '865万热度', 'tag': '权谋古装', 'score': '8.8'},
        {'title': '周处除三害', 'sub': '阮经天主演 · 硬核动作', 'hot': '820万热度', 'tag': '犯罪动作', 'score': '8.7'},
      ],
    },
    {
      'title': '高分动漫榜',
      'icon': Icons.animation_rounded,
      'color': Colors.deepOrangeAccent,
      'items': [
        {'title': '咒术回战 第二季', 'sub': '涩谷事变篇 · 巅峰对决', 'hot': '960万热度', 'tag': '热血奇幻', 'score': '9.4'},
        {'title': '葬送的芙莉莲', 'sub': '长寿精灵旅途与记忆诗篇', 'hot': '935万热度', 'tag': '治愈神作', 'score': '9.6'},
        {'title': '进击的巨人 最终季', 'sub': '完结篇后篇 · 自由的代价', 'hot': '918万热度', 'tag': '热血史诗', 'score': '9.8'},
        {'title': '鬼灭之刃 柱训练篇', 'sub': '九柱集结 · 迎战无限城', 'hot': '890万热度', 'tag': '燃爆热血', 'score': '9.2'},
        {'title': '间谍过家家 代号白', 'sub': '阿尼亚全家大冒险', 'hot': '850万热度', 'tag': '日常搞笑', 'score': '8.8'},
        {'title': '铃芽之旅', 'sub': '新海诚灾难与救赎三部曲', 'hot': '830万热度', 'tag': '奇幻冒险', 'score': '9.0'},
      ],
    },
    {
      'title': '神作美剧榜',
      'icon': Icons.tv_rounded,
      'color': Colors.indigoAccent,
      'items': [
        {'title': '绝命毒师', 'sub': '高智商化学老师犯罪神剧', 'hot': '972万热度', 'tag': '高分必看', 'score': '9.6'},
        {'title': '权力的游戏', 'sub': '维斯特洛大陆凛冬将至', 'hot': '940万热度', 'tag': '奇幻史诗', 'score': '9.3'},
        {'title': '漫长的季节', 'sub': '辛爽执导 · 东北往事回响', 'hot': '925万热度', 'tag': '生活悬疑', 'score': '9.4'},
        {'title': '怪奇物语', 'sub': '霍金斯小镇逆世界冒险', 'hot': '895万热度', 'tag': '复古科幻', 'score': '9.2'},
        {'title': '黑镜', 'sub': '科技寓言与人性深度剖析', 'hot': '870万热度', 'tag': '脑洞惊悚', 'score': '9.4'},
        {'title': '三体', 'sub': '不要回答 · 宇宙级文明对决', 'hot': '840万热度', 'tag': '硬核科幻', 'score': '8.9'},
      ],
    },
  ];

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
    _searchFocusNode = FocusNode(onKeyEvent: _handleSearchInputKeyEvent);
    _actionFocusNode = FocusNode(onKeyEvent: _handleActionKeyEvent);
    _searchFocusNode.addListener(_onSearchFocusChanged);
    _actionFocusNode.addListener(_onSearchFocusChanged);

    if (_searchController.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _performSearch(_searchController.text);
      });
    }
  }

  void _onSearchFocusChanged() {
    if (!mounted) return;
    setState(() {});
  }

  KeyEventResult _handleSearchInputKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    // 1. 向下键：逃逸到下方列表，绝不锁死
    if (key == LogicalKeyboardKey.arrowDown) {
      final moved = node.focusInDirection(TraversalDirection.down);
      if (!moved) {
        FocusScope.of(context).nextFocus();
      }
      return KeyEventResult.handled;
    }

    // 2. 向上键：逃逸到上方返回按钮
    if (key == LogicalKeyboardKey.arrowUp) {
      final moved = node.focusInDirection(TraversalDirection.up);
      if (!moved) {
        FocusScope.of(context).previousFocus();
      }
      return KeyEventResult.handled;
    }

    // 3. 向右键：当光标处于末尾或文本为空时，转移至右侧操作胶囊
    if (key == LogicalKeyboardKey.arrowRight) {
      final textLen = _searchController.text.length;
      final sel = _searchController.selection;
      if (textLen == 0 || (sel.isValid && sel.baseOffset >= textLen)) {
        _actionFocusNode.requestFocus();
        return KeyEventResult.handled;
      }
    }

    // 4. Escape / TV 返回键：取消编辑态并失焦
    if (key == LogicalKeyboardKey.escape) {
      _searchFocusNode.unfocus();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  KeyEventResult _handleActionKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;

    // 1. 向左键：返回至左侧输入框
    if (key == LogicalKeyboardKey.arrowLeft) {
      _searchFocusNode.requestFocus();
      return KeyEventResult.handled;
    }

    // 2. 向下键：逃逸到下方列表
    if (key == LogicalKeyboardKey.arrowDown) {
      final moved = node.focusInDirection(TraversalDirection.down);
      if (!moved) {
        FocusScope.of(context).nextFocus();
      }
      return KeyEventResult.handled;
    }

    // 3. 向上键：逃逸到上方返回按钮
    if (key == LogicalKeyboardKey.arrowUp) {
      final moved = node.focusInDirection(TraversalDirection.up);
      if (!moved) {
        FocusScope.of(context).previousFocus();
      }
      return KeyEventResult.handled;
    }

    // 4. 确定键：执行搜索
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
    _cancelSearches();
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
  List<HikerRule> _getScopeRules(SearchScope scope) =>
      _engineController.getScopeRules(scope, _availableRules);

  /// 过滤出具备搜索能力（拥有 search_url 或 search_find）的规则
  List<HikerRule> _getSearchableRules(List<HikerRule> rules) =>
      _engineController.getSearchableRules(rules);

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

  Future<List<String>> _fetchBaiduSuggestions(String kw) =>
      SearchEngineController.fetchBaiduSuggestions(kw);

  /// 执行搜索（支持全网多源聚合、按分组聚合搜索、单个小程序独占搜索）
  Future<void> _performSearch(String keyword) async {
    final clean = keyword.trim();
    if (clean.isEmpty) return;
    _cancelSearches();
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

    // 记录历史
    if (widget.enableDatabase) {
      await AppDatabase.instance.addSearchHistory(clean);
      _loadHistoryAndRules();
    }

    if (!mounted || epoch != _engineController.currentEpoch) return;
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
      setState(() {
        _isSearching = false;
      });
    }
  }

  /// 弹出搜索范围与模式选择器 (全网聚合 vs 整个分组 vs 单个小程序)
  Future<void> _showScopeSelectorDialog() async {
    await showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 20),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.primary.withOpacity(0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.tune_rounded, color: Theme.of(context).colorScheme.primary),
                      ),
                      const SizedBox(width: 12),
                      const Text(
                        '选择搜索范围与模式',
                        style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // 1. 全网多源聚合模式
                  _buildScopeOptionTile(
                    title: '全网多源聚合搜索',
                    subtitle: '并发检索全库所有可用小程序规则 (共 ${_availableRules.length} 个)',
                    icon: Icons.all_inclusive_rounded,
                    isSelected: _currentScope.type == SearchScopeType.all,
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _switchScope(SearchScope.all());
                    },
                  ),
                  const SizedBox(height: 14),

                  // 2. 按整个分组聚合搜索 (对齐 PC 端标准分组体系与自定义分组)
                  Text(
                    '按整个分组的小程序搜索：',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Theme.of(context).hintColor),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _availableGroups.map((group) {
                      final groupRules = _availableRules.where((r) {
                        final g = (r.group ?? '').trim();
                        return (g.isEmpty ? '默认' : g) == group;
                      }).toList();
                      final isSelected = _currentScope.type == SearchScopeType.group && _currentScope.groupName == group;

                      return ChoiceChip(
                        avatar: Icon(
                          isSelected ? Icons.check_circle_rounded : Icons.folder_special_outlined,
                          size: 16,
                          color: isSelected ? Colors.white : Theme.of(context).colorScheme.primary,
                        ),
                        label: Text('$group (${groupRules.length})'),
                        selected: isSelected,
                        onSelected: (selected) {
                          if (selected) {
                            Navigator.of(ctx).pop();
                            _switchScope(SearchScope.group(group));
                          }
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 14),

                  // 3. 按单个小程序搜索
                  Text(
                    '按单个小程序规则搜索：',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Theme.of(context).hintColor),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _availableRules.map((rule) {
                      final isSelected = _currentScope.type == SearchScopeType.single && _currentScope.rule?.id == rule.id;

                      return ChoiceChip(
                        avatar: Icon(
                          isSelected ? Icons.check_circle_rounded : Icons.extension_outlined,
                          size: 15,
                          color: isSelected ? Colors.white : Theme.of(context).colorScheme.primary,
                        ),
                        label: Text(rule.title),
                        selected: isSelected,
                        onSelected: (selected) {
                          if (selected) {
                            Navigator.of(ctx).pop();
                            _switchScope(SearchScope.single(rule));
                          }
                        },
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
        );
      },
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

  Widget _buildScopeOptionTile({
    required String title,
    required String subtitle,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected
              ? theme.colorScheme.primary.withOpacity(0.08)
              : theme.colorScheme.surfaceVariant.withOpacity(0.3),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected ? theme.colorScheme.primary : theme.dividerColor.withOpacity(0.1),
            width: isSelected ? 1.5 : 0.8,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, color: isSelected ? theme.colorScheme.primary : theme.hintColor, size: 22),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w600,
                      fontSize: 14,
                      color: isSelected ? theme.colorScheme.primary : null,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(fontSize: 11.5, color: theme.hintColor)),
                ],
              ),
            ),
            if (isSelected)
              Icon(Icons.check_circle_rounded, color: theme.colorScheme.primary, size: 20),
          ],
        ),
      ),
    );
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
        leading: canPop
            ? Padding(
                padding: const EdgeInsets.all(6),
                child: TvFocusable(
                  borderRadius: BorderRadius.circular(20),
                  scaleMultiplier: isTv ? 1.15 : 1.05,
                  showFocusBorder: isTv,
                  onTap: () => Navigator.of(context).pop(),
                  child: const Center(
                    child: Icon(Icons.arrow_back_ios_new_rounded, size: 18),
                  ),
                ),
              )
            : null,
        title: TapRegion(
          groupId: _searchTapGroupId,
          child: Container(
            height: 40,
            margin: EdgeInsets.only(left: canPop ? 0 : 14, right: 8),
            decoration: BoxDecoration(
              color: isDark
                  ? theme.colorScheme.surfaceVariant.withOpacity(0.35)
                  : theme.colorScheme.surfaceVariant.withOpacity(0.65),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: _searchFocusNode.hasFocus
                    ? theme.colorScheme.primary
                    : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
                width: _searchFocusNode.hasFocus ? 1.8 : 1.0,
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
                      _cancelSearches();
                      _engineController.clearResults();
                      setState(() {
                        _isSearching = false;
                        _hasSearched = false;
                        _activeViewingRule = null;
                      });
                      _dismissSuggestions(clearList: true);
                    },
                  ),
              ],
            ),
          ),
        ),
        actions: [
          // 整合式搜索与范围切换组合胶囊 (支持 TV 空间寻焦，遥控按键直达，绝不锁死)
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: TvFocusable(
              focusNode: _actionFocusNode,
              onTap: () => _performSearch(_searchController.text),
              borderRadius: BorderRadius.circular(18),
              scaleMultiplier: 1.06,
              showFocusBorder: isTv,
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
                    InkWell(
                      onTap: () => _performSearch(_searchController.text),
                      borderRadius: const BorderRadius.horizontal(left: Radius.circular(18)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 11),
                        child: Text(
                          '搜索',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.onPrimary,
                          ),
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
                // 1. 规则筛选标签栏 (单小程序独占搜索时完全隐藏；全网/分组聚合时展示)
                if (_currentScope.type != SearchScopeType.single) _buildRuleFilterBar(theme, isDark),

                // 2. 搜索中状态 / 搜索结果 / 默认历史与推荐
                Expanded(
                  child: _isSearching && displayItems.isEmpty
                      ? _buildSearchingState(theme)
                      : displayItems.isNotEmpty
                          ? _buildResultsGrid(displayItems, isTv, isExpanded)
                          : _hasSearched
                              ? _buildEmptyState(theme, isDark)
                              : _buildHistoryAndRecommendations(theme, isDark),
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

  /// 规则聚合过滤 Tab (支持聚合总览与各规则独立切换)
  Widget _buildRuleFilterBar(ThemeData theme, bool isDark) {
    if (_currentScope.type == SearchScopeType.single) {
      return const SizedBox.shrink();
    }

    final scopeRules = _getScopeRules(_currentScope);
    final aggregateCount = _ruleResultsMap['aggregate']?.length ?? 0;

    String aggregateLabel;
    switch (_currentScope.type) {
      case SearchScopeType.all:
        aggregateLabel = '全网聚合 ($aggregateCount)';
        break;
      case SearchScopeType.group:
        aggregateLabel = '${_currentScope.groupName}组聚合 ($aggregateCount)';
        break;
      case SearchScopeType.single:
        aggregateLabel = '';
        break;
    }

    return Container(
      height: 46,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        children: [
          _buildRuleChip(
            label: aggregateLabel,
            isSelected: _activeViewingRule == null,
            onTap: () {
              setState(() {
                _activeViewingRule = null;
              });
            },
            theme: theme,
            isDark: isDark,
          ),
          const SizedBox(width: 8),
          ...scopeRules.map((r) {
            final count = _ruleResultsMap[r.id]?.length ?? 0;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _buildRuleChip(
                label: '${r.title}${count > 0 ? ' ($count)' : ''}',
                isSelected: _activeViewingRule?.id == r.id,
                onTap: () {
                  setState(() {
                    _activeViewingRule = r;
                  });
                },
                onLongPress: () {
                  // 长按可快捷设为当前单小程序独占搜索
                  _switchScope(SearchScope.single(r));
                },
                theme: theme,
                isDark: isDark,
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildRuleChip({
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
    required ThemeData theme,
    required bool isDark,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isSelected
              ? theme.colorScheme.primary
              : (isDark
                  ? theme.colorScheme.surfaceVariant.withOpacity(0.35)
                  : theme.colorScheme.surfaceVariant.withOpacity(0.6)),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSelected
                ? theme.colorScheme.primary
                : (isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06)),
            width: 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
            color: isSelected
                ? theme.colorScheme.onPrimary
                : theme.textTheme.bodyMedium?.color?.withOpacity(0.85),
          ),
        ),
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
                      currentItems: items,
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

  /// 搜索足迹历史与热词推荐
  Widget _buildHistoryAndRecommendations(ThemeData theme, bool isDark) {
    final currentRankCategory = _rankCategories[_selectedRankCategoryIndex.clamp(0, _rankCategories.length - 1)];
    final List<Map<String, dynamic>> rankItems = List<Map<String, dynamic>>.from(currentRankCategory['items'] ?? []);

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. 搜索历史
              if (_historyKeywords.isNotEmpty) ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.history_rounded, size: 18, color: theme.colorScheme.primary),
                        const SizedBox(width: 6),
                        const Text('搜索历史', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                      ],
                    ),
                    IconButton(
                      icon: const Icon(Icons.delete_outline_rounded, size: 18),
                      tooltip: '清空历史',
                      splashRadius: 16,
                      onPressed: () async {
                        await AppDatabase.instance.clearSearchHistory();
                        _loadHistoryAndRules();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: _historyKeywords.map((kw) {
                    return InputChip(
                      label: Text(kw, style: const TextStyle(fontSize: 12)),
                      backgroundColor: isDark
                          ? theme.colorScheme.surfaceVariant.withOpacity(0.3)
                          : theme.colorScheme.surfaceVariant.withOpacity(0.5),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      onPressed: () {
                        _searchController.text = kw;
                        _performSearch(kw);
                      },
                      onDeleted: () async {
                        await AppDatabase.instance.removeSearchHistory(kw);
                        _loadHistoryAndRules();
                      },
                    );
                  }).toList(),
                ),
                const SizedBox(height: 24),
              ],

              // 2. 热门发现
              const Row(
                children: [
                  Icon(Icons.local_fire_department_rounded, size: 18, color: Colors.deepOrange),
                  SizedBox(width: 6),
                  Text('热门发现', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  '流浪地球 2',
                  '繁花',
                  '咒术回战',
                  '沙丘 2',
                  '奥本海默',
                  '庆余年',
                  '三体',
                  '黑神话悟空',
                  '进击的巨人',
                ].map((tag) {
                  return ActionChip(
                    label: Text(tag, style: const TextStyle(fontSize: 12)),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    onPressed: () {
                      _searchController.text = tag;
                      _performSearch(tag);
                    },
                  );
                }).toList(),
              ),
              const SizedBox(height: 28),

              // 3. 全网热度风向标排行榜
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: (currentRankCategory['color'] as Color? ?? Colors.redAccent).withOpacity(0.15),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(
                          currentRankCategory['icon'] as IconData? ?? Icons.trending_up_rounded,
                          size: 17,
                          color: currentRankCategory['color'] as Color? ?? Colors.redAccent,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const Text(
                        '全网热搜风向标',
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                  // 分类切换指示
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: List.generate(_rankCategories.length, (idx) {
                      final cat = _rankCategories[idx];
                      final isCatSelected = idx == _selectedRankCategoryIndex;
                      return Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 4),
                          label: Text(
                            cat['title'] as String,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: isCatSelected ? FontWeight.bold : FontWeight.normal,
                              color: isCatSelected ? theme.colorScheme.primary : theme.hintColor,
                            ),
                          ),
                          selected: isCatSelected,
                          onSelected: (selected) {
                            if (selected && mounted) {
                              setState(() => _selectedRankCategoryIndex = idx);
                            }
                          },
                        ),
                      );
                    }),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // 响应式双列或单列排行榜栅格
              LayoutBuilder(
                builder: (context, constraints) {
                  final isWide = constraints.maxWidth >= 640;
                  final crossAxisCount = isWide ? 2 : 1;
                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: rankItems.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxisCount,
                      mainAxisExtent: 64,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 8,
                    ),
                    itemBuilder: (ctx, index) {
                      final item = rankItems[index];
                      final rankNumber = index + 1;
                      Color rankColor;
                      if (rankNumber == 1) {
                        rankColor = const Color(0xFFFF4D4F); // 冠军红
                      } else if (rankNumber == 2) {
                        rankColor = const Color(0xFFFF7A45); // 亚军橙
                      } else if (rankNumber == 3) {
                        rankColor = const Color(0xFFFAAD14); // 季军金
                      } else {
                        rankColor = theme.hintColor.withOpacity(0.5);
                      }

                      return InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () {
                          final kw = item['title'] as String;
                          _searchController.text = kw;
                          _performSearch(kw);
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: isDark
                                ? theme.colorScheme.surfaceVariant.withOpacity(0.2)
                                : theme.colorScheme.surfaceVariant.withOpacity(0.4),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: isDark
                                  ? Colors.white.withOpacity(0.04)
                                  : Colors.black.withOpacity(0.04),
                            ),
                          ),
                          child: Row(
                            children: [
                              // 排名序号
                              SizedBox(
                                width: 24,
                                child: Text(
                                  '$rankNumber',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w900,
                                    color: rankColor,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              // 标题与副标题
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            item['title'] as String,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize: 13.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                        ),
                                        if (item['tag'] != null) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                                            decoration: BoxDecoration(
                                              color: theme.colorScheme.primary.withOpacity(0.1),
                                              borderRadius: BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              item['tag'] as String,
                                              style: TextStyle(
                                                fontSize: 10,
                                                color: theme.colorScheme.primary,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      item['sub'] as String,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: theme.hintColor.withOpacity(0.85),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              // 评分/热度
                              Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.star_rounded, size: 13, color: Colors.amber),
                                      const SizedBox(width: 2),
                                      Text(
                                        item['score'] as String,
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.amber,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item['hot'] as String,
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: theme.hintColor.withOpacity(0.7),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
              const SizedBox(height: 24),
            ],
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

  void _switchToGlobalScopeAndSearch() {
    setState(() {
      _currentScope = SearchScope.all();
      _activeViewingRule = null;
    });
    final kw = _searchController.text.trim();
    if (kw.isNotEmpty) {
      _performSearch(kw);
    }
  }

  Widget _buildEmptyState(ThemeData theme, bool isDark) {
    final queryText = _searchController.text.trim();
    final isScoped = _currentScope.type != SearchScopeType.all;

    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withOpacity(0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.search_off_rounded,
                size: 48,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              '未找到相关内容',
              style: TextStyle(
                fontSize: 17,
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '在「${_currentScope.label}」中未检索到与「$queryText」匹配的条目',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: theme.hintColor,
              ),
            ),
            if (isScoped) ...[
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: _switchToGlobalScopeAndSearch,
                icon: const Icon(Icons.travel_explore_rounded, size: 18),
                label: const Text('一键切换为全网多源聚合搜索'),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                ),
              ),
            ] else ...[
              const SizedBox(height: 16),
              Text(
                '建议精简关键词、检查错别字，或导入更多小程序规则源',
                style: TextStyle(fontSize: 12, color: theme.hintColor.withOpacity(0.8)),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
