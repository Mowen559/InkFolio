import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/models/rule.dart';
import '../../core/engine/js_engine.dart';
import '../../core/database/app_database.dart';
import '../components/tv_focusable_card.dart';

/// 小说阅读主题配置
enum NovelThemeMode {
  parchment,
  green,
  white,
  dark,
}

class NovelThemeConfig {
  final String name;
  final Color background;
  final Color textColor;
  final Color barColor;

  const NovelThemeConfig({
    required this.name,
    required this.background,
    required this.textColor,
    required this.barColor,
  });

  static const NovelThemeConfig parchment = NovelThemeConfig(
    name: '羊皮纸',
    background: Color(0xFFF4ECD8),
    textColor: Color(0xFF3E2F1C),
    barColor: Color(0xFFE8DFC8),
  );

  static const NovelThemeConfig green = NovelThemeConfig(
    name: '护眼绿',
    background: Color(0xFFCCE8CF),
    textColor: Color(0xFF1E3B22),
    barColor: Color(0xFFBCE0BF),
  );

  static const NovelThemeConfig white = NovelThemeConfig(
    name: '水墨白',
    background: Color(0xFFFAF9F6),
    textColor: Color(0xFF262626),
    barColor: Color(0xFFEEEEEE),
  );

  static const NovelThemeConfig dark = NovelThemeConfig(
    name: '暗夜黑',
    background: Color(0xFF18181A),
    textColor: Color(0xFFD0D0D5),
    barColor: Color(0xFF242426),
  );

  static NovelThemeConfig fromMode(NovelThemeMode mode) {
    switch (mode) {
      case NovelThemeMode.green:
        return green;
      case NovelThemeMode.white:
        return white;
      case NovelThemeMode.dark:
        return dark;
      case NovelThemeMode.parchment:
      default:
        return parchment;
    }
  }
}

/// 移动端与 TV 端沉浸式小说阅读器 (NovelReaderPage)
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
  late int _currentIndex;
  late String _currentChapterTitle;
  late String _currentContent;
  bool _isLoadingChapter = false;

  // 阅读排版偏好
  double _fontSize = 18.0;
  double _lineHeight = 1.8;
  NovelThemeMode _themeMode = NovelThemeMode.parchment;
  bool _showControls = false;
  final ScrollController _scrollController = ScrollController();

  HikerJsEngine? _jsEngine;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialChapterIndex;
    _currentChapterTitle = widget.chapterTitle;
    _currentContent = widget.initialContent;

    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _recordHistory();
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _scrollController.dispose();
    _jsEngine?.dispose();
    super.dispose();
  }

  NovelThemeConfig get _currentTheme => NovelThemeConfig.fromMode(_themeMode);

  void _recordHistory() {
    AppDatabase.instance.addHistory(
      ruleTitle: widget.rule?.title ?? '小说',
      seriesTitle: widget.bookTitle,
      episodeTitle: _currentChapterTitle,
      detailUrl: widget.detailUrl ?? '',
      videoUrl: '',
      progress: _currentIndex,
      duration: widget.chapters.isNotEmpty ? widget.chapters.length : 1,
    );
  }

  /// 动态加载指定章节的正文内容
  Future<void> _loadChapter(int index) async {
    if (index < 0 || index >= widget.chapters.length) return;
    final chapter = widget.chapters[index];
    final title = chapter['title']?.toString() ?? '第${index + 1}章';
    final url = chapter['url']?.toString() ?? '';

    setState(() {
      _currentIndex = index;
      _currentChapterTitle = title;
      _isLoadingChapter = true;
    });

    if (widget.rule != null && url.isNotEmpty) {
      _jsEngine?.dispose();
      _jsEngine = HikerJsEngine(rule: widget.rule!);
      try {
        await _jsEngine!.initSandbox(
          currentUrl: url,
          page: 1,
          input: url,
        );

        String code = widget.rule!.detailFindRule ?? '';
        if (code.isEmpty) {
          code = "\$.require('auto').autoPage(MY_URL, 'detail')";
        }

        final items = await _jsEngine!.executeCode(code);
        String extractedText = '';
        for (final item in items) {
          if (item.desc != null && item.desc!.length > extractedText.length) {
            extractedText = item.desc!;
          } else if (item.title.length > 50 && item.title.length > extractedText.length) {
            extractedText = item.title;
          }
        }

        if (extractedText.isNotEmpty) {
          _currentContent = extractedText;
        } else {
          _currentContent = '暂未解析到正文内容，请检查源站或规则解析模板。\n\n链接: $url';
        }
      } catch (e) {
        _currentContent = '章节正文加载异常: $e';
      }
    }

    if (mounted) {
      setState(() => _isLoadingChapter = false);
      _scrollController.jumpTo(0);
      _recordHistory();
    }
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
  }

  void _showTableOfContents() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: _currentTheme.background,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          initialChildSize: 0.7,
          maxChildSize: 0.95,
          minChildSize: 0.4,
          expand: false,
          builder: (_, sheetScrollController) {
            return Column(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '目录 (共 ${widget.chapters.length} 章)',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: _currentTheme.textColor,
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close, color: _currentTheme.textColor),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ListView.builder(
                    controller: sheetScrollController,
                    itemCount: widget.chapters.length,
                    itemBuilder: (_, idx) {
                      final ch = widget.chapters[idx];
                      final isCurrent = idx == _currentIndex;
                      final chTitle = ch['title']?.toString() ?? '第${idx + 1}章';

                      return TvFocusable(
                        onTap: () {
                          Navigator.pop(ctx);
                          _loadChapter(idx);
                        },
                        child: ListTile(
                          dense: true,
                          title: Text(
                            chTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: isCurrent ? FontWeight.bold : FontWeight.normal,
                              color: isCurrent
                                  ? Theme.of(context).colorScheme.primary
                                  : _currentTheme.textColor,
                            ),
                          ),
                          trailing: isCurrent
                              ? Icon(
                                  Icons.bookmark_added,
                                  size: 18,
                                  color: Theme.of(context).colorScheme.primary,
                                )
                              : null,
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
    final themeConfig = _currentTheme;

    return Scaffold(
      backgroundColor: themeConfig.background,
      body: Stack(
        children: [
          // 1. 正文阅读手势交互区
          GestureDetector(
            onTap: _toggleControls,
            child: _isLoadingChapter
                ? Center(
                    child: CircularProgressIndicator(
                      color: themeConfig.textColor,
                    ),
                  )
                : Scrollbar(
                    controller: _scrollController,
                    child: SingleChildScrollView(
                      controller: _scrollController,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 24,
                        vertical: 48,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // 章节名
                          Text(
                            _currentChapterTitle,
                            style: TextStyle(
                              fontSize: _fontSize + 4,
                              fontWeight: FontWeight.bold,
                              color: themeConfig.textColor,
                            ),
                          ),
                          const SizedBox(height: 24),
                          // 正文文本
                          Text(
                            _currentContent,
                            style: TextStyle(
                              fontSize: _fontSize,
                              height: _lineHeight,
                              color: themeConfig.textColor,
                              letterSpacing: 0.5,
                            ),
                          ),
                          const SizedBox(height: 48),
                          // 底部翻章快捷按钮
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              TvFocusable(
                                onTap: _currentIndex > 0
                                    ? () => _loadChapter(_currentIndex - 1)
                                    : null,
                                child: OutlinedButton.icon(
                                  onPressed: _currentIndex > 0
                                      ? () => _loadChapter(_currentIndex - 1)
                                      : null,
                                  icon: const Icon(Icons.arrow_back_ios, size: 14),
                                  label: const Text('上一章'),
                                ),
                              ),
                              Text(
                                '${_currentIndex + 1} / ${widget.chapters.isNotEmpty ? widget.chapters.length : 1}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: themeConfig.textColor.withOpacity(0.6),
                                ),
                              ),
                              TvFocusable(
                                onTap: _currentIndex < widget.chapters.length - 1
                                    ? () => _loadChapter(_currentIndex + 1)
                                    : null,
                                child: ElevatedButton.icon(
                                  onPressed: _currentIndex < widget.chapters.length - 1
                                      ? () => _loadChapter(_currentIndex + 1)
                                      : null,
                                  icon: const Icon(Icons.arrow_forward_ios, size: 14),
                                  label: const Text('下一章'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
          ),

          // 2. 顶部工具栏 (带返回键与书名)
          if (_showControls)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: Container(
                color: themeConfig.barColor.withOpacity(0.96),
                padding: EdgeInsets.only(
                  top: MediaQuery.of(context).padding.top + 4,
                  bottom: 8,
                  left: 8,
                  right: 8,
                ),
                child: Row(
                  children: [
                    IconButton(
                      icon: Icon(Icons.arrow_back, color: themeConfig.textColor),
                      onPressed: () => Navigator.pop(context),
                    ),
                    Expanded(
                      child: Text(
                        widget.bookTitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: themeConfig.textColor,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.menu_book, color: themeConfig.textColor),
                      tooltip: '章节目录',
                      onPressed: _showTableOfContents,
                    ),
                  ],
                ),
              ),
            ),

          // 3. 底部快捷设置栏 (字号、排版、主题切换)
          if (_showControls)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                color: themeConfig.barColor.withOpacity(0.96),
                padding: EdgeInsets.only(
                  top: 12,
                  bottom: MediaQuery.of(context).padding.bottom + 12,
                  left: 20,
                  right: 20,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 字号与行距调节
                    Row(
                      children: [
                        Text(
                          '字号',
                          style: TextStyle(fontSize: 13, color: themeConfig.textColor),
                        ),
                        const SizedBox(width: 12),
                        IconButton(
                          icon: Icon(Icons.remove_circle_outline, color: themeConfig.textColor),
                          onPressed: () {
                            if (_fontSize > 13) setState(() => _fontSize -= 1);
                          },
                        ),
                        Text(
                          '${_fontSize.toInt()}',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.bold,
                            color: themeConfig.textColor,
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.add_circle_outline, color: themeConfig.textColor),
                          onPressed: () {
                            if (_fontSize < 32) setState(() => _fontSize += 1);
                          },
                        ),
                        const Spacer(),
                        TextButton.icon(
                          icon: Icon(Icons.list, color: themeConfig.textColor),
                          label: Text(
                            '目录',
                            style: TextStyle(color: themeConfig.textColor),
                          ),
                          onPressed: _showTableOfContents,
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    // 主题切换色块
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceAround,
                      children: NovelThemeMode.values.map((mode) {
                        final cfg = NovelThemeConfig.fromMode(mode);
                        final isSelected = _themeMode == mode;
                        return GestureDetector(
                          onTap: () => setState(() => _themeMode = mode),
                          child: Container(
                            width: 68,
                            height: 34,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: cfg.background,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: isSelected
                                    ? Theme.of(context).colorScheme.primary
                                    : Colors.grey.withOpacity(0.3),
                                width: isSelected ? 2 : 1,
                              ),
                            ),
                            child: Text(
                              cfg.name,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                                color: cfg.textColor,
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
