import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/database/app_database.dart';
import '../../core/kernel/player_slot_bridge.dart';
import '../../core/device/device_profile.dart';
import '../../core/engine/hiker_reader_chapter_loader.dart';
import '../../core/navigation/safe_navigator.dart';
import '../../domain/models/col_type.dart';
import '../../domain/models/reader_theme.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/rule_item.dart';
import '../components/hiker_rich_text.dart';
import '../kernel/kernel_slot_bar.dart';
import '../theme/system_ui_style_helper.dart';
import 'reader/novel_reader_panels.dart';
import 'reader/reader_offline_actions.dart';
import 'reader/reader_slot_bridge_helper.dart';
import 'reader/reader_tv_helper.dart';

typedef NovelThemeMode = ReaderThemeMode;
typedef NovelThemeConfig = ReaderThemeConfig;

/// 移动端与 TV 端全功能沉浸式小说阅读器 (NovelReaderPage)
class NovelReaderPage extends StatefulWidget {
  final String bookTitle;
  final String chapterTitle;
  final String initialContent;
  final List<Map<String, dynamic>> chapters;
  final int initialChapterIndex;
  final HikerRule? rule;
  final String? detailUrl;

  const NovelReaderPage({
    super.key,
    required this.bookTitle,
    required this.chapterTitle,
    required this.initialContent,
    this.chapters = const [],
    this.initialChapterIndex = 0,
    this.rule,
    this.detailUrl,
  });

  @override
  State<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends State<NovelReaderPage> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final FocusNode _readerFocusNode = FocusNode(debugLabel: 'novel_reader_surface');
  final FocusNode _topBackFocusNode = FocusNode(debugLabel: 'novel_top_back');

  late int _currentIndex;
  late String _currentChapterTitle;
  late String _currentContent;
  bool _isLoadingChapter = false;

  bool _isPageFlipMode = false;
  double _fontSize = 18.0;
  final double _lineHeight = 1.8;
  ReaderThemeMode _themeMode = ReaderThemeMode.parchment;
  bool _showControls = false;

  final ScrollController _scrollController = ScrollController();
  late PageController _pageController;
  final _chapterLoader = HikerReaderChapterLoader();
  int _chapterRequest = 0;
  int? _slotBridgeToken;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.chapters.isEmpty ? 0 : widget.initialChapterIndex.clamp(0, widget.chapters.length - 1);
    _currentChapterTitle = widget.chapterTitle;
    _currentContent = widget.initialContent;
    _pageController = PageController(initialPage: _currentIndex);

    _attachNovelSlotBridge();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    if (widget.chapters.isEmpty) {
      _recordHistory();
    } else {
      _loadChapter(_currentIndex);
    }
  }

  void _attachNovelSlotBridge() {
    _slotBridgeToken = ReaderSlotBridgeHelper.attachNovel(
      title: widget.bookTitle, chapterTitle: _currentChapterTitle,
      detailUrl: widget.detailUrl ?? '', ruleTitle: widget.rule?.title ?? '',
      chapterIndex: () => _currentIndex, totalChapters: widget.chapters.length,
      fontSize: () => _fontSize, themeMode: () => _themeMode,
      pageFlipMode: () => _isPageFlipMode, showControls: () => _showControls,
      onSelectChapter: _loadChapter,
      onFontSize: (s) { if (mounted) setState(() => _fontSize = s); },
      onThemeMode: (m) { if (mounted) setState(() => _themeMode = m); },
      onPageFlipMode: (f) { if (mounted) setState(() => _isPageFlipMode = f); },
      onOverlayHidden: (h) { if (mounted) setState(() => _showControls = !h); },
    );
  }

  @override
  void dispose() {
    PlayerSlotBridge.instance.detachHandler(_slotBridgeToken);
    _slotBridgeToken = null;
    SystemUiStyleHelper.restoreFromPlatformBrightness();
    _readerFocusNode.dispose();
    _topBackFocusNode.dispose();
    _scrollController.dispose();
    _pageController.dispose();
    _chapterLoader.dispose();
    super.dispose();
  }

  ReaderThemeConfig get _currentTheme => ReaderThemeConfig.fromMode(_themeMode);

  void _recordHistory() {
    AppDatabase.instance.addHistory(
      ruleTitle: widget.rule?.title ?? '小说',
      seriesTitle: widget.bookTitle,
      episodeTitle: _currentChapterTitle,
      detailUrl: widget.detailUrl ?? '',
      videoUrl: 'read://',
      mediaType: 'novel',
      progress: _currentIndex,
      duration: widget.chapters.isNotEmpty ? widget.chapters.length : 1,
    );
  }

  Future<void> _loadChapter(int index) async {
    if (index < 0 || index >= widget.chapters.length) return;
    final request = ++_chapterRequest;
    final chapter = widget.chapters[index];
    final title = HikerRichText.getPlainText(chapter['title']?.toString() ?? '第${index + 1}章');
    final url = (chapter['primaryUrl'] ?? chapter['url'])?.toString() ?? '';
    setState(() {
      _currentIndex = index;
      _currentChapterTitle = title;
      _isLoadingChapter = true;
    });

    String? content;
    final rule = widget.rule;
    if (rule != null && url.isNotEmpty) {
      try {
        final items = await _chapterLoader.load(
          rule: rule,
          url: url,
          title: title,
          detailUrl: widget.detailUrl,
          extra: Map<String, dynamic>.from(chapter['extra'] as Map? ?? const {}),
        );
        content = _chapterContent(items);
      } catch (error) {
        debugPrint('[NovelReader] 加载正文失败: $error');
      }
    } else {
      _chapterLoader.dispose();
      final localBody = chapter['content']?.toString();
      if (localBody != null && localBody.isNotEmpty) {
        content = localBody;
      }
    }

    if (!mounted || request != _chapterRequest) return;
    setState(() {
      _currentContent = content ?? (rule == null ? widget.initialContent : '暂无章节正文或解析失败');
      _isLoadingChapter = false;
    });
    if (!_isPageFlipMode && _scrollController.hasClients) _scrollController.jumpTo(0);
    _recordHistory();
    ReaderSlotBridgeHelper.publishNovelSnapshot(
      title: widget.bookTitle, chapterTitle: _currentChapterTitle,
      detailUrl: widget.detailUrl ?? '', ruleTitle: widget.rule?.title ?? '',
      chapterIndex: _currentIndex, chapterCount: widget.chapters.length,
    );
  }

  String? _chapterContent(List<RuleItem> items) {
    final paragraphs = <String>[];
    var fallback = '';
    for (final item in items) {
      final url = item.url ?? '';
      final title = HikerRichText.getPlainText(item.title).trim();
      final desc = HikerRichText.getPlainText(item.desc ?? '').trim();
      if (url.startsWith('hiker://page/') ||
          url.contains('readTheme') ||
          url.contains('autoReader') ||
          const {'上一章', '下一章', '目录', '返回目录'}.contains(title) ||
          title.contains('没取到，点这里重试') ||
          (url.isNotEmpty && url == title && Uri.tryParse(url)?.hasScheme == true)) {
        continue;
      }
      final paragraph = switch (item.colType) {
        ArticleColType.richText || ArticleColType.longText => title.isEmpty ? desc : title,
        _ => desc.length > 50 ? desc : (title.length > 30 ? title : ''),
      };
      if (paragraph.isNotEmpty) paragraphs.add(paragraph);
      final text = desc.isNotEmpty ? desc : title;
      if (text.length > fallback.length) fallback = text;
    }
    if (paragraphs.isNotEmpty) return paragraphs.join('\n\n');
    return fallback.isEmpty ? null : fallback;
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

  void _openChapterDrawer() {
    if (widget.chapters.isEmpty) return;
    _scaffoldKey.currentState?.openDrawer();
  }

  @override
  Widget build(BuildContext context) {
    final theme = _currentTheme;
    final viewportHeight = MediaQuery.sizeOf(context).height;

    return Focus(
      focusNode: _readerFocusNode,
      autofocus: true,
      onKeyEvent: (_, event) => ReaderTvHelper.handleKeyEvent(
        event: event,
        showControls: _showControls,
        viewportHeight: viewportHeight,
        scrollController: _isPageFlipMode ? null : _scrollController,
        onToggleControls: _toggleControls,
        onPrevious: () {
          if (_currentIndex > 0) _loadChapter(_currentIndex - 1);
        },
        onNext: () {
          if (_currentIndex + 1 < widget.chapters.length) _loadChapter(_currentIndex + 1);
        },
        onOpenDrawer: widget.chapters.isNotEmpty ? _openChapterDrawer : null,
        onExit: () => Navigator.of(context).maybePop(),
      ),
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: theme.background,
        drawer: NovelChapterDrawer(
          theme: theme,
          chapters: widget.chapters,
          currentIndex: _currentIndex,
          onSelectChapter: _loadChapter,
        ),
        onDrawerChanged: (isOpened) {
          if (!isOpened && !_showControls && _readerFocusNode.canRequestFocus) {
            _readerFocusNode.requestFocus();
          }
        },
        body: Stack(
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapUp: (details) {
                final size = MediaQuery.of(context).size;
                final tapY = details.globalPosition.dy;
                final tapX = details.globalPosition.dx;

                if (tapY > size.height * 0.3 &&
                    tapY < size.height * 0.7 &&
                    tapX > size.width * 0.25 &&
                    tapX < size.width * 0.75) {
                  _toggleControls();
                } else if (_isPageFlipMode) {
                  if (tapX < size.width * 0.3 && _currentIndex > 0) {
                    _loadChapter(_currentIndex - 1);
                  } else if (tapX > size.width * 0.7 && _currentIndex < widget.chapters.length - 1) {
                    _loadChapter(_currentIndex + 1);
                  }
                }
              },
              child: _isLoadingChapter
                  ? Center(child: CircularProgressIndicator(color: theme.textColor))
                  : _isPageFlipMode
                      ? _buildPageView(theme)
                      : _buildScrollView(theme),
            ),
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              top: _showControls ? 0 : -110,
              left: 0,
              right: 0,
              child: ExcludeFocus(excluding: !_showControls, child: _buildTopBar(theme)),
            ),
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              bottom: _showControls ? 0 : -240,
              left: 0,
              right: 0,
              child: ExcludeFocus(
                excluding: !_showControls,
                child: NovelReaderBottomPanel(
                  theme: theme,
                  themeMode: _themeMode,
                  chapters: widget.chapters,
                  currentIndex: _currentIndex,
                  fontSize: _fontSize,
                  onJumpChapter: _loadChapter,
                  onDecreaseFont: _fontSize > 14 ? () => setState(() => _fontSize -= 1.0) : null,
                  onIncreaseFont: _fontSize < 32 ? () => setState(() => _fontSize += 1.0) : null,
                  onThemeChanged: (mode) => setState(() => _themeMode = mode),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildChapterText(ReaderThemeConfig theme) {
    final isTv = DeviceProfile.isTv(context);
    final style = TextStyle(
      fontSize: _fontSize,
      height: _lineHeight,
      color: theme.textColor.withOpacity(0.92),
      letterSpacing: 0.5,
    );
    return isTv
        ? Text(_currentContent, style: style)
        : SelectableText(_currentContent, style: style);
  }

  Widget _buildScrollView(ReaderThemeConfig theme) {
    return SingleChildScrollView(
      controller: _scrollController,
      padding: EdgeInsets.fromLTRB(
        22,
        MediaQuery.of(context).padding.top + 28,
        22,
        MediaQuery.of(context).padding.bottom + 48,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _currentChapterTitle,
            style: TextStyle(fontSize: _fontSize + 6, fontWeight: FontWeight.bold, color: theme.textColor, height: 1.4),
          ),
          const SizedBox(height: 24),
          _buildChapterText(theme),
          const SizedBox(height: 36),
          if (widget.chapters.isNotEmpty)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                ReaderTvPillButton(
                  label: '上一章',
                  icon: Icons.arrow_back_ios_rounded,
                  foregroundColor: theme.textColor,
                  borderSide: BorderSide(color: theme.textColor.withOpacity(0.3)),
                  onTap: _currentIndex > 0 ? () => _loadChapter(_currentIndex - 1) : null,
                ),
                Text(
                  '${_currentIndex + 1} / ${widget.chapters.length}',
                  style: TextStyle(color: theme.textColor.withOpacity(0.6), fontSize: 13),
                ),
                ReaderTvPillButton(
                  label: '下一章',
                  icon: Icons.arrow_forward_ios_rounded,
                  iconTrailing: true,
                  foregroundColor: theme.textColor,
                  borderSide: BorderSide(color: theme.textColor.withOpacity(0.3)),
                  onTap: _currentIndex < widget.chapters.length - 1 ? () => _loadChapter(_currentIndex + 1) : null,
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildPageView(ReaderThemeConfig theme) {
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        22,
        MediaQuery.of(context).padding.top + 28,
        22,
        MediaQuery.of(context).padding.bottom + 48,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _currentChapterTitle,
            style: TextStyle(fontSize: _fontSize + 6, fontWeight: FontWeight.bold, color: theme.textColor, height: 1.4),
          ),
          const SizedBox(height: 24),
          _buildChapterText(theme),
        ],
      ),
    );
  }

  Widget _buildTopBar(ReaderThemeConfig theme) {
    return Container(
      padding: EdgeInsets.only(
        top: MediaQuery.of(context).padding.top + 6,
        left: 12,
        right: 16,
        bottom: 10,
      ),
      decoration: BoxDecoration(
        color: theme.barColor.withOpacity(0.96),
        boxShadow: [
          BoxShadow(color: Colors.black.withOpacity(0.08), blurRadius: 8, offset: const Offset(0, 2)),
        ],
      ),
      child: Row(
        children: [
          ReaderTvIconButton(
            focusNode: _topBackFocusNode,
            icon: Icons.arrow_back_ios_new_rounded,
            color: theme.textColor,
            size: 20,
            tooltip: '返回',
            onTap: () => SafeNavigator.safePop(context),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.bookTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: theme.textColor),
                ),
                Text(
                  _currentChapterTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: theme.textColor.withOpacity(0.7)),
                ),
              ],
            ),
          ),
          KernelSlotBar(
            slotName: 'player.controlBar',
            evalContext: const {'mediaType': 'novel'},
            foregroundColor: theme.textColor,
            compactIconOnly: true,
          ),
          ReaderTvIconButton(
            tooltip: _isPageFlipMode ? '切换为卷轴连续滑动' : '切换为左右翻页',
            icon: _isPageFlipMode ? Icons.view_day_outlined : Icons.menu_book_outlined,
            color: theme.textColor,
            size: 22,
            onTap: () => setState(() => _isPageFlipMode = !_isPageFlipMode),
          ),
          ReaderTvIconButton(
            tooltip: '离线缓存小说',
            icon: Icons.download_for_offline_outlined,
            color: theme.textColor,
            size: 22,
            onTap: () => ReaderOfflineActions.cacheNovelChapters(
              context,
              bookTitle: widget.bookTitle,
              chapters: widget.chapters,
              currentIndex: _currentIndex,
              currentChapterTitle: _currentChapterTitle,
              currentContent: _currentContent,
              rule: widget.rule,
              detailUrl: widget.detailUrl,
            ),
          ),
          if (widget.chapters.isNotEmpty)
            ReaderTvIconButton(
              tooltip: '目录',
              icon: Icons.list_alt_rounded,
              color: theme.textColor,
              size: 24,
              onTap: _openChapterDrawer,
            ),
        ],
      ),
    );
  }
}
