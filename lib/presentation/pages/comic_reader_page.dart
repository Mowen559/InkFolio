import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/database/app_database.dart';
import '../../core/engine/hiker_reader_chapter_loader.dart';
import '../../core/navigation/safe_navigator.dart';
import '../../core/router/hiker_action_parser.dart';
import '../../domain/models/rule.dart';
import '../theme/system_ui_style_helper.dart';
import 'reader/comic_episodes_sheet.dart';
import 'reader/comic_scroll_page_tracker.dart';
import 'reader/reader_offline_actions.dart';
import 'reader/reader_tv_helper.dart';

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
  final FocusNode _readerFocusNode = FocusNode(debugLabel: 'comic_reader_surface');
  final FocusNode _topBackFocusNode = FocusNode(debugLabel: 'comic_top_back');
  final FocusNode _topModeFocusNode = FocusNode(debugLabel: 'comic_top_mode');
  final FocusNode _topDownloadFocusNode = FocusNode(debugLabel: 'comic_top_download');
  final FocusNode _topMenuFocusNode = FocusNode(debugLabel: 'comic_top_menu');
  final FocusNode _prevEpFocusNode = FocusNode(debugLabel: 'comic_prev_ep');
  final FocusNode _nextEpFocusNode = FocusNode(debugLabel: 'comic_next_ep');

  late int _currentIndex;
  late String _currentEpisodeTitle;
  late List<String> _currentImages;
  bool _isLoadingEpisode = false;

  ComicReadingMode _mode = ComicReadingMode.scroll;
  int _currentPageIndex = 0;
  bool _showControls = false;

  final ScrollController _scrollController = ScrollController();
  final ComicScrollPageTracker _scrollPageTracker = ComicScrollPageTracker();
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
    if (widget.episodes.isEmpty || widget.images.isNotEmpty) {
      _recordHistory();
    } else {
      _loadEpisode(_currentIndex);
    }
  }

  @override
  void dispose() {
    SystemUiStyleHelper.restoreFromPlatformBrightness();
    _readerFocusNode.dispose();
    _topBackFocusNode.dispose();
    _topModeFocusNode.dispose();
    _topDownloadFocusNode.dispose();
    _topMenuFocusNode.dispose();
    _prevEpFocusNode.dispose();
    _nextEpFocusNode.dispose();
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
      mediaType: 'comic',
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
    _scrollPageTracker.clear();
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
          extra: Map<String, dynamic>.from(episode['extra'] as Map? ?? const {}),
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
    if (_showControls) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_prevEpFocusNode.hasPrimaryFocus && !_prevEpFocusNode.canRequestFocus && _nextEpFocusNode.canRequestFocus) {
          _nextEpFocusNode.requestFocus();
        } else if (_nextEpFocusNode.hasPrimaryFocus && !_nextEpFocusNode.canRequestFocus && _prevEpFocusNode.canRequestFocus) {
          _prevEpFocusNode.requestFocus();
        }
      });
    }
  }

  List<String> _chapterImages(String? url, String? image) {
    if (url != null && url.isNotEmpty) {
      final pics = HikerActionParser.parseNavigation(url).picUrls;
      if (pics != null) return pics;
      final parsed = HikerActionParser.extractUrlAndHeaders(url);
      final path = Uri.tryParse(parsed.url)?.path ?? '';
      if (RegExp(r'\.(?:jpe?g|png|webp|gif|avif)$', caseSensitive: false).hasMatch(path)) {
        return [url];
      }
    }
    return image != null && image.startsWith('http') ? [image] : const [];
  }

  void _focusPrimaryControl() {
    if (_nextEpFocusNode.canRequestFocus) {
      _nextEpFocusNode.requestFocus();
    } else if (_topBackFocusNode.canRequestFocus) {
      _topBackFocusNode.requestFocus();
    }
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_showControls) {
        if (_topBackFocusNode.canRequestFocus) _topBackFocusNode.requestFocus();
      } else {
        if (_readerFocusNode.canRequestFocus) _readerFocusNode.requestFocus();
      }
    });
  }

  void _turnFlipPage(int delta) {
    if (_mode != ComicReadingMode.flip || !_pageController.hasClients) {
      if (delta < 0 && _currentIndex > 0) _loadEpisode(_currentIndex - 1);
      if (delta > 0 && _currentIndex < widget.episodes.length - 1) _loadEpisode(_currentIndex + 1);
      return;
    }
    final nextPage = _currentPageIndex + delta;
    if (nextPage >= 0 && nextPage < _currentImages.length) {
      _pageController.animateToPage(
        nextPage,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    } else if (delta < 0 && _currentIndex > 0) {
      _loadEpisode(_currentIndex - 1);
    } else if (delta > 0 && _currentIndex < widget.episodes.length - 1) {
      _loadEpisode(_currentIndex + 1);
    }
  }

  void _showEpisodesDrawer() {
    ComicEpisodesSheet.show(
      context,
      episodes: widget.episodes,
      currentIndex: _currentIndex,
      onSelectEpisode: _loadEpisode,
    ).whenComplete(() {
      if (mounted && !_showControls && _readerFocusNode.canRequestFocus) {
        _readerFocusNode.requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final viewportHeight = MediaQuery.sizeOf(context).height;
    return Focus(
      focusNode: _readerFocusNode,
      autofocus: true,
      skipTraversal: _showControls,
      onKeyEvent: (_, event) => ReaderTvHelper.handleKeyEvent(
        event: event,
        showControls: _showControls,
        viewportHeight: viewportHeight,
        scrollController: _mode == ComicReadingMode.scroll ? _scrollController : null,
        onToggleControls: _toggleControls,
        onPrevious: () {
          if (_currentIndex > 0) _loadEpisode(_currentIndex - 1);
        },
        onNext: () {
          if (_currentIndex < widget.episodes.length - 1) _loadEpisode(_currentIndex + 1);
        },
        onPreviousPage: _mode == ComicReadingMode.flip ? () => _turnFlipPage(-1) : null,
        onNextPage: _mode == ComicReadingMode.flip ? () => _turnFlipPage(1) : null,
        onOpenDrawer: widget.episodes.isNotEmpty ? _showEpisodesDrawer : null,
        onEnsureControlsFocus: () {
          if (_readerFocusNode.hasPrimaryFocus) {
            _focusPrimaryControl();
            return true;
          }
          return false;
        },
        onExit: () => Navigator.of(context).maybePop(),
      ),
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            InteractiveViewer(
              minScale: 1.0,
              maxScale: 3.5,
              child: GestureDetector(
                onTap: _toggleControls,
                child: _isLoadingEpisode
                    ? const Center(child: CircularProgressIndicator(color: Colors.white70))
                    : _currentImages.isEmpty
                        ? const Center(
                            child: Text('未解析到漫画图片，请检查图集源站', style: TextStyle(color: Colors.white60)),
                          )
                        : _mode == ComicReadingMode.scroll
                            ? ComicScrollViewport(
                                tracker: _scrollPageTracker,
                                controller: _scrollController,
                                itemCount: _currentImages.length,
                                currentPageIndex: _currentPageIndex,
                                onPageChanged: (idx) {
                                  if (mounted) setState(() => _currentPageIndex = idx);
                                },
                                itemBuilder: (ctx, idx) => ReaderOfflineActions.buildComicImage(
                                  _currentImages[idx],
                                  fit: BoxFit.fitWidth,
                                  rule: widget.rule,
                                  fallbackReferer: widget.detailUrl,
                                ),
                              )
                            : ComicFlipViewport(
                                controller: _pageController,
                                itemCount: _currentImages.length,
                                onPageChanged: (idx) => setState(() => _currentPageIndex = idx),
                                itemBuilder: (ctx, idx) => ReaderOfflineActions.buildComicImage(
                                  _currentImages[idx],
                                  fit: BoxFit.contain,
                                  rule: widget.rule,
                                  fallbackReferer: widget.detailUrl,
                                ),
                              ),
              ),
            ),
            if (!_showControls && _currentImages.isNotEmpty)
              Positioned(
                bottom: 16,
                right: 16,
                child: ComicPageIndicatorPill(
                  currentPageIndex: _currentPageIndex,
                  totalCount: _currentImages.length,
                ),
              ),
            if (_showControls)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: FocusTraversalGroup(
                  policy: OrderedTraversalPolicy(),
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: (_, event) {
                      if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.arrowDown) {
                        final preferPrev = _topBackFocusNode.hasPrimaryFocus && _prevEpFocusNode.canRequestFocus;
                        final target = preferPrev
                            ? _prevEpFocusNode
                            : (_nextEpFocusNode.canRequestFocus ? _nextEpFocusNode : (_prevEpFocusNode.canRequestFocus ? _prevEpFocusNode : null));
                        if (target != null) {
                          target.requestFocus();
                          return KeyEventResult.handled;
                        }
                      }
                      return KeyEventResult.ignored;
                    },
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
                      ReaderTvIconButton(
                        focusNode: _topBackFocusNode,
                        icon: Icons.arrow_back,
                        color: Colors.white,
                        tooltip: '返回',
                        onTap: () => SafeNavigator.safePop(context),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.comicTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                            ),
                            Text(
                              _currentEpisodeTitle,
                              style: const TextStyle(fontSize: 11, color: Colors.white60),
                            ),
                          ],
                        ),
                      ),
                      ReaderTvIconButton(
                        focusNode: _topModeFocusNode,
                        icon: _mode == ComicReadingMode.scroll
                            ? Icons.view_day_outlined
                            : Icons.auto_stories_outlined,
                        color: Colors.white,
                        tooltip: _mode == ComicReadingMode.scroll ? '切换为横向翻页' : '切换为长卷轴',
                        onTap: () {
                          final nextMode = _mode == ComicReadingMode.scroll
                              ? ComicReadingMode.flip
                              : ComicReadingMode.scroll;
                          setState(() => _mode = nextMode);
                          if (nextMode == ComicReadingMode.flip) {
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted && _pageController.hasClients) {
                                _pageController.jumpToPage(_currentPageIndex);
                              }
                            });
                          }
                        },
                      ),
                      if (_currentImages.isNotEmpty)
                        ReaderTvIconButton(
                          focusNode: _topDownloadFocusNode,
                          icon: Icons.download_for_offline_outlined,
                          color: Colors.white,
                          tooltip: '缓存本话图片',
                          onTap: () => ReaderOfflineActions.cacheComicAlbum(
                            context,
                            comicTitle: widget.comicTitle,
                            episodeTitle: _currentEpisodeTitle,
                            images: _currentImages,
                            rule: widget.rule,
                          ),
                        ),
                      ReaderTvIconButton(
                        focusNode: _topMenuFocusNode,
                        icon: Icons.menu,
                        color: Colors.white,
                        tooltip: '话数目录',
                        onTap: _showEpisodesDrawer,
                      ),
                    ],
                  ),
                ),
                  ),
                ),
              ),
            if (_showControls)
              Positioned(
                bottom: 0,
                left: 0,
                right: 0,
                child: FocusTraversalGroup(
                  policy: OrderedTraversalPolicy(),
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    onKeyEvent: (_, event) {
                      if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.arrowUp) {
                        final target = _prevEpFocusNode.hasPrimaryFocus ? _topBackFocusNode : _topMenuFocusNode;
                        if (target.canRequestFocus) {
                          target.requestFocus();
                          return KeyEventResult.handled;
                        }
                      }
                      return KeyEventResult.ignored;
                    },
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
                      ReaderTvPillButton(
                        focusNode: _prevEpFocusNode,
                        label: '上一话',
                        icon: Icons.arrow_back_ios,
                        foregroundColor: Colors.white,
                        borderSide: const BorderSide(color: Colors.white24),
                        onTap: _currentIndex > 0 ? () => _loadEpisode(_currentIndex - 1) : null,
                      ),
                      Text(
                        '第 ${_currentIndex + 1} / ${widget.episodes.isNotEmpty ? widget.episodes.length : 1} 话',
                        style: const TextStyle(fontSize: 13, color: Colors.white70),
                      ),
                      ReaderTvPillButton(
                        focusNode: _nextEpFocusNode,
                        label: '下一话',
                        icon: Icons.arrow_forward_ios,
                        iconTrailing: true,
                        foregroundColor: Colors.white,
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        onTap: _currentIndex < widget.episodes.length - 1
                            ? () => _loadEpisode(_currentIndex + 1)
                            : null,
                      ),
                    ],
                  ),
                ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

}
