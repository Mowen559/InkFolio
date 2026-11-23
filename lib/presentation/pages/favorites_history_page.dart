import 'package:flutter/material.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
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

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      if (mounted) setState(() {});
    });
    _loadData();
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

  bool _isDirectStreamUrl(String url) {
    final lower = url.trim().toLowerCase();
    return RegExp(r'\.(m3u8|mp4|mkv|flv|ts|mp3|m4a|aac|flac|ogg)(\?|#|$)').hasMatch(lower) ||
        lower.startsWith('file://') ||
        lower.startsWith('content://');
  }

  void _openHistoryItem(Map<String, dynamic> item) {
    final series = item['series_title']?.toString() ?? '未知影片';
    final episode = item['episode_title']?.toString() ?? '';
    final ruleTitle = item['rule_title']?.toString() ?? '';
    final detailUrl = item['detail_url']?.toString() ?? '';
    final videoUrl = item['video_url']?.toString() ?? '';
    final picUrl = item['pic_url']?.toString();
    final progressSec = (item['progress'] as num?)?.toInt() ?? 0;

    // 核心体验：若历史中已有有效播放地址 (直链/m3u8/lazy)，直连播放器秒级起播并断点续播
    if (videoUrl.isNotEmpty) {
      final cleanSeries = series.contains(' - ') ? series.split(' - ').first : series;
      final displayTitle = episode.isNotEmpty && !cleanSeries.contains(episode)
          ? '$cleanSeries - $episode'
          : cleanSeries;
      Navigator.of(context).pushNamed(
        '/player',
        arguments: {
          'videoUrl': videoUrl,
          'title': displayTitle,
          'ruleTitle': ruleTitle,
          'detailUrl': detailUrl.isNotEmpty ? detailUrl : null,
          if (progressSec > 3) 'initialPosition': Duration(seconds: progressSec),
        },
      ).then((_) => _loadData());
      return;
    }

    if (detailUrl.isNotEmpty && !_isDirectStreamUrl(detailUrl)) {
      final matchedRule = _rulesByTitle[ruleTitle] ??
          HikerRule(
            id: 'hist_${detailUrl.hashCode}',
            title: ruleTitle.isNotEmpty ? ruleTitle : '默认',
            author: '',
            version: '1.0',
            url: detailUrl,
          );
      final cleanSeries = series.contains(' - ') ? series.split(' - ').first : series;
      final ruleItem = RuleItem(
        title: cleanSeries,
        img: picUrl,
        url: detailUrl,
      );
      Navigator.of(context).pushNamed(
        '/detail',
        arguments: {
          'rule': matchedRule,
          'item': ruleItem,
          'targetUrl': detailUrl,
          if (episode.isNotEmpty) 'autoPlayEpisodeTitle': episode,
          if (progressSec > 3) 'initialProgress': progressSec,
        },
      ).then((_) => _loadData());
      return;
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

        final percent = duration > 0 ? ((progress / duration) * 100).toInt() : 0;

        return TvFocusable(
          onTap: () => _openHistoryItem(item),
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
                  FilledButton.tonal(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () => _openHistoryItem(item),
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
