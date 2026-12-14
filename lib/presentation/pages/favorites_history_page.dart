import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/history/history_replay_service.dart';
import '../../core/history/recent_rules_store.dart';
import '../../domain/models/rule.dart';
import 'favorites/favorites_grid_tab_view.dart';
import 'favorites/history_list_tab_view.dart';
import 'favorites/recent_rules_tab_view.dart';

/// 最近与收藏中心 (最近访问小程序 + 播放足迹 + 我的收藏)
class FavoritesHistoryPage extends StatefulWidget {
  final int initialTabIndex;
  final String? currentRuleId;
  final ValueChanged<HikerRule>? onSelectRule;
  final bool embedded;

  const FavoritesHistoryPage({
    super.key,
    this.initialTabIndex = 0,
    this.currentRuleId,
    this.onSelectRule,
    this.embedded = false,
  });

  @override
  State<FavoritesHistoryPage> createState() => _FavoritesHistoryPageState();
}

class _FavoritesHistoryPageState extends State<FavoritesHistoryPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  List<({HikerRule rule, int visitedAt})> _recentRules = [];
  List<Map<String, dynamic>> _favorites = [];
  List<Map<String, dynamic>> _history = [];
  Map<String, HikerRule> _rulesByTitle = {};
  bool _isLoading = true;
  String _selectedHistoryRule = '全部';

  @override
  void initState() {
    super.initState();
    final safeInitial = widget.initialTabIndex.clamp(0, 2);
    _tabController = TabController(length: 3, vsync: this, initialIndex: safeInitial);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    RecentRulesStore.instance.version.addListener(_onRecentRulesChanged);
    _loadData();
  }

  void _onRecentRulesChanged() {
    if (mounted) _loadData();
  }

  Map<String, int> get _historyRuleCounts {
    final counts = <String, int>{};
    for (final item in _history) {
      final r = (item['rule_title']?.toString() ?? '未知小程序').trim();
      final ruleName = r.isNotEmpty ? r : '未知小程序';
      counts[ruleName] = (counts[ruleName] ?? 0) + 1;
    }
    return counts;
  }

  List<String> get _historyRules {
    final counts = _historyRuleCounts;
    final sorted = counts.keys.toList()
      ..sort((a, b) => counts[b]!.compareTo(counts[a]!));
    return ['全部', ...sorted];
  }

  List<Map<String, dynamic>> get _filteredHistory {
    if (_selectedHistoryRule == '全部') return _history;
    return _history.where((item) {
      final r = (item['rule_title']?.toString() ?? '未知小程序').trim();
      final ruleName = r.isNotEmpty ? r : '未知小程序';
      return ruleName == _selectedHistoryRule;
    }).toList();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final favs = await AppDatabase.instance.getAllFavorites();
      final hist = await AppDatabase.instance.getHistoryList(limit: 100);
      final rules = await AppDatabase.instance.getAllRuleMetadata();
      final recent = await RecentRulesStore.instance.resolveRecentRules(rules);
      final ruleMap = <String, HikerRule>{};
      for (final r in rules) {
        ruleMap[r.title] = r;
      }

      if (mounted) {
        setState(() {
          _recentRules = recent;
          _favorites = favs;
          _history = hist;
          _rulesByTitle = ruleMap;
          _isLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _selectRecentRule(HikerRule rule) async {
    if (widget.onSelectRule != null) {
      widget.onSelectRule!(rule);
      return;
    }
    await AppDatabase.instance.setActiveRuleId(rule.id);
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop(rule);
    }
  }

  Future<void> _removeRecentRule(HikerRule rule) async {
    await RecentRulesStore.instance.removeRule(rule);
    await _loadData();
  }

  Future<void> _clearAllRecentRules() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空最近访问'),
        content: const Text('确定清空最近访问的小程序记录吗？此操作不会删除已导入的小程序规则。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('清空')),
        ],
      ),
    );
    if (confirmed == true) {
      await RecentRulesStore.instance.clearAll();
      await _loadData();
    }
  }

  Future<void> _openHistoryItem(Map<String, dynamic> item) async {
    final ruleTitle = item['rule_title']?.toString() ?? '';
    await HistoryReplayService.replayWithContext(
      context,
      item,
      matchedRule: _rulesByTitle[ruleTitle],
    );
    if (mounted) _loadData();
  }

  Future<void> _removeFavorite(String id) async {
    await AppDatabase.instance.removeFavorite(id);
    _loadData();
  }

  Future<void> _clearAllHistory() async {
    final currentRule = _selectedHistoryRule;
    final isSpecificRule = currentRule != '全部';

    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('管理播放足迹'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('请选择需要执行的清理操作：'),
            const SizedBox(height: 12),
            if (isSpecificRule)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.delete_outline, color: Colors.orange),
                title: Text('仅清空「$currentRule」足迹'),
                subtitle: const Text('保留其他小程序的观看记录'),
                onTap: () => Navigator.of(ctx).pop('rule'),
              ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.cleaning_services_outlined, color: Colors.blue),
              title: const Text('一键清理未起播无效记录'),
              subtitle: const Text('清理进度为 0% 且无法播放的僵尸足迹'),
              onTap: () => Navigator.of(ctx).pop('clean_zero'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.delete_forever, color: Colors.red),
              title: const Text('清空全部历史足迹'),
              subtitle: const Text('删除所有小程序的播放足迹'),
              onTap: () => Navigator.of(ctx).pop('all'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
        ],
      ),
    );

    if (action == 'rule') {
      await AppDatabase.instance.deleteHistoryByRule(currentRule);
      if (mounted) setState(() => _selectedHistoryRule = '全部');
      _loadData();
    } else if (action == 'clean_zero') {
      final count = await AppDatabase.instance.clearZeroProgressHistory();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已清理 $count 条无效未播放记录')),
        );
      }
      _loadData();
    } else if (action == 'all') {
      await AppDatabase.instance.clearAllHistory();
      if (mounted) setState(() => _selectedHistoryRule = '全部');
      _loadData();
    }
  }

  @override
  void dispose() {
    RecentRulesStore.instance.version.removeListener(_onRecentRulesChanged);
    _tabController.dispose();
    super.dispose();
  }

  List<Widget> _buildActions() => [
        IconButton(
          icon: const Icon(Icons.refresh, size: 19),
          tooltip: '刷新',
          onPressed: _loadData,
          visualDensity: VisualDensity.compact,
        ),
        if (_tabController.index == 0 && _recentRules.isNotEmpty)
          IconButton(
            icon: const Icon(Icons.delete_sweep, size: 19),
            tooltip: '清空最近小程序',
            onPressed: _clearAllRecentRules,
            visualDensity: VisualDensity.compact,
          ),
        if (_tabController.index == 1 && _history.isNotEmpty)
          IconButton(
            icon: const Icon(Icons.delete_sweep, size: 19),
            tooltip: '清空足迹',
            onPressed: _clearAllHistory,
            visualDensity: VisualDensity.compact,
          ),
      ];

  @override
  Widget build(BuildContext context) {
    final tabBar = TabBar(
      controller: _tabController,
      isScrollable: widget.embedded,
      tabAlignment: widget.embedded ? TabAlignment.start : null,
      labelStyle: TextStyle(fontSize: widget.embedded ? 12 : 14, fontWeight: FontWeight.w600),
      tabs: [
        Tab(text: '最近小程序 (${_recentRules.length})'),
        Tab(text: '播放足迹 (${_history.length})'),
        Tab(text: '我的收藏 (${_favorites.length})'),
      ],
    );

    final body = _isLoading
        ? const Center(child: CircularProgressIndicator())
        : TabBarView(
            controller: _tabController,
            children: [
              RecentRulesTabView(
                entries: _recentRules,
                currentRuleId: widget.currentRuleId,
                onSelectRule: _selectRecentRule,
                onRemoveRule: _removeRecentRule,
              ),
              HistoryListTabView(
                history: _history,
                historyRules: _historyRules,
                historyRuleCounts: _historyRuleCounts,
                displayList: _filteredHistory,
                selectedHistoryRule: _selectedHistoryRule,
                rulesByTitle: _rulesByTitle,
                onSelectHistoryRule: (r) => setState(() => _selectedHistoryRule = r),
                onOpenHistoryItem: _openHistoryItem,
              ),
              FavoritesGridTabView(
                favorites: _favorites,
                rulesByTitle: _rulesByTitle,
                onRemoveFavorite: _removeFavorite,
                onRefresh: _loadData,
              ),
            ],
          );

    if (widget.embedded) {
      final theme = Theme.of(context);
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 6, 0),
            child: Row(
              children: [
                Icon(Icons.history_rounded, size: 17, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    '最近与收藏',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                ),
                ..._buildActions(),
              ],
            ),
          ),
          tabBar,
          Expanded(child: body),
        ],
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('最近与收藏'),
        bottom: tabBar,
        actions: _buildActions(),
      ),
      body: body,
    );
  }
}
