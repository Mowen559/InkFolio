import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../core/database/app_database.dart';
import '../../domain/models/rule_item.dart';
import '../../domain/models/rule.dart';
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
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _loadData();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final favs = await AppDatabase.instance.getAllFavorites();
    final hist = await AppDatabase.instance.getHistoryList(limit: 100);

    if (mounted) {
      setState(() {
        _favorites = favs;
        _history = hist;
        _isLoading = false;
      });
    }
  }

  Future<void> _removeFavorite(String id) async {
    await AppDatabase.instance.removeFavorite(id);
    _loadData();
  }

  Future<void> _clearAllHistory() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空历史足迹'),
        content: const Text('确定要清空全部本地播放记录吗？'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('清空', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirm == true) {
      await AppDatabase.instance.clearAllHistory();
      _loadData();
    }
  }

  String _formatTime(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    final h = seconds ~/ 3600;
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

    return GridView.builder(
      padding: const EdgeInsets.all(12),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 3,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.65,
      ),
      itemCount: _favorites.length,
      itemBuilder: (ctx, idx) {
        final item = _favorites[idx];
        final title = item['title']?.toString() ?? '未知影片';
        final picUrl = item['pic_url']?.toString();
        final ruleTitle = item['rule_title']?.toString() ?? '默认';
        final detailUrl = item['detail_url']?.toString() ?? '';

        return TvFocusable(
          onTap: () {
            // 构造占位规则实体与条目并跳转
            final fakeRule = HikerRule(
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
                'rule': fakeRule,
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
                      child: picUrl != null && picUrl.isNotEmpty
                          ? CachedNetworkImage(imageUrl: picUrl, fit: BoxFit.cover)
                          : Container(color: Colors.grey.withOpacity(0.2)),
                    ),
                    Positioned(
                      top: 4,
                      right: 4,
                      child: IconButton(
                        icon: const Icon(Icons.favorite, color: Colors.red, size: 20),
                        onPressed: () => _removeFavorite(item['id'].toString()),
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
                style: const TextStyle(fontSize: 11, color: Colors.grey),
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

    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _history.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (ctx, idx) {
        final item = _history[idx];
        final series = item['series_title']?.toString() ?? '未知影片';
        final episode = item['episode_title']?.toString() ?? '';
        final rule = item['rule_title']?.toString() ?? '';
        final progress = (item['progress'] as int?) ?? 0;
        final duration = (item['duration'] as int?) ?? 0;
        final videoUrl = item['video_url']?.toString() ?? '';

        final percent = duration > 0 ? ((progress / duration) * 100).toInt() : 0;

        return TvFocusable(
          onTap: () {
            if (videoUrl.isNotEmpty) {
              Navigator.of(context).pushNamed(
                '/player',
                arguments: {
                  'videoUrl': videoUrl,
                  'title': '$series - $episode',
                  'ruleTitle': rule,
                  'detailUrl': item['detail_url']?.toString(),
                },
              ).then((_) => _loadData());
            }
          },
          child: Card(
            margin: EdgeInsets.zero,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Icon(Icons.history, color: Colors.indigo, size: 32),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          series,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '$episode · $rule',
                          style: const TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '已观看至 ${_formatTime(progress)} / ${_formatTime(duration)} ($percent%)',
                          style: TextStyle(
                            fontSize: 11,
                            color: Theme.of(context).colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                    onPressed: () {
                      if (videoUrl.isNotEmpty) {
                        Navigator.of(context).pushNamed(
                          '/player',
                          arguments: {
                            'videoUrl': videoUrl,
                            'title': '$series - $episode',
                            'ruleTitle': rule,
                            'detailUrl': item['detail_url']?.toString(),
                          },
                        ).then((_) => _loadData());
                      }
                    },
                    child: const Text('继续观看'),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
