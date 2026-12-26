import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/database/history_page.dart';
import '../../core/history/history_cross_source_service.dart';
import '../../core/history/history_replay_service.dart';
import '../../core/history/recent_rules_store.dart';
import '../../domain/models/rule.dart';
import 'favorites/favorites_grid_tab_view.dart';
import 'favorites/history_list_tab_view.dart';
import 'favorites/media_cover_thumbnail.dart';
import 'favorites/recent_rules_tab_view.dart';

enum _SectionLoadState { loading, loaded, error }

/// 最近浏览中心 (最近访问小程序 + 播放足迹 + 我的收藏)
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
  Map<String, Map<String, dynamic>> _latestBySeries = {};
  HistoryCursor? _historyCursor;
  bool _historyHasMore = false;
  bool _isLoadingMoreHistory = false;
  Map<String, HikerRule> _rulesByTitle = {};
  _SectionLoadState _recentState = _SectionLoadState.loading;
  _SectionLoadState _favoriteState = _SectionLoadState.loading;
  _SectionLoadState _historyState = _SectionLoadState.loading;
  bool _historyMaintenanceStarted = false;
  String _selectedHistoryRule = '全部';

  @override
  void initState() {
    super.initState();
    final safeInitial = widget.initialTabIndex.clamp(0, 2);
    _tabController =
        TabController(length: 3, vsync: this, initialIndex: safeInitial);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    RecentRulesStore.instance.version.addListener(_onRecentRulesChanged);
    _loadData();
  }

  void _onRecentRulesChanged() {
    if (mounted) _loadRecentSection();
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
    if (_selectedHistoryRule == '全部') return HistoryCrossSourceService.foldAllHistoryRows(_history, _latestBySeries);
    final byRule = _history.where((item) {
      final r = (item['rule_title']?.toString() ?? '未知小程序').trim();
      return (r.isNotEmpty ? r : '未知小程序') == _selectedHistoryRule;
    }).toList();
    return HistoryCrossSourceService.hydrateFilteredRows(byRule, _latestBySeries);
  }

  Future<void> _loadData() async {
    if (widget.embedded && !AppDatabase.isInitialized) {
      if (mounted) {
        setState(() {
          _recentRules = const []; _favorites = const []; _history = const []; _rulesByTitle = const {};
          _recentState = _favoriteState = _historyState = _SectionLoadState.loaded;
        });
      }
      return;
    }
    unawaited(_loadRecentSection());
    unawaited(_loadFavoriteSection());
    unawaited(_loadHistorySection());
  }

  Future<void> _loadRecentSection() async {
    setState(() => _recentState = _SectionLoadState.loading);
    try {
      final rules = await AppDatabase.instance.getAllRuleMetadata();
      final recent = await RecentRulesStore.instance.resolveRecentRules(rules);
      if (!mounted) return;
      setState(() {
        _recentRules = recent;
        _rulesByTitle = {for (final rule in rules) rule.title: rule};
        _recentState = _SectionLoadState.loaded;
      });
    } catch (error) {
      debugPrint('[FavoritesHistoryPage] 最近访问读取失败: ${error.runtimeType}');
      if (mounted) setState(() => _recentState = _SectionLoadState.error);
    }
  }

  Future<void> _loadFavoriteSection() async {
    setState(() => _favoriteState = _SectionLoadState.loading);
    try {
      final favorites = await AppDatabase.instance.getAllFavorites();
      if (!mounted) return;
      setState(() {
        _favorites = MediaCoverThumbnail.backfillFavoriteCovers(favorites, _history);
        _favoriteState = _SectionLoadState.loaded;
      });
    } catch (error) {
      debugPrint('[FavoritesHistoryPage] 收藏读取失败: ${error.runtimeType}');
      if (mounted) setState(() => _favoriteState = _SectionLoadState.error);
    }
  }

  Future<void> _loadHistorySection() async {
    setState(() => _historyState = _SectionLoadState.loading);
    try {
      final page = await AppDatabase.instance.getHistoryPage(limit: 50);
      final latest = await AppDatabase.instance.loadLatestBySeries(page.items);
      if (!mounted) return;
      setState(() {
        _history = page.items; _latestBySeries = latest;
        _favorites = MediaCoverThumbnail.backfillFavoriteCovers(_favorites, page.items);
        _historyCursor = page.nextCursor; _historyHasMore = page.hasMore;
        _isLoadingMoreHistory = false; _historyState = _SectionLoadState.loaded;
      });
      if (!_historyMaintenanceStarted) {
        _historyMaintenanceStarted = true;
        unawaited(_repairLegacyHistory());
      }
    } catch (error) {
      debugPrint('[FavoritesHistoryPage] 播放足迹读取失败: ${error.runtimeType}');
      if (mounted) setState(() => _historyState = _SectionLoadState.error);
    }
  }

  Future<void> _repairLegacyHistory() async {
    try {
      await AppDatabase.instance.getHistoryList(limit: 50);
      final page = await AppDatabase.instance.getHistoryPage(limit: 50);
      final latest = await AppDatabase.instance.loadLatestBySeries(page.items);
      if (!mounted || _history.length > 50) return;
      setState(() {
        _history = page.items; _latestBySeries = latest;
        _favorites = MediaCoverThumbnail.backfillFavoriteCovers(_favorites, page.items);
        _historyCursor = page.nextCursor; _historyHasMore = page.hasMore;
      });
    } catch (error) {
      debugPrint('[FavoritesHistoryPage] 历史整理延后: ${error.runtimeType}');
    }
  }

  Future<void> _loadMoreHistory() async {
    final cursor = _historyCursor;
    if (!_historyHasMore || _isLoadingMoreHistory || cursor == null) return;
    setState(() => _isLoadingMoreHistory = true);
    try {
      final page =
          await AppDatabase.instance.getHistoryPage(limit: 50, before: cursor);
      final combined = [..._history, ...page.items];
      final latest = await AppDatabase.instance.loadLatestBySeries(combined);
      if (!mounted) return;
      setState(() {
        _history = combined;
        _latestBySeries = latest;
        _historyCursor = page.nextCursor;
        _historyHasMore = page.hasMore;
        _isLoadingMoreHistory = false;
        _historyState = _SectionLoadState.loaded;
      });
    } catch (error) {
      debugPrint('[FavoritesHistoryPage] 加载更多播放足迹失败: ${error.runtimeType}');
      if (mounted) {
        setState(() {
          _isLoadingMoreHistory = false;
          _historyState = _SectionLoadState.error;
        });
      }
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
  }

  Future<void> _clearAllRecentRules() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空最近访问'),
        content: const Text('确定清空最近访问的小程序记录吗？此操作不会删除已导入的小程序规则。'),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('取消')),
          FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('清空')),
        ],
      ),
    );
    if (confirmed == true) {
      await RecentRulesStore.instance.clearAll();
      await _loadRecentSection();
    }
  }

  Future<void> _openHistoryItem(Map<String, dynamic> item) async {
    final ruleTitle = item['rule_title']?.toString() ?? '';
    await HistoryReplayService.replayWithContext(
      context,
      item,
      matchedRule: _rulesByTitle[ruleTitle],
    );
    if (mounted) _loadHistorySection();
  }

  Future<void> _removeHistoryItem(Map<String, dynamic> item) async {
    final rowId = (item['id'] as num?)?.toInt();
    final isSingleRule = _selectedHistoryRule != '全部';
    final seriesKey = isSingleRule ? null : item['__seriesKey']?.toString();
    final detailUrl = item['detail_url']?.toString();
    final title = (item['series_title']?.toString() ?? item['title']?.toString() ?? '').trim();
    await AppDatabase.instance.removeHistoryEntry(rowId: rowId, detailUrl: detailUrl, title: title, seriesKey: seriesKey);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(title.isNotEmpty ? '已删除「$title」足迹' : '已删除该条播放足迹')));
    _loadHistorySection();
  }

  Future<void> _removeFavorite(String id) async { await AppDatabase.instance.removeFavorite(id); _loadFavoriteSection(); }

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
              leading: const Icon(Icons.cleaning_services_outlined,
                  color: Colors.blue),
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
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('取消')),
        ],
      ),
    );

    if (action == 'rule') {
      await AppDatabase.instance.deleteHistoryByRule(currentRule);
      if (mounted) setState(() => _selectedHistoryRule = '全部');
      _loadHistorySection();
    } else if (action == 'clean_zero') {
      final count = await AppDatabase.instance.clearZeroProgressHistory();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('已清理 $count 条无效未播放记录')),
        );
      }
      _loadHistorySection();
    } else if (action == 'all') {
      await AppDatabase.instance.clearAllHistory();
      if (mounted) setState(() => _selectedHistoryRule = '全部');
      _loadHistorySection();
    }
  }

  @override
  void dispose() {
    RecentRulesStore.instance.version.removeListener(_onRecentRulesChanged);
    _tabController.dispose();
    super.dispose();
  }

  List<Widget> _buildActions() => [
        IconButton(icon: const Icon(Icons.refresh, size: 19), tooltip: '刷新', onPressed: _loadData, visualDensity: VisualDensity.compact),
        if (_tabController.index == 0 && _recentRules.isNotEmpty)
          IconButton(icon: const Icon(Icons.delete_sweep, size: 19), tooltip: '清空最近小程序', onPressed: _clearAllRecentRules, visualDensity: VisualDensity.compact),
        if (_tabController.index == 1 && _history.isNotEmpty)
          IconButton(icon: const Icon(Icons.delete_sweep, size: 19), tooltip: '清空足迹', onPressed: _clearAllHistory, visualDensity: VisualDensity.compact),
      ];

  Widget _sectionContent({
    required String label,
    required _SectionLoadState state,
    required bool hasData,
    required Widget content,
    required VoidCallback onRetry,
  }) {
    if (!hasData && state == _SectionLoadState.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!hasData && state == _SectionLoadState.error) {
      return _sectionError(label, onRetry);
    }
    return Column(
      children: [
        if (state == _SectionLoadState.error)
          MaterialBanner(
            content: Text('$label加载失败，现有内容仍可使用'),
            actions: [TextButton(onPressed: onRetry, child: const Text('重试'))],
          ),
        Expanded(child: content),
      ],
    );
  }

  Widget _sectionError(String label, VoidCallback onRetry) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 36),
            const SizedBox(height: 10),
            Text('$label加载失败'),
            const SizedBox(height: 8),
            FilledButton.tonal(onPressed: onRetry, child: const Text('重试')),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final tabBar = TabBar(
      controller: _tabController,
      isScrollable: widget.embedded,
      tabAlignment: widget.embedded ? TabAlignment.start : null,
      labelStyle: TextStyle(
          fontSize: widget.embedded ? 12 : 14, fontWeight: FontWeight.w600),
      tabs: [
        Tab(text: '最近小程序 (${_recentRules.length})'),
        Tab(text: '播放足迹 (${_filteredHistory.length})'),
        Tab(text: '我的收藏 (${_favorites.length})'),
      ],
    );

    final body = TabBarView(
      controller: _tabController,
      children: [
        _sectionContent(
          label: '最近访问',
          state: _recentState,
          hasData: _recentRules.isNotEmpty,
          onRetry: _loadRecentSection,
          content: RecentRulesTabView(
            entries: _recentRules,
            currentRuleId: widget.currentRuleId,
            onSelectRule: _selectRecentRule,
            onRemoveRule: _removeRecentRule,
          ),
        ),
        _sectionContent(
          label: '播放足迹',
          state: _historyState,
          hasData: _history.isNotEmpty,
          onRetry: _loadHistorySection,
          content: HistoryListTabView(
            history: _history,
            historyRules: _historyRules,
            historyRuleCounts: _historyRuleCounts,
            displayList: _filteredHistory,
            selectedHistoryRule: _selectedHistoryRule,
            rulesByTitle: _rulesByTitle,
            hasMore: _historyHasMore,
            isLoadingMore: _isLoadingMoreHistory,
            onLoadMore: _loadMoreHistory,
            onSelectHistoryRule: (r) => setState(() => _selectedHistoryRule = r),
            onOpenHistoryItem: _openHistoryItem,
            onRemoveHistoryItem: _removeHistoryItem,
          ),
        ),
        _sectionContent(
          label: '我的收藏',
          state: _favoriteState,
          hasData: _favorites.isNotEmpty,
          onRetry: _loadFavoriteSection,
          content: FavoritesGridTabView(
            favorites: _favorites,
            rulesByTitle: _rulesByTitle,
            onRemoveFavorite: _removeFavorite,
            onRefresh: _loadFavoriteSection,
          ),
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
                Icon(Icons.history_rounded,
                    size: 17, color: theme.colorScheme.primary),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    '最近浏览',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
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
      appBar: AppBar(title: const Text('最近浏览'), bottom: tabBar, actions: _buildActions()),
      body: body,
    );
  }
}
