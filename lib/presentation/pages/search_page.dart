import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../../core/engine/js_engine.dart';
import '../../core/router/hiker_action.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/network/http_client.dart';
import '../components/col_type_resolver.dart';

/// 移动端与 PC/TV 端海阔原生级多源聚合搜索中心 (Group Search Engine)
/// 100% 对齐海阔 Android 原生架构：
/// 1. 【全网多规则并发聚合】：并发抓取多个规则的 search_find，流式聚合呈现在全网 Tab 与各规则专属 Tab；
/// 2. 【搜索足迹历史持久化】：本地 SQLite 严格记录历史搜索词，支持点击直搜与一键清空；
/// 3. 【实时搜索联想词建议】：键入即时呈现百度/搜狗联想热搜词；
/// 4. 【全自适应 60 栅格卡片流】：与首页同构支持电影海报、方卡、文字等全 ColType 解析与长按菜单。
class SearchPage extends StatefulWidget {
  final HikerRule? rule;
  final String? initialKeyword;

  const SearchPage({super.key, this.rule, this.initialKeyword});

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> with SingleTickerProviderStateMixin {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  List<HikerRule> _availableRules = [];
  HikerRule? _selectedRule; // null 表示“全部聚合”模式

  List<String> _historyKeywords = [];
  List<String> _suggestions = [];

  // 搜索结果：key 为 rule.id（'all' 代表全网合并）
  final Map<String, List<RuleItem>> _ruleResultsMap = {};
  bool _isSearching = false;

  @override
  void initState() {
    super.initState();
    _selectedRule = widget.rule;
    if (widget.initialKeyword != null && widget.initialKeyword!.isNotEmpty) {
      _searchController.text = widget.initialKeyword!;
    }
    _loadHistoryAndRules();
    _searchController.addListener(_onSearchInputChanged);

    if (_searchController.text.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _performSearch(_searchController.text);
      });
    }
  }

  @override
  void dispose() {
    _searchController.removeListener(_onSearchInputChanged);
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadHistoryAndRules() async {
    final history = await AppDatabase.instance.getSearchHistory();
    final rules = await AppDatabase.instance.getAllRules();
    if (!mounted) return;
    setState(() {
      _historyKeywords = history;
      _availableRules = rules;
    });
  }

  void _onSearchInputChanged() {
    final text = _searchController.text.trim();
    if (text.isEmpty) {
      if (_suggestions.isNotEmpty && mounted) {
        setState(() => _suggestions = []);
      }
      return;
    }
    _fetchSuggestions(text);
  }

  Future<void> _fetchSuggestions(String kw) async {
    try {
      final uri = 'https://suggestion.baidu.com/su?wd=${Uri.encodeComponent(kw)}&action=opensearch';
      final response = await AppHttpClient.instance.fetchText(uri);
      if (response != null && response.startsWith('[')) {
        final raw = jsonDecode(response) as List;
        if (raw.length >= 2 && raw[1] is List) {
          final list = (raw[1] as List).map((e) => e.toString()).take(8).toList();
          if (mounted) setState(() => _suggestions = list);
        }
      }
    } catch (_) {}
  }

  /// 执行搜索（单规则或全网聚合并发搜）
  Future<void> _performSearch(String keyword) async {
    final clean = keyword.trim();
    if (clean.isEmpty) return;

    _searchFocusNode.unfocus();
    setState(() {
      _isSearching = true;
      _suggestions = [];
      _ruleResultsMap.clear();
      _ruleResultsMap['all'] = [];
    });

    // 记录历史
    await AppDatabase.instance.addSearchHistory(clean);
    _loadHistoryAndRules();

    // 确定待搜索的规则池
    List<HikerRule> targetRules = [];
    if (_selectedRule != null) {
      targetRules = [_selectedRule!];
    } else {
      // 聚合模式：优先选取有 search_url 或 search_find 的规则
      targetRules = _availableRules.where((r) {
        return (r.searchUrl != null && r.searchUrl!.isNotEmpty) ||
            (r.searchFind != null && r.searchFind!.isNotEmpty);
      }).take(10).toList();

      if (targetRules.isEmpty && _availableRules.isNotEmpty) {
        targetRules = _availableRules.take(5).toList();
      }
    }

    // 并发启动规则搜索
    final futures = targetRules.map((r) => _searchSingleRule(r, clean));
    await Future.wait(futures);

    if (mounted) {
      setState(() {
        _isSearching = false;
      });
    }
  }

  Future<void> _searchSingleRule(HikerRule rule, String keyword) async {
    final engine = HikerJsEngine(rule: rule);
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
      );

      String searchCode = rule.searchFind ?? '';
      if (searchCode.isEmpty) {
        searchCode = "\$.require('search').searchOne(MY_RULE, '$keyword', 1)";
      }

      final items = await engine.executeCode(searchCode);
      if (mounted && items.isNotEmpty) {
        setState(() {
          _ruleResultsMap[rule.id] = items;
          // 合并进全部聚合池
          final allList = _ruleResultsMap['all'] ?? [];
          _ruleResultsMap['all'] = List<RuleItem>.from(allList)..addAll(items);
        });
      }
    } catch (e) {
      debugPrint('[SearchPage] search rule "${rule.title}" error: $e');
    } finally {
      engine.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isExpanded = DeviceProfile.isExpanded(context);
    final isTv = DeviceProfile.isTv(context);

    // 计算当前展示的条目列表
    List<RuleItem> displayItems = [];
    if (_selectedRule == null) {
      displayItems = _ruleResultsMap['all'] ?? [];
    } else {
      displayItems = _ruleResultsMap[_selectedRule!.id] ?? [];
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Container(
          height: 42,
          margin: const EdgeInsets.only(right: 8),
          decoration: BoxDecoration(
            color: isDark
                ? theme.colorScheme.surfaceVariant.withOpacity(0.35)
                : theme.colorScheme.surfaceVariant.withOpacity(0.65),
            borderRadius: BorderRadius.circular(21),
            border: Border.all(
              color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.06),
            ),
          ),
          child: Row(
            children: [
              const SizedBox(width: 12),
              Icon(Icons.search_rounded, size: 20, color: theme.colorScheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: _searchController,
                  focusNode: _searchFocusNode,
                  autofocus: !isTv,
                  style: const TextStyle(fontSize: 14),
                  decoration: InputDecoration(
                    isDense: true,
                    contentPadding: EdgeInsets.zero,
                    hintText: _selectedRule != null
                        ? '在「${_selectedRule!.title}」中搜索...'
                        : '全网多源聚合深度检索 (电影/剧集/小说)...',
                    hintStyle: TextStyle(fontSize: 13, color: theme.hintColor.withOpacity(0.7)),
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                  ),
                  onSubmitted: _performSearch,
                ),
              ),
              if (_searchController.text.isNotEmpty)
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 18),
                  splashRadius: 16,
                  onPressed: () {
                    _searchController.clear();
                    setState(() {
                      _suggestions = [];
                    });
                  },
                ),
            ],
          ),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              style: FilledButton.styleFrom(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
                padding: const EdgeInsets.symmetric(horizontal: 16),
              ),
              onPressed: () => _performSearch(_searchController.text),
              child: const Text('搜索', style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              // 1. 规则筛选标签栏 (全部聚合 vs 指定规则)
              if (_availableRules.isNotEmpty) _buildRuleFilterBar(theme, isDark),

              // 2. 搜索中状态 / 搜索结果 / 默认历史与推荐
              Expanded(
                child: _isSearching && displayItems.isEmpty
                    ? _buildSearchingState(theme)
                    : displayItems.isNotEmpty
                        ? _buildResultsGrid(displayItems, isTv, isExpanded)
                        : _buildHistoryAndRecommendations(theme, isDark),
              ),
            ],
          ),

          // 3. 实时搜索联想词下拉浮层
          if (_suggestions.isNotEmpty) _buildSuggestionsOverlay(theme, isDark),
        ],
      ),
    );
  }

  /// 规则聚合过滤 Tab
  Widget _buildRuleFilterBar(ThemeData theme, bool isDark) {
    return Container(
      height: 42,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          // 全部聚合胶囊
          _buildRuleChip(
            label: '🌟 全网聚合 (${_ruleResultsMap['all']?.length ?? 0})',
            isSelected: _selectedRule == null,
            onTap: () {
              setState(() {
                _selectedRule = null;
              });
            },
            theme: theme,
          ),
          const SizedBox(width: 8),
          ..._availableRules.map((r) {
            final count = _ruleResultsMap[r.id]?.length ?? 0;
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: _buildRuleChip(
                label: '${r.title}${count > 0 ? ' ($count)' : ''}',
                isSelected: _selectedRule?.id == r.id,
                onTap: () {
                  setState(() {
                    _selectedRule = r;
                  });
                },
                theme: theme,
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
    required ThemeData theme,
  }) {
    return ActionChip(
      label: Text(label),
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
        color: isSelected ? theme.colorScheme.onPrimary : null,
      ),
      backgroundColor: isSelected ? theme.colorScheme.primary : null,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      onPressed: onTap,
    );
  }

  /// 搜索结果 60 栅格列表
  Widget _buildResultsGrid(List<RuleItem> items, bool isTv, bool isExpanded) {
    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(horizontal: isTv ? 24 : 12, vertical: 8),
      child: StaggeredGrid.count(
        crossAxisCount: isTv ? 120 : (isExpanded ? 80 : 60),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        children: items.map((item) {
          int span = item.colType.spanCount;
          if (isTv) {
            span = (span * 2).clamp(20, 120);
          } else if (isExpanded) {
            span = ((span * 80) ~/ 60).clamp(20, 80);
          }
          final parentRule = _selectedRule ?? _availableRules.first;

          return StaggeredGridTile.fit(
            crossAxisCellCount: span,
            child: ColTypeResolver.buildItemWidget(
              context: context,
              item: item,
              onTap: () {
                HikerActionDispatcher.dispatchClick(
                  context: context,
                  item: item,
                  rule: parentRule,
                  onVarChanged: (k, v) => AppDatabase.instance.putVar(k, v),
                  onRefresh: () {},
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
        }).toList(),
      ),
    );
  }

  /// 搜索足迹历史与热词推荐
  Widget _buildHistoryAndRecommendations(ThemeData theme, bool isDark) {
    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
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
            const SizedBox(height: 28),
          ],

          // 2. 热门发现
          Row(
            children: [
              Icon(Icons.local_fire_department_rounded, size: 18, color: Colors.deepOrange),
              const SizedBox(width: 6),
              const Text('热门发现', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
            ],
          ),
          const SizedBox(height: 12),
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
        ],
      ),
    );
  }

  /// 搜索联想词下拉浮层
  Widget _buildSuggestionsOverlay(ThemeData theme, bool isDark) {
    return Positioned(
      top: 0,
      left: 12,
      right: 12,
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
