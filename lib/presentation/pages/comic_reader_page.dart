import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:cached_network_image/cached_network_image.dart';
import '../../domain/models/rule.dart';
import '../../core/engine/hiker_reader_chapter_loader.dart';
import '../../core/router/hiker_action_parser.dart';
import '../../core/database/app_database.dart';
import '../components/tv_focusable_card.dart';

/// 漫画阅读模式
enum ComicReadingMode {
  scroll, // 上下长卷轴连贯拼接模式 (国漫/条漫)
  flip, // 左右横向翻页模式 (经典日漫)
}

/// 移动端与 TV 跨端沉浸式漫画阅读器 (ComicReaderPage)
class ComicReaderPage extends StatefulWidget {
  final String comicTitle;
  final String episodeTitle;
  final List<String> images;
  final List<Map<String, dynamic>> episodes;
  final int initialEpisodeIndex;
  final HikerRule? rule;
  final String? detailUrl;

  const ComicReaderPage({
    super.key,
    required this.comicTitle,
    required this.episodeTitle,
    required this.images,
    this.episodes = const [],
    this.initialEpisodeIndex = 0,
    this.rule,
    this.detailUrl,
  });

  @override
  State<ComicReaderPage> createState() => _ComicReaderPageState();
}

class _ComicReaderPageState extends State<ComicReaderPage> {
  late int _currentIndex;
  late String _currentEpisodeTitle;
  late List<String> _currentImages;
  bool _isLoadingEpisode = false;

  ComicReadingMode _mode = ComicReadingMode.scroll;
  int _currentPageIndex = 0;
  bool _showControls = false;

  final ScrollController _scrollController = ScrollController();
  late PageController _pageController;
  final _chapterLoader = HikerReaderChapterLoader();
  int _episodeRequest = 0;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.episodes.isEmpty
        ? 0
        : widget.initialEpisodeIndex.clamp(0, widget.episodes.length - 1);
    _currentEpisodeTitle = widget.episodeTitle;
    _currentImages = widget.images;
    _pageController = PageController();

    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (widget.episodes.isEmpty) {
      _recordHistory();
    } else {
      _loadEpisode(_currentIndex);
    }
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _scrollController.dispose();
    _pageController.dispose();
    _chapterLoader.dispose();
    super.dispose();
  }

  void _recordHistory() {
    AppDatabase.instance.addHistory(
      ruleTitle: widget.rule?.title ?? '漫画',
      seriesTitle: widget.comicTitle,
      episodeTitle: _currentEpisodeTitle,
      detailUrl: widget.detailUrl ?? '',
      videoUrl: '',
      progress: _currentIndex,
      duration: widget.episodes.isNotEmpty ? widget.episodes.length : 1,
    );
  }

  Future<void> _loadEpisode(int index) async {
    if (index < 0 || index >= widget.episodes.length) return;
    final request = ++_episodeRequest;
    final episode = widget.episodes[index];
    final title = episode['title']?.toString() ?? '第${index + 1}话';
    final url = (episode['primaryUrl'] ?? episode['url'])?.toString() ?? '';
    _chapterLoader.dispose();
    setState(() {
      _currentIndex = index;
      _currentEpisodeTitle = title;
      _isLoadingEpisode = true;
      _currentPageIndex = 0;
    });

    final rule = widget.rule;
    var images = HikerActionParser.parseNavigation(url).picUrls ?? <String>[];
    if (images.isEmpty && rule != null && url.isNotEmpty) {
      try {
        final items = await _chapterLoader.load(
          rule: rule,
          url: url,
          title: title,
          detailUrl: widget.detailUrl,
          extra:
              Map<String, dynamic>.from(episode['extra'] as Map? ?? const {}),
        );
        images = [
          for (final item in items) ..._chapterImages(item.url, item.img),
        ];
      } catch (error) {
        debugPrint('[ComicReader] 加载话数图片失败: $error');
      }
    }

    if (!mounted || request != _episodeRequest) return;
    setState(() {
      _currentImages = rule == null && images.isEmpty ? widget.images : images;
      _isLoadingEpisode = false;
    });
    if (_scrollController.hasClients) _scrollController.jumpTo(0);
    if (_pageController.hasClients) _pageController.jumpToPage(0);
    _recordHistory();
  }

  List<String> _chapterImages(String? url, String? image) {
    if (url != null && url.isNotEmpty) {
      final pics = HikerActionParser.parseNavigation(url).picUrls;
      if (pics != null) return pics;
      final parsed = HikerActionParser.extractUrlAndHeaders(url);
      final path = Uri.tryParse(parsed.url)?.path ?? '';
      if (RegExp(r'\.(?:jpe?g|png|webp|gif|avif)$', caseSensitive: false)
          .hasMatch(path)) {
        return [url];
      }
    }
    return image != null && image.startsWith('http') ? [image] : const [];
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
  }

  void _showEpisodesDrawer() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.65,
          maxChildSize: 0.9,
          minChildSize: 0.35,
          expand: false,
          builder: (_, sheetScrollController) {
            return Column(
              children: [
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '选集 (共 ${widget.episodes.length} 话)',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: Colors.white,
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white70),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1, color: Colors.white12),
                Expanded(
                  child: GridView.builder(
                    controller: sheetScrollController,
                    padding: const EdgeInsets.all(16),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      mainAxisSpacing: 10,
                      crossAxisSpacing: 10,
                      childAspectRatio: 2.2,
                    ),
                    itemCount: widget.episodes.length,
                    itemBuilder: (_, idx) {
                      final ep = widget.episodes[idx];
                      final isCurrent = idx == _currentIndex;
                      final epTitle = ep['title']?.toString() ?? '${idx + 1}';

                      return TvFocusable(
                        onTap: () {
                          Navigator.pop(ctx);
                          _loadEpisode(idx);
                        },
                        child: Container(
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: isCurrent
                                ? Theme.of(context).colorScheme.primary
                                : Colors.white10,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isCurrent
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.white12,
                            ),
                          ),
                          child: Text(
                            epTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: isCurrent
                                  ? FontWeight.bold
                                  : FontWeight.normal,
                              color: isCurrent ? Colors.white : Colors.white70,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          // 1. 漫画主内容视图 (手势双指缩放支持)
          InteractiveViewer(
            minScale: 1.0,
            maxScale: 3.5,
            child: GestureDetector(
              onTap: _toggleControls,
              child: _isLoadingEpisode
                  ? const Center(
                      child: CircularProgressIndicator(color: Colors.white70),
                    )
                  : _currentImages.isEmpty
                      ? const Center(
                          child: Text(
                            '未解析到漫画图片，请检查图集源站',
                            style: TextStyle(color: Colors.white60),
                          ),
                        )
                      : _mode == ComicReadingMode.scroll
                          ? _buildScrollMode()
                          : _buildFlipMode(),
            ),
          ),

          // 2. 右下角轻量页码进度指示器
          if (!_showControls && _currentImages.isNotEmpty)
            Positioned(
              bottom: 16,
              right: 16,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.65),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${_currentPageIndex + 1} / ${_currentImages.length}',
                  style: const TextStyle(fontSize: 11, color: Colors.white70),
                ),
              ),
            ),

          // 3. 顶部控制栏
          if (_showControls)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                color: Colors.black.withOpacity(0.85),
                padding: EdgeInsets.only(
                  top: MediaQuery.of(context).padding.top + 4,
                  bottom: 8,
                  left: 8,
                  right: 8,
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.arrow_back, color: Colors.white),
                      onPressed: () => Navigator.pop(context),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.comicTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            _currentEpisodeTitle,
                            style: const TextStyle(
                              fontSize: 11,
                              color: Colors.white60,
                            ),
                          ),
                        ],
                      ),
                    ),
                    // 模式切换按钮 (卷轴 vs 翻页)
                    IconButton(
                      icon: Icon(
                        _mode == ComicReadingMode.scroll
                            ? Icons.view_day_outlined
                            : Icons.auto_stories_outlined,
                        color: Colors.white,
                      ),
                      tooltip: _mode == ComicReadingMode.scroll
                          ? '切换为横向翻页'
                          : '切换为长卷轴',
                      onPressed: () {
                        setState(() {
                          _mode = _mode == ComicReadingMode.scroll
                              ? ComicReadingMode.flip
                              : ComicReadingMode.scroll;
                        });
                      },
                    ),
                    IconButton(
                      icon: const Icon(Icons.menu, color: Colors.white),
                      tooltip: '话数目录',
                      onPressed: _showEpisodesDrawer,
                    ),
                  ],
                ),
              ),
            ),

          // 4. 底部控制条 (话数切换)
          if (_showControls)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                color: Colors.black.withOpacity(0.85),
                padding: EdgeInsets.only(
                  top: 12,
                  bottom: MediaQuery.of(context).padding.bottom + 12,
                  left: 20,
                  right: 20,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    TvFocusable(
                      onTap: _currentIndex > 0
                          ? () => _loadEpisode(_currentIndex - 1)
                          : null,
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.white,
                          side: const BorderSide(color: Colors.white24),
                        ),
                        onPressed: _currentIndex > 0
                            ? () => _loadEpisode(_currentIndex - 1)
                            : null,
                        icon: const Icon(Icons.arrow_back_ios, size: 14),
                        label: const Text('上一话'),
                      ),
                    ),
                    Text(
                      '第 ${_currentIndex + 1} / ${widget.episodes.isNotEmpty ? widget.episodes.length : 1} 话',
                      style:
                          const TextStyle(fontSize: 13, color: Colors.white70),
                    ),
                    TvFocusable(
                      onTap: _currentIndex < widget.episodes.length - 1
                          ? () => _loadEpisode(_currentIndex + 1)
                          : null,
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              Theme.of(context).colorScheme.primary,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: _currentIndex < widget.episodes.length - 1
                            ? () => _loadEpisode(_currentIndex + 1)
                            : null,
                        icon: const Icon(Icons.arrow_forward_ios, size: 14),
                        label: const Text('下一话'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 长卷轴模式：垂直无间隙拼缝
  Widget _buildScrollMode() {
    return ListView.builder(
      controller: _scrollController,
      padding: EdgeInsets.zero,
      itemCount: _currentImages.length,
      itemBuilder: (ctx, idx) {
        final imgUrl = _currentImages[idx];
        return CachedNetworkImage(
          imageUrl: imgUrl,
          fit: BoxFit.fitWidth,
          placeholder: (_, __) => Container(
            height: 300,
            color: Colors.grey.shade900,
            child: const Center(
              child: SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: Colors.white24),
              ),
            ),
          ),
          errorWidget: (_, __, ___) => Container(
            height: 200,
            color: Colors.grey.shade900,
            alignment: Alignment.center,
            child:
                const Text('图片加载失败', style: TextStyle(color: Colors.white38)),
          ),
        );
      },
    );
  }

  /// 经典横向翻页模式
  Widget _buildFlipMode() {
    return PageView.builder(
      controller: _pageController,
      itemCount: _currentImages.length,
      onPageChanged: (idx) {
        setState(() => _currentPageIndex = idx);
      },
      itemBuilder: (ctx, idx) {
        final imgUrl = _currentImages[idx];
        return Center(
          child: CachedNetworkImage(
            imageUrl: imgUrl,
            fit: BoxFit.contain,
            placeholder: (_, __) => const Center(
              child: CircularProgressIndicator(color: Colors.white24),
            ),
            errorWidget: (_, __, ___) => const Center(
              child: Text('图片加载失败', style: TextStyle(color: Colors.white38)),
            ),
          ),
        );
      },
    );
  }
}
