import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/history/history_display_formatter.dart';
import '../../core/history/history_replay_service.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/rule.dart';
import '../components/hiker_image.dart';
import '../components/hiker_rich_text.dart';
import '../components/tv_focusable_card.dart';

/// 我的收藏与播放足迹综合管理中心 (脱机自治)
class FavoritesHistoryPage extends StatefulWidget {
  const FavoritesHistoryPage({super.key});

  @override
  State<FavoritesHistoryPage> createState() => _FavoritesHistoryPageState();
}

class _FavoritesHistoryPageState extends State<FavoritesHistoryPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  List<Map<String, dynamic>> _favorites = [];
  List<Map<String, dynamic>> _history = [];
  Map<String, HikerRule> _rulesByTitle = {};
  bool _isLoading = true;
  String _selectedHistoryRule = '全部';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _loadData();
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
    final favs = await AppDatabase.instance.getAllFavorites();
    final hist = await AppDatabase.instance.getHistoryList(limit: 100);
    final rules = await AppDatabase.instance.getAllRules();
    final ruleMap = <String, HikerRule>{};
    for (final r in rules) {
      ruleMap[r.title] = r;
    }

    if (mounted) {
      setState(() {
        _favorites = favs;
        _history = hist;
        _rulesByTitle = ruleMap;
        _isLoading = false;
      });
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
      if (mounted) {
        setState(() => _selectedHistoryRule = '全部');
      }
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
      if (mounted) {
        setState(() => _selectedHistoryRule = '全部');
      }
      _loadData();
    }
  }

  String _formatTime(int seconds) {
    final h = seconds ~/ 3600;
    final m = ((seconds % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    if (h > 0) {
      return '$h:$m:$s';
    }
    return '$m:$s';
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('收藏与足迹'),
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(text: '我的收藏 (${_favorites.length})'),
            Tab(text: '播放足迹 (${_history.length})'),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
            onPressed: _loadData,
          ),
          if (_tabController.index == 1 && _history.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep),
              tooltip: '清空足迹',
              onPressed: _clearAllHistory,
            ),
        ],
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : TabBarView(
              controller: _tabController,
              children: [
                _buildFavoritesView(),
                _buildHistoryView(),
              ],
            ),
    );
  }

  Widget _buildFavoritesView() {
    if (_favorites.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.redAccent.withOpacity(0.08),
                ),
                child: const Icon(Icons.favorite_border_rounded, size: 38, color: Colors.redAccent),
              ),
              const SizedBox(height: 16),
              const Text('暂无收藏条目', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Text(
                '在影视详情或阅读器中点击爱心图标，即可随时重温精彩',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
              ),
            ],
          ),
        ),
      );
    }

    final isExpanded = DeviceProfile.isExpanded(context);
    final isMedium = DeviceProfile.isMedium(context);
    final isTv = DeviceProfile.isTv(context);
    final crossCount = isTv ? 6 : (isExpanded ? 5 : (isMedium ? 4 : 3));

    return GridView.builder(
      padding: EdgeInsets.symmetric(horizontal: isExpanded ? 20 : 12, vertical: 12),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: crossCount,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.65,
      ),
      itemCount: _favorites.length,
      itemBuilder: (ctx, idx) {
        final item = _favorites[idx];
        final title = HikerRichText.getPlainText(item['title']?.toString() ?? '未知影片');
        final picUrl = item['pic_url']?.toString();
        final ruleTitle = item['rule_title']?.toString() ?? '默认';
        final detailUrl = item['detail_url']?.toString() ?? '';

        return TvFocusable(
          onTap: () {
            final matchedRule = _rulesByTitle[ruleTitle] ??
                HikerRule(
                  id: 'fav_$idx',
                  title: ruleTitle,
                  author: '',
                  version: '1.0',
                  url: detailUrl,
                );
            final fakeItem = RuleItem(
              title: title,
              img: picUrl,
              url: detailUrl,
            );
            Navigator.of(context).pushNamed(
              '/detail',
              arguments: {
                'rule': matchedRule,
                'item': fakeItem,
                'targetUrl': detailUrl,
              },
            ).then((_) => _loadData());
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: HikerImage(
                        imageUrl: picUrl,
                        fit: BoxFit.cover,
                      ),
                    ),
                    Positioned(
                      top: 6,
                      right: 6,
                      child: Material(
                        color: Colors.black.withOpacity(0.5),
                        shape: const CircleBorder(),
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => _removeFavorite(item['id'].toString()),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.favorite, color: Colors.redAccent, size: 17),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
              Text(
                ruleTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11, color: Theme.of(context).hintColor),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHistoryView() {
    if (_history.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 76,
                height: 76,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Theme.of(context).colorScheme.primary.withOpacity(0.08),
                ),
                child: Icon(Icons.history_toggle_off_rounded, size: 38, color: Theme.of(context).colorScheme.primary),
              ),
              const SizedBox(height: 16),
              const Text('暂无播放足迹', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              Text(
                '播放任意视频或听书节目后，系统将自动在此记录断点续播进度',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12, color: Theme.of(context).hintColor),
              ),
            ],
          ),
        ),
      );
    }

    final rules = _historyRules;
    final counts = _historyRuleCounts;
    final displayList = _filteredHistory;

    return Column(
      children: [
        // 🌟 小程序分组筛选导航条（横向平滑滚动胶囊）
        if (rules.length > 2)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              border: Border(
                bottom: BorderSide(
                  color: Theme.of(context).dividerColor.withOpacity(0.08),
                ),
              ),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: rules.map((r) {
                  final isSelected = _selectedHistoryRule == r;
                  final count = (r == '全部') ? _history.length : (counts[r] ?? 0);
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: TvFocusable(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => setState(() => _selectedHistoryRule = r),
                      child: FilterChip(
                        label: Text('$r ($count)'),
                        selected: isSelected,
                        showCheckmark: false,
                        avatar: r == '全部'
                            ? const Icon(Icons.apps_rounded, size: 16)
                            : const Icon(Icons.widgets_outlined, size: 16),
                        onSelected: (_) => setState(() => _selectedHistoryRule = r),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),

        // 列表区域
        Expanded(
          child: displayList.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.filter_list_off_rounded, size: 36, color: Colors.grey.withOpacity(0.5)),
                        const SizedBox(height: 12),
                        Text('「$_selectedHistoryRule」暂无播放记录', style: const TextStyle(color: Colors.grey)),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.all(12),
                  itemCount: displayList.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (ctx, idx) {
                    final item = displayList[idx];
                    final rawRule = item['rule_title']?.toString() ?? '';
                    final progress = (item['progress'] as int?) ?? 0;
                    final duration = (item['duration'] as int?) ?? 0;

                    final percent = duration > 0 ? ((progress / duration) * 100).toInt() : 0;
                    final isZeroProgress = progress <= 0 && duration <= 0;
                    final mediaKind = HistoryReplayService.resolveMediaKind(
                      item,
                      matchedRule: _rulesByTitle[rawRule],
                    );
                    final display = HistoryDisplayFormatter.format(item, kind: mediaKind);
                    final isAudioKind = mediaKind == HistoryMediaKind.audio || mediaKind == HistoryMediaKind.audiobook;
                    final itemIcon = mediaKind == HistoryMediaKind.audiobook
                        ? Icons.headphones_rounded
                        : (mediaKind == HistoryMediaKind.audio
                            ? Icons.music_note_rounded
                            : Icons.play_circle_outline_rounded);
                    final actionLabel = mediaKind == HistoryMediaKind.audiobook
                        ? '继续听书'
                        : (mediaKind == HistoryMediaKind.audio ? '继续听歌' : '继续观看');
                    final colorScheme = Theme.of(context).colorScheme;

                    return TvFocusable(
                      onTap: () => _openHistoryItem(item),
                      child: Card(
                        margin: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: colorScheme.primaryContainer.withOpacity(0.4),
                                ),
                                child: Icon(
                                  itemIcon,
                                  color: colorScheme.primary,
                                  size: 26,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    // 首要信息：剧集名字 + 独立醒目集数胶囊（不因剧名长被挤掉）
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            display.title,
                                            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        if (display.episodeBadge.isNotEmpty) ...[
                                          const SizedBox(width: 6),
                                          Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
                                            decoration: BoxDecoration(
                                              color: colorScheme.primaryContainer.withOpacity(0.75),
                                              borderRadius: BorderRadius.circular(6),
                                            ),
                                            child: Text(
                                              display.episodeBadge,
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                color: colorScheme.onPrimaryContainer,
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                          ),
                                        ],
                                      ],
                                    ),
                                    if (display.artistSubtitle.isNotEmpty) ...[
                                      const SizedBox(height: 3),
                                      Text(
                                        display.artistSubtitle,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: Theme.of(context).textTheme.bodyMedium?.color?.withOpacity(0.78),
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ],
                                    const SizedBox(height: 4),
                                    Row(
                                      children: [
                                        Flexible(
                                          child: Text(
                                            isZeroProgress
                                                ? (display.episodeBadge.isNotEmpty
                                                    ? '${isAudioKind ? '上次听到' : '上次看到'} ${display.episodeBadge}'
                                                    : (isAudioKind ? '点击播放音频' : '点击开始播放'))
                                                : '${isAudioKind ? '已收听至' : '已观看至'} ${_formatTime(progress)} / ${_formatTime(duration)} ($percent%)',
                                            style: TextStyle(
                                              fontSize: 11.5,
                                              color: isZeroProgress ? Colors.grey : colorScheme.primary,
                                              fontWeight: FontWeight.w600,
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ),
                                        if (display.ruleLabel.isNotEmpty) ...[
                                          const SizedBox(width: 8),
                                          Text(
                                            display.ruleLabel,
                                            style: TextStyle(
                                              fontSize: 10.5,
                                              color: Theme.of(context).hintColor.withOpacity(0.72),
                                            ),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              FilledButton.tonal(
                                style: FilledButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: () => _openHistoryItem(item),
                                child: Text(actionLabel),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
