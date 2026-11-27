import 'dart:io';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/database/app_database.dart';
import '../../core/reader/txt_content_processor.dart';
import '../../core/reader/txt_tts_controller.dart';
import '../../domain/models/reader_theme.dart';
import '../theme/system_ui_style_helper.dart';
import 'reader/txt_chapter_drawer.dart';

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
    return Scaffold(
      backgroundColor: theme.background,
      drawer: TxtChapterDrawer(
        chapters: _chapters,
        currentChapterIndex: _currentChapterIndex,
        theme: theme,
        onSelectChapter: _switchChapter,
      ),
      body: _isLoading
          ? Center(child: CircularProgressIndicator(color: theme.textColor))
          : _errorMessage != null
              ? _buildErrorView(theme)
              : _buildReaderContent(theme),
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
            ElevatedButton.icon(onPressed: _loadAndParseText, icon: const Icon(Icons.refresh), label: const Text('重试')),
          ],
        ),
      ),
    );
  }

  Widget _buildReaderContent(ReaderThemeConfig theme) {
    final chapter = _chapters.isNotEmpty ? _chapters[_currentChapterIndex] : null;
    return Stack(
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            final size = MediaQuery.sizeOf(context);
            final x = details.globalPosition.dx, y = details.globalPosition.dy;
            if (y > size.height * 0.3 && y < size.height * 0.7 && x > size.width * 0.25 && x < size.width * 0.75) {
              setState(() => _showControls = !_showControls);
            } else if (_isPageFlipMode) {
              if (x < size.width * 0.3 && _currentChapterIndex > 0) _switchChapter(_currentChapterIndex - 1);
              if (x > size.width * 0.7 && _currentChapterIndex < _chapters.length - 1) _switchChapter(_currentChapterIndex + 1);
            }
          },
          child: _isPageFlipMode ? _buildPageView(theme) : _buildScrollView(theme, chapter),
        ),
        if (_ttsController.isSpeaking && !_showControls)
          Positioned(
            left: 16,
            right: 16,
            bottom: MediaQuery.paddingOf(context).bottom + 14,
            child: _buildTtsMiniBar(theme, chapter),
          ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          top: _showControls ? 0 : -110,
          left: 0,
          right: 0,
          child: _buildTopBar(theme, chapter),
        ),
        AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          bottom: _showControls ? 0 : -240,
          left: 0,
          right: 0,
          child: _buildBottomPanel(theme, chapter),
        ),
      ],
    );
  }

  Widget _buildTtsMiniBar(ReaderThemeConfig theme, TxtChapter? chapter) {
    return Material(
      elevation: 6,
      borderRadius: BorderRadius.circular(24),
      color: theme.barColor.withAlpha(242),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        child: Row(
          children: [
            Icon(Icons.headphones_rounded, size: 18, color: theme.textColor),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                '正在朗读 (${_ttsController.progressLabel}): ${_ttsController.currentSegment}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: theme.textColor),
              ),
            ),
            TextButton(
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact),
              onPressed: () => _ttsController.cycleRate(chapter),
              child: Text('${_ttsController.speechRate}x', style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold)),
            ),
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: '停止朗读',
              icon: const Icon(Icons.stop_circle_outlined, color: Colors.redAccent, size: 20),
              onPressed: () => _ttsController.stop(),
            ),
          ],
        ),
      ),
    );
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
            SelectableText(chapter.content, style: TextStyle(fontSize: _fontSize, height: _lineHeight, color: theme.textColor.withAlpha(235), letterSpacing: 0.4)),
          ],
          const SizedBox(height: 32),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              OutlinedButton.icon(
                onPressed: _currentChapterIndex > 0 ? () => _switchChapter(_currentChapterIndex - 1) : null,
                icon: const Icon(Icons.arrow_back_ios_rounded, size: 14),
                label: const Text('上一章'),
              ),
              Text('${_currentChapterIndex + 1} / ${_chapters.length}', style: TextStyle(color: theme.textColor.withAlpha(150), fontSize: 13)),
              OutlinedButton.icon(
                onPressed: _currentChapterIndex < _chapters.length - 1 ? () => _switchChapter(_currentChapterIndex + 1) : null,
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
      itemBuilder: (_, index) {
        final ch = _chapters[index];
        return SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(22, MediaQuery.paddingOf(context).top + 28, 22, MediaQuery.paddingOf(context).bottom + 54),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(ch.title, style: TextStyle(fontSize: _fontSize + 5, fontWeight: FontWeight.bold, color: theme.textColor, height: 1.4)),
              const SizedBox(height: 22),
              SelectableText(ch.content, style: TextStyle(fontSize: _fontSize, height: _lineHeight, color: theme.textColor.withAlpha(235), letterSpacing: 0.4)),
            ],
          ),
        );
      },
    );
  }

  Widget _buildTopBar(ReaderThemeConfig theme, TxtChapter? chapter) {
    final speaking = _ttsController.isSpeaking;
    return Container(
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + 6, left: 10, right: 12, bottom: 10),
      color: theme.barColor.withAlpha(245),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.arrow_back_ios_new_rounded, color: theme.textColor, size: 20),
            onPressed: () => Navigator.of(context).pop(),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: theme.textColor)),
                if (chapter != null)
                  Text(chapter.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: theme.textColor.withAlpha(175))),
              ],
            ),
          ),
          IconButton(
            tooltip: speaking ? '停止听书朗读' : '开始离线听书朗读',
            icon: Icon(speaking ? Icons.stop_circle_rounded : Icons.headphones_rounded, color: speaking ? Colors.redAccent : theme.textColor, size: 22),
            onPressed: () {
              if (speaking) {
                _ttsController.stop();
              } else if (chapter != null) {
                _ttsController.startChapter(chapter);
              }
            },
          ),
          IconButton(
            tooltip: _isPageFlipMode ? '切换为卷轴滚动' : '切换为左右翻页',
            icon: Icon(_isPageFlipMode ? Icons.view_day_outlined : Icons.menu_book_outlined, color: theme.textColor, size: 22),
            onPressed: () => setState(() => _isPageFlipMode = !_isPageFlipMode),
          ),
          Builder(
            builder: (ctx) => IconButton(
              tooltip: '章节目录与搜索',
              icon: Icon(Icons.list_alt_rounded, color: theme.textColor, size: 23),
              onPressed: () => Scaffold.of(ctx).openDrawer(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomPanel(ReaderThemeConfig theme, TxtChapter? chapter) {
    final pct = _chapters.isEmpty ? 0.0 : ((_currentChapterIndex + 1) / _chapters.length * 100);
    return Container(
      padding: EdgeInsets.fromLTRB(18, 12, 18, MediaQuery.paddingOf(context).bottom + 12),
      decoration: BoxDecoration(
        color: theme.barColor.withAlpha(246),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Text('第 ${_currentChapterIndex + 1} 章', style: TextStyle(fontSize: 12.5, color: theme.textColor.withAlpha(200))),
              Expanded(
                child: Slider(
                  value: _currentChapterIndex.toDouble().clamp(0, (_chapters.isEmpty ? 1 : _chapters.length - 1).toDouble()),
                  min: 0,
                  max: (_chapters.isEmpty ? 1 : _chapters.length - 1).toDouble(),
                  activeColor: theme.textColor,
                  inactiveColor: theme.textColor.withAlpha(55),
                  onChanged: (val) => _switchChapter(val.toInt()),
                ),
              ),
              InkWell(
                onTap: _promptPercentageJump,
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Text(
                    '${pct.toStringAsFixed(1)}%',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: theme.textColor, decoration: TextDecoration.underline),
                  ),
                ),
              ),
            ],
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Text('字号 ', style: TextStyle(fontSize: 13, color: theme.textColor)),
                  IconButton(
                    icon: Icon(Icons.text_decrease_rounded, color: theme.textColor, size: 19),
                    onPressed: _fontSize > 14 ? () => setState(() => _fontSize -= 1.0) : null,
                  ),
                  Text('${_fontSize.toInt()}', style: TextStyle(fontWeight: FontWeight.bold, color: theme.textColor)),
                  IconButton(
                    icon: Icon(Icons.text_increase_rounded, color: theme.textColor, size: 19),
                    onPressed: _fontSize < 32 ? () => setState(() => _fontSize += 1.0) : null,
                  ),
                ],
              ),
              Row(
                children: ReaderThemeMode.values.map((mode) {
                  final cfg = ReaderThemeConfig.fromMode(mode);
                  final isSelected = _themeMode == mode;
                  return GestureDetector(
                    onTap: () => setState(() => _themeMode = mode),
                    child: Container(
                      margin: const EdgeInsets.symmetric(horizontal: 4),
                      width: 25,
                      height: 25,
                      decoration: BoxDecoration(
                        color: cfg.background,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected ? Colors.blueAccent : theme.textColor.withAlpha(80),
                          width: isSelected ? 2.4 : 1,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
