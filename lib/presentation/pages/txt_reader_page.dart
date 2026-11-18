import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/database/app_database.dart';
import '../../domain/models/reader_theme.dart';
import 'reader/txt_chapter_parser.dart';
import 'reader/txt_reader_overlays.dart';

export 'reader/txt_chapter_parser.dart' show TxtChapter;

/// 移动端与 TV 端专业级 Txt 大文本阅读器 (TxtReaderPage)
///
/// 支持 GBK/UTF-8 自动识别、正则智能分章、卷轴/左右翻页双模式、护眼多主题与进度持久化。
/// 分章解析与覆盖层组件已解耦至 [TxtChapterParser] 与 [txt_reader_overlays.dart]。
class TxtReaderPage extends StatefulWidget {
  final String title;
  final String? filePath;
  final String? url;
  final String? initialText;

  const TxtReaderPage({
    super.key,
    required this.title,
    this.filePath,
    this.url,
    this.initialText,
  });

  @override
  State<TxtReaderPage> createState() => _TxtReaderPageState();
}

class _TxtReaderPageState extends State<TxtReaderPage> {
  bool _isLoading = true;
  String? _errorMessage;

  List<TxtChapter> _chapters = [];
  int _currentChapterIndex = 0;

  bool _isPageFlipMode = false;
  ReaderThemeMode _themeMode = ReaderThemeMode.parchment;
  double _fontSize = 18.0;
  final double _lineHeight = 1.7;
  bool _showControls = false;

  final ScrollController _scrollController = ScrollController();
  late PageController _pageController;
  final FocusNode _keyboardFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _loadAndParseText();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _scrollController.dispose();
    _pageController.dispose();
    _keyboardFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadAndParseText() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final rawText = await TxtChapterParser.loadTextSource(
        initialText: widget.initialText,
        filePath: widget.filePath,
        url: widget.url,
      );
      _chapters = TxtChapterParser.splitChapters(rawText);
      await _restoreReadingProgress();
      if (mounted) setState(() => _isLoading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = e.toString();
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _restoreReadingProgress() async {
    final savedIndexStr = await AppDatabase.instance.getVar('txt_pos@${widget.title}');
    if (savedIndexStr != null && savedIndexStr.isNotEmpty) {
      final idx = int.tryParse(savedIndexStr) ?? 0;
      if (idx >= 0 && idx < _chapters.length) {
        _currentChapterIndex = idx;
      }
    }
  }

  void _saveProgress(int index) {
    if (index < 0 || index >= _chapters.length) return;
    AppDatabase.instance.putVar('txt_pos@${widget.title}', index.toString());
    AppDatabase.instance.addHistory(
      ruleTitle: 'Txt阅读',
      seriesTitle: widget.title,
      episodeTitle: _chapters[index].title,
      detailUrl: widget.url ?? widget.filePath ?? '',
      videoUrl: 'txt://',
      progress: index,
      duration: _chapters.length,
    );
  }

  void _switchChapter(int index) {
    if (index < 0 || index >= _chapters.length) return;
    setState(() => _currentChapterIndex = index);
    _saveProgress(index);

    if (_isPageFlipMode) {
      if (_pageController.hasClients) _pageController.jumpToPage(index);
    } else {
      if (_scrollController.hasClients) _scrollController.jumpTo(0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeConfig = ReaderThemeConfig.fromMode(_themeMode);
    return Scaffold(
      backgroundColor: themeConfig.background,
      drawer: TxtReaderChapterDrawer(
        theme: themeConfig,
        chapters: _chapters,
        currentChapterIndex: _currentChapterIndex,
        onSelectChapter: _switchChapter,
      ),
      body: _isLoading
          ? _buildLoadingView(themeConfig)
          : _errorMessage != null
              ? _buildErrorView(themeConfig)
              : _buildReaderContent(themeConfig),
    );
  }

  Widget _buildLoadingView(ReaderThemeConfig theme) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: theme.textColor),
            const SizedBox(height: 16),
            Text(
              '正在智能识别与分章载入...',
              style: TextStyle(color: theme.textColor.withOpacity(0.7), fontSize: 14),
            ),
          ],
        ),
      );

  Widget _buildErrorView(ReaderThemeConfig theme) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline_rounded, size: 48, color: theme.textColor),
              const SizedBox(height: 16),
              Text(
                '加载文本失败',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: theme.textColor),
              ),
              const SizedBox(height: 8),
              Text(
                _errorMessage ?? '未知异常',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: theme.textColor.withOpacity(0.6)),
              ),
              const SizedBox(height: 24),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.barColor,
                  foregroundColor: theme.textColor,
                ),
                onPressed: _loadAndParseText,
                icon: const Icon(Icons.refresh),
                label: const Text('重试'),
              ),
            ],
          ),
        ),
      );

  Widget _buildReaderContent(ReaderThemeConfig theme) {
    final chapter = _chapters.isNotEmpty ? _chapters[_currentChapterIndex] : null;
    return Stack(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: _handleTapZone,
          child: _isPageFlipMode ? _buildPageView(theme) : _buildScrollView(theme, chapter),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          top: _showControls ? 0 : -100,
          left: 0,
          right: 0,
          child: TxtReaderTopBar(
            theme: theme,
            bookTitle: widget.title,
            currentChapter: chapter,
            isPageFlipMode: _isPageFlipMode,
            onBack: () => Navigator.of(context).pop(),
            onTogglePageMode: () => setState(() => _isPageFlipMode = !_isPageFlipMode),
          ),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          bottom: _showControls ? 0 : -220,
          left: 0,
          right: 0,
          child: TxtReaderBottomPanel(
            theme: theme,
            themeMode: _themeMode,
            currentChapterIndex: _currentChapterIndex,
            totalChapters: _chapters.length,
            fontSize: _fontSize,
            onJumpChapter: _switchChapter,
            onDecreaseFont: _fontSize > 14 ? () => setState(() => _fontSize -= 1.0) : null,
            onIncreaseFont: _fontSize < 32 ? () => setState(() => _fontSize += 1.0) : null,
            onThemeChanged: (mode) => setState(() => _themeMode = mode),
          ),
        ),
      ],
    );
  }

  void _handleTapZone(TapUpDetails details) {
    final size = MediaQuery.of(context).size;
    final tapY = details.globalPosition.dy;
    final tapX = details.globalPosition.dx;

    if (tapY > size.height * 0.3 &&
        tapY < size.height * 0.7 &&
        tapX > size.width * 0.25 &&
        tapX < size.width * 0.75) {
      setState(() => _showControls = !_showControls);
    } else if (_isPageFlipMode) {
      if (tapX < size.width * 0.3 && _currentChapterIndex > 0) {
        _switchChapter(_currentChapterIndex - 1);
      } else if (tapX > size.width * 0.7 && _currentChapterIndex < _chapters.length - 1) {
        _switchChapter(_currentChapterIndex + 1);
      }
    }
  }

  Widget _buildScrollView(ReaderThemeConfig theme, TxtChapter? chapter) {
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
          if (chapter != null)
            TxtChapterBody(
              theme: theme,
              chapter: chapter,
              fontSize: _fontSize,
              lineHeight: _lineHeight,
            ),
          const SizedBox(height: 36),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: theme.textColor,
                  side: BorderSide(color: theme.textColor.withOpacity(0.3)),
                ),
                onPressed: _currentChapterIndex > 0 ? () => _switchChapter(_currentChapterIndex - 1) : null,
                icon: const Icon(Icons.arrow_back_ios_rounded, size: 14),
                label: const Text('上一章'),
              ),
              Text(
                '${_currentChapterIndex + 1} / ${_chapters.length}',
                style: TextStyle(color: theme.textColor.withOpacity(0.6), fontSize: 13),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: theme.textColor,
                  side: BorderSide(color: theme.textColor.withOpacity(0.3)),
                ),
                onPressed: _currentChapterIndex < _chapters.length - 1
                    ? () => _switchChapter(_currentChapterIndex + 1)
                    : null,
                icon: const Icon(Icons.arrow_forward_ios_rounded, size: 14),
                label: const Text('下一章'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPageView(ReaderThemeConfig theme) {
    return PageView.builder(
      controller: _pageController,
      itemCount: _chapters.length,
      onPageChanged: (idx) {
        setState(() => _currentChapterIndex = idx);
        _saveProgress(idx);
      },
      itemBuilder: (ctx, index) => SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          22,
          MediaQuery.of(context).padding.top + 28,
          22,
          MediaQuery.of(context).padding.bottom + 48,
        ),
        child: TxtChapterBody(
          theme: theme,
          chapter: _chapters[index],
          fontSize: _fontSize,
          lineHeight: _lineHeight,
        ),
      ),
    );
  }
}
