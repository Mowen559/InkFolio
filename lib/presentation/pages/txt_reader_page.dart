import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/database/app_database.dart';
import '../../core/device/device_profile.dart';
import '../../core/navigation/safe_navigator.dart';
import '../../core/reader/txt_content_processor.dart';
import '../../core/reader/txt_tts_controller.dart';
import '../../domain/models/reader_theme.dart';
import '../theme/system_ui_style_helper.dart';
import 'reader/reader_tv_helper.dart';
import 'reader/txt_chapter_drawer.dart';
import 'reader/txt_reader_overlays.dart';

export '../../core/reader/txt_content_processor.dart' show TxtChapter;

/// 移动端与桌面端专业级 Txt 大文本阅读器 (支持 UTF-8/UTF-16/GBK 零乱码、目录检索、百分比跳转与离线听书)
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
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  final FocusNode _readerFocusNode = FocusNode(debugLabel: 'txt_reader_surface');
  final FocusNode _topBackFocusNode = FocusNode(debugLabel: 'txt_top_back');

  bool _isLoading = true;
  String? _errorMessage;
  List<TxtChapter> _chapters = [];
  int _currentChapterIndex = 0;
  bool _isPageFlipMode = false;
  ReaderThemeMode _themeMode = ReaderThemeMode.parchment;
  double _fontSize = 18.0;
  final double _lineHeight = 1.72;
  bool _showControls = false;

  final ScrollController _scrollController = ScrollController();
  late final PageController _pageController;
  final TxtTtsController _ttsController = TxtTtsController();

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _ttsController.addListener(_onTtsStateChanged);
    _ttsController.onChapterCompleted = () {
      if (!mounted) return;
      if (_currentChapterIndex + 1 < _chapters.length) {
        _switchChapter(_currentChapterIndex + 1, continueTts: true);
      }
    };
    _loadAndParseText();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  void _onTtsStateChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    SystemUiStyleHelper.restoreFromPlatformBrightness();
    _readerFocusNode.dispose();
    _topBackFocusNode.dispose();
    _ttsController.removeListener(_onTtsStateChanged);
    _ttsController.dispose();
    _scrollController.dispose();
    _pageController.dispose();
    super.dispose();
  }

  Future<void> _loadAndParseText() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      String rawText = widget.initialText ?? '';
      if (rawText.isEmpty && widget.filePath != null && widget.filePath!.isNotEmpty) {
        final file = File(widget.filePath!);
        if (!await file.exists()) throw Exception('本地文本文件不存在: ${widget.filePath}');
        rawText = TxtContentProcessor.decodeBytesSmart(await file.readAsBytes());
      } else if (rawText.isEmpty && widget.url != null && widget.url!.isNotEmpty) {
        final resp = await Dio().get<List<int>>(
          widget.url!,
          options: Options(responseType: ResponseType.bytes, receiveTimeout: const Duration(seconds: 20)),
        );
        rawText = TxtContentProcessor.decodeBytesSmart(resp.data ?? const []);
      }

      if (rawText.trim().isEmpty) throw Exception('读取到的文本内容为空');
      _chapters = TxtContentProcessor.splitChapters(rawText);
      await _restoreReadingProgress();
      if (mounted) setState(() => _isLoading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = '$e';
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _restoreReadingProgress() async {
    final saved = await AppDatabase.instance.getVar('txt_pos@${widget.title}');
    final idx = int.tryParse(saved ?? '') ?? 0;
    if (idx >= 0 && idx < _chapters.length) _currentChapterIndex = idx;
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
      mediaType: 'novel',
      progress: index,
      duration: _chapters.length,
    );
  }

  void _switchChapter(int index, {bool continueTts = false}) {
    if (index < 0 || index >= _chapters.length) return;
    final wasSpeaking = _ttsController.isSpeaking || continueTts;
    setState(() => _currentChapterIndex = index);
    _saveProgress(index);

    if (_isPageFlipMode) {
      if (_pageController.hasClients) _pageController.jumpToPage(index);
    } else if (_scrollController.hasClients) {
      _scrollController.jumpTo(0);
    }

    if (wasSpeaking) {
      _ttsController.startChapter(_chapters[index]);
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

  Future<void> _promptPercentageJump() async {
    if (_chapters.isEmpty) return;
    final currentPct = ((_currentChapterIndex + 1) / _chapters.length * 100).toStringAsFixed(1);
    final ctrl = TextEditingController(text: currentPct);
    final targetPct = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('按百分比跳转进度'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onSubmitted: (v) => Navigator.pop(ctx, double.tryParse(v.trim())),
          decoration: const InputDecoration(
            labelText: '输入目标百分比 (0 ~ 100)',
            suffixText: '%',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, double.tryParse(ctrl.text.trim())),
            child: const Text('跳转'),
          ),
        ],
      ),
    );
    if (targetPct != null && mounted) {
      final idx = ((targetPct.clamp(0.0, 100.0) / 100.0) * (_chapters.length - 1)).round();
      _switchChapter(idx);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ReaderThemeConfig.fromMode(_themeMode);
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
        onPrevious: () => _switchChapter(_currentChapterIndex - 1),
        onNext: () => _switchChapter(_currentChapterIndex + 1),
        onOpenDrawer: _chapters.isNotEmpty ? () => _scaffoldKey.currentState?.openDrawer() : null,
        onExit: () => Navigator.of(context).maybePop(),
      ),
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: theme.background,
        drawer: TxtChapterDrawer(
          chapters: _chapters,
          currentChapterIndex: _currentChapterIndex,
          theme: theme,
          onSelectChapter: _switchChapter,
        ),
        onDrawerChanged: (isOpened) {
          if (!isOpened && !_showControls && _readerFocusNode.canRequestFocus) {
            _readerFocusNode.requestFocus();
          }
        },
        body: _isLoading
            ? Center(child: CircularProgressIndicator(color: theme.textColor))
            : _errorMessage != null
                ? _buildErrorView(theme)
                : _buildReaderContent(theme),
      ),
    );
  }

  Widget _buildErrorView(ReaderThemeConfig theme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded, size: 48, color: theme.textColor),
            const SizedBox(height: 12),
            Text('加载文本失败', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: theme.textColor)),
            const SizedBox(height: 8),
            Text(_errorMessage ?? '未知异常', textAlign: TextAlign.center, style: TextStyle(fontSize: 13, color: theme.textColor.withAlpha(160))),
            const SizedBox(height: 20),
            ReaderTvPillButton(
              autoFocus: true,
              label: '重试',
              icon: Icons.refresh,
              foregroundColor: theme.textColor,
              backgroundColor: theme.barColor,
              onTap: _loadAndParseText,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildReaderContent(ReaderThemeConfig theme) {
    final chapter = _chapters.isNotEmpty ? _chapters[_currentChapterIndex] : null;
    final speaking = _ttsController.isSpeaking;
    return Stack(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            final size = MediaQuery.sizeOf(context);
            final x = details.globalPosition.dx, y = details.globalPosition.dy;
            if (y > size.height * 0.3 && y < size.height * 0.7 && x > size.width * 0.25 && x < size.width * 0.75) {
              _toggleControls();
            } else if (_isPageFlipMode) {
              if (x < size.width * 0.3 && _currentChapterIndex > 0) _switchChapter(_currentChapterIndex - 1);
              if (x > size.width * 0.7 && _currentChapterIndex < _chapters.length - 1) _switchChapter(_currentChapterIndex + 1);
            }
          },
          child: _isPageFlipMode ? _buildPageView(theme) : _buildScrollView(theme, chapter),
        ),
        if (speaking && !_showControls)
          Positioned(
            left: 16,
            right: 16,
            bottom: MediaQuery.paddingOf(context).bottom + 14,
            child: TxtTtsMiniBar(theme: theme, ttsController: _ttsController, chapter: chapter),
          ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          top: _showControls ? 0 : -110,
          left: 0,
          right: 0,
          child: ExcludeFocus(
            excluding: !_showControls,
            child: TxtReaderTopBar(
              theme: theme,
              bookTitle: widget.title,
              currentChapter: chapter,
              isPageFlipMode: _isPageFlipMode,
              isTtsSpeaking: speaking,
              backFocusNode: _topBackFocusNode,
              onBack: () => SafeNavigator.safePop(context),
              onToggleTts: () {
                if (speaking) {
                  _ttsController.stop();
                } else if (chapter != null) {
                  _ttsController.startChapter(chapter);
                }
              },
              onTogglePageMode: () => setState(() => _isPageFlipMode = !_isPageFlipMode),
              onOpenDrawer: () => _scaffoldKey.currentState?.openDrawer(),
            ),
          ),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          bottom: _showControls ? 0 : -240,
          left: 0,
          right: 0,
          child: ExcludeFocus(
            excluding: !_showControls,
            child: TxtReaderBottomPanel(
              theme: theme,
              themeMode: _themeMode,
              currentChapterIndex: _currentChapterIndex,
              totalChapters: _chapters.length,
              fontSize: _fontSize,
              onJumpChapter: _switchChapter,
              onPercentageJump: _promptPercentageJump,
              onDecreaseFont: _fontSize > 14 ? () => setState(() => _fontSize -= 1.0) : null,
              onIncreaseFont: _fontSize < 32 ? () => setState(() => _fontSize += 1.0) : null,
              onThemeChanged: (mode) => setState(() => _themeMode = mode),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBodyText(ReaderThemeConfig theme, String content) {
    final isTv = DeviceProfile.isTv(context);
    final style = TextStyle(fontSize: _fontSize, height: _lineHeight, color: theme.textColor.withAlpha(235), letterSpacing: 0.4);
    return isTv ? Text(content, style: style) : SelectableText(content, style: style);
  }

  Widget _buildScrollView(ReaderThemeConfig theme, TxtChapter? chapter) {
    return SingleChildScrollView(
      controller: _scrollController,
      padding: EdgeInsets.fromLTRB(22, MediaQuery.paddingOf(context).top + 28, 22, MediaQuery.paddingOf(context).bottom + 64),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (chapter != null) ...[
            Text(chapter.title, style: TextStyle(fontSize: _fontSize + 5, fontWeight: FontWeight.bold, color: theme.textColor, height: 1.4)),
            const SizedBox(height: 22),
            _buildBodyText(theme, chapter.content),
          ],
          const SizedBox(height: 32),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              ReaderTvPillButton(
                label: '上一章',
                icon: Icons.arrow_back_ios_rounded,
                foregroundColor: theme.textColor,
                borderSide: BorderSide(color: theme.textColor.withAlpha(75)),
                onTap: _currentChapterIndex > 0 ? () => _switchChapter(_currentChapterIndex - 1) : null,
              ),
              Text('${_currentChapterIndex + 1} / ${_chapters.length}', style: TextStyle(color: theme.textColor.withAlpha(150), fontSize: 13)),
              ReaderTvPillButton(
                label: '下一章',
                icon: Icons.arrow_forward_ios_rounded,
                iconTrailing: true,
                foregroundColor: theme.textColor,
                borderSide: BorderSide(color: theme.textColor.withAlpha(75)),
                onTap: _currentChapterIndex < _chapters.length - 1 ? () => _switchChapter(_currentChapterIndex + 1) : null,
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
      itemBuilder: (_, index) {
        final ch = _chapters[index];
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(22, MediaQuery.paddingOf(context).top + 28, 22, MediaQuery.paddingOf(context).bottom + 54),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(ch.title, style: TextStyle(fontSize: _fontSize + 5, fontWeight: FontWeight.bold, color: theme.textColor, height: 1.4)),
              const SizedBox(height: 22),
              _buildBodyText(theme, ch.content),
            ],
          ),
        );
      },
    );
  }
}
