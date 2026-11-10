import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/models/rule.dart';
import '../../domain/models/reader_theme.dart';
import '../../core/engine/js_engine.dart';
import '../../core/database/app_database.dart';
import '../components/tv_focusable_card.dart';
import '../components/hiker_rich_text.dart';
import '../../domain/models/col_type.dart';

// 兼容别名导出
typedef NovelThemeMode = ReaderThemeMode;
typedef NovelThemeConfig = ReaderThemeConfig;

/// 移动端与 TV 端全功能沉浸式小说阅读器 (NovelReaderPage)
/// 支持海阔规则动态正文解析、卷轴滚动与仿真左右翻页双模式、侧滑目录抽屉与护眼主题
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

  // 翻页模式：true 为左右仿真翻页，false 为上下卷轴滚动
  bool _isPageFlipMode = false;

  // 阅读排版偏好
  double _fontSize = 18.0;
  double _lineHeight = 1.8;
  ReaderThemeMode _themeMode = ReaderThemeMode.parchment;
  bool _showControls = false;

  final ScrollController _scrollController = ScrollController();
  late PageController _pageController;

  HikerJsEngine? _jsEngine;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialChapterIndex;
    _currentChapterTitle = widget.chapterTitle;
    _currentContent = widget.initialContent;
    _pageController = PageController(initialPage: _currentIndex);

    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    _recordHistory();
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    _scrollController.dispose();
    _pageController.dispose();
    _jsEngine?.dispose();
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
      progress: _currentIndex,
      duration: widget.chapters.isNotEmpty ? widget.chapters.length : 1,
    );
  }

  /// 动态加载指定章节的正文内容
  Future<void> _loadChapter(int index) async {
    if (index < 0 || index >= widget.chapters.length) return;
    final chapter = widget.chapters[index];
    final title = HikerRichText.getPlainText(chapter['title']?.toString() ?? '第${index + 1}章');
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

        String code = '';
        // 核心支持 1: 如果是子页面 (如 hiker://page/zhengwen)，优先提取子页面专属规则！
        if (url.startsWith('hiker://page/')) {
          final uri = Uri.tryParse(url);
          final path = uri?.path.isNotEmpty == true ? uri!.path : url.replaceFirst('hiker://page/', '').split('?')[0].split('#')[0].trim();
          final subRule = _jsEngine!.getSubPageRule(path);
          if (subRule != null && subRule.isNotEmpty) {
            code = subRule;
          }
        }

        if (code.isEmpty) {
          code = widget.rule!.detailFindRule ?? '';
        }
        if (code.isEmpty) {
          code = "\$.require('auto').autoPage(MY_URL, 'detail')";
        }

        final items = await _jsEngine!.executeCode(code);

        // 核心支持 2: 全面兼容海阔视界多段 rich_text 正文聚合体系
        final contentParagraphs = <String>[];
        for (final item in items) {
          // 过滤掉导航按钮与控制选项
          final itemUrl = item.url ?? '';
          if (itemUrl.startsWith('hiker://page/') ||
              itemUrl.contains('readTheme') ||
              item.title == '上一章' ||
              item.title == '下一章' ||
              item.title == '目录' ||
              item.title == '返回目录' ||
              item.title.contains('没取到，点这里重试')) {
            continue;
          }

          final cleanTitle = HikerRichText.getPlainText(item.title).trim();
          final cleanDesc = item.desc != null ? HikerRichText.getPlainText(item.desc!).trim() : '';

          if (item.colType == ArticleColType.richText || item.colType == ArticleColType.longText) {
            if (cleanTitle.isNotEmpty) {
              contentParagraphs.add(cleanTitle);
            }
          } else if (cleanDesc.length > 50) {
            contentParagraphs.add(cleanDesc);
          } else if (cleanTitle.length > 30) {
            contentParagraphs.add(cleanTitle);
          }
        }

        if (contentParagraphs.isNotEmpty) {
          _currentContent = contentParagraphs.join('\n\n');
        } else {
          // 回退兜底：如果没找到标准段落，从所有 items 中寻找最长的文本
          String fallbackText = '';
          for (final item in items) {
            final t = HikerRichText.getPlainText(item.desc ?? item.title).trim();
            if (t.length > fallbackText.length) {
              fallbackText = t;
            }
          }
          if (fallbackText.isNotEmpty) {
            _currentContent = fallbackText;
          } else {
            _currentContent = '暂无章节正文或解析失败';
          }
        }
      } catch (e) {
        _currentContent = '正文解析出错: $e';
      }
    }

    if (mounted) {
      setState(() {
        _isLoadingChapter = false;
      });
      _recordHistory();

      if (!_isPageFlipMode && _scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = _currentTheme;

    return Scaffold(
      backgroundColor: theme.background,
      drawer: _buildChapterDrawer(theme),
      body: Stack(
        children: [
          // 核心正文阅读区 (点击中央触发控制栏)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              final size = MediaQuery.of(context).size;
              final tapY = details.globalPosition.dy;
              final tapX = details.globalPosition.dx;

              if (tapY > size.height * 0.3 && tapY < size.height * 0.7 &&
                  tapX > size.width * 0.25 && tapX < size.width * 0.75) {
                setState(() => _showControls = !_showControls);
              } else if (_isPageFlipMode) {
                if (tapX < size.width * 0.3) {
                  if (_currentIndex > 0) _loadChapter(_currentIndex - 1);
                } else if (tapX > size.width * 0.7) {
                  if (_currentIndex < widget.chapters.length - 1) _loadChapter(_currentIndex + 1);
                }
              }
            },
            child: _isLoadingChapter
                ? Center(
                    child: CircularProgressIndicator(color: theme.textColor),
                  )
                : _isPageFlipMode
                    ? _buildPageView(theme)
                    : _buildScrollView(theme),
          ),

          // 顶部控制栏
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            top: _showControls ? 0 : -100,
            left: 0,
            right: 0,
            child: _buildTopBar(theme),
          ),

          // 底部控制面板与排版浮层
          AnimatedPositioned(
            duration: const Duration(milliseconds: 220),
            bottom: _showControls ? 0 : -220,
            left: 0,
            right: 0,
            child: _buildBottomPanel(theme),
          ),
        ],
      ),
    );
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
            style: TextStyle(
              fontSize: _fontSize + 6,
              fontWeight: FontWeight.bold,
              color: theme.textColor,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 24),
          SelectableText(
            _currentContent,
            style: TextStyle(
              fontSize: _fontSize,
              height: _lineHeight,
              color: theme.textColor.withOpacity(0.92),
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(height: 36),
          // 上一章 / 下一章跳转按钮
          if (widget.chapters.isNotEmpty)
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.textColor,
                    side: BorderSide(color: theme.textColor.withOpacity(0.3)),
                  ),
                  onPressed: _currentIndex > 0
                      ? () => _loadChapter(_currentIndex - 1)
                      : null,
                  icon: const Icon(Icons.arrow_back_ios_rounded, size: 14),
                  label: const Text('上一章'),
                ),
                Text(
                  '${_currentIndex + 1} / ${widget.chapters.length}',
                  style: TextStyle(color: theme.textColor.withOpacity(0.6), fontSize: 13),
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: theme.textColor,
                    side: BorderSide(color: theme.textColor.withOpacity(0.3)),
                  ),
                  onPressed: _currentIndex < widget.chapters.length - 1
                      ? () => _loadChapter(_currentIndex + 1)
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
            style: TextStyle(
              fontSize: _fontSize + 6,
              fontWeight: FontWeight.bold,
              color: theme.textColor,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 24),
          SelectableText(
            _currentContent,
            style: TextStyle(
              fontSize: _fontSize,
              height: _lineHeight,
              color: theme.textColor.withOpacity(0.92),
              letterSpacing: 0.5,
            ),
          ),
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
          BoxShadow(
            color: Colors.black.withOpacity(0.08),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          IconButton(
            icon: Icon(Icons.arrow_back_ios_new_rounded, color: theme.textColor, size: 20),
            onPressed: () => Navigator.of(context).pop(),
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
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: theme.textColor,
                  ),
                ),
                Text(
                  _currentChapterTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: theme.textColor.withOpacity(0.7),
                  ),
                ),
              ],
            ),
          ),
          // 翻页模式切换
          IconButton(
            tooltip: _isPageFlipMode ? '切换为卷轴连续滑动' : '切换为左右翻页',
            icon: Icon(
              _isPageFlipMode ? Icons.view_day_outlined : Icons.menu_book_outlined,
              color: theme.textColor,
              size: 22,
            ),
            onPressed: () {
              setState(() => _isPageFlipMode = !_isPageFlipMode);
            },
          ),
          // 目录抽屉
          if (widget.chapters.isNotEmpty)
            Builder(
              builder: (ctx) => IconButton(
                tooltip: '目录',
                icon: Icon(Icons.list_alt_rounded, color: theme.textColor, size: 24),
                onPressed: () => Scaffold.of(ctx).openDrawer(),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomPanel(ReaderThemeConfig theme) {
    return Container(
      padding: EdgeInsets.only(
        top: 14,
        left: 18,
        right: 18,
        bottom: MediaQuery.of(context).padding.bottom + 12,
      ),
      decoration: BoxDecoration(
        color: theme.barColor.withOpacity(0.96),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.12),
            blurRadius: 16,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.chapters.isNotEmpty)
            Row(
              children: [
                Text(
                  '第 ${_currentIndex + 1} 章',
                  style: TextStyle(fontSize: 13, color: theme.textColor.withOpacity(0.8)),
                ),
                Expanded(
                  child: Slider(
                    value: _currentIndex.toDouble(),
                    min: 0,
                    max: (widget.chapters.length - 1).toDouble(),
                    divisions: widget.chapters.length > 1 ? widget.chapters.length - 1 : 1,
                    activeColor: theme.textColor,
                    inactiveColor: theme.textColor.withOpacity(0.2),
                    onChanged: (val) {
                      _loadChapter(val.toInt());
                    },
                  ),
                ),
                Text(
                  '共 ${widget.chapters.length} 章',
                  style: TextStyle(fontSize: 13, color: theme.textColor.withOpacity(0.8)),
                ),
              ],
            ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Text('字号: ', style: TextStyle(fontSize: 13, color: theme.textColor)),
                  IconButton(
                    icon: Icon(Icons.text_decrease_rounded, color: theme.textColor, size: 20),
                    onPressed: _fontSize > 14
                        ? () => setState(() => _fontSize -= 1.0)
                        : null,
                  ),
                  Text('${_fontSize.toInt()}', style: TextStyle(fontWeight: FontWeight.bold, color: theme.textColor)),
                  IconButton(
                    icon: Icon(Icons.text_increase_rounded, color: theme.textColor, size: 20),
                    onPressed: _fontSize < 32
                        ? () => setState(() => _fontSize += 1.0)
                        : null,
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
                      margin: const EdgeInsets.symmetric(horizontal: 5),
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color: cfg.background,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: isSelected ? Colors.blueAccent : theme.textColor.withOpacity(0.3),
                          width: isSelected ? 2.5 : 1,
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

  Widget _buildChapterDrawer(ReaderThemeConfig theme) {
    return Drawer(
      backgroundColor: theme.background,
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '目录 (共 ${widget.chapters.length} 章)',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                      color: theme.textColor,
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded, color: theme.textColor),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView.builder(
                itemCount: widget.chapters.length,
                itemBuilder: (ctx, index) {
                  final ch = widget.chapters[index];
                  final title = ch['title']?.toString() ?? '第${index + 1}章';
                  final isSelected = index == _currentIndex;
                  return ListTile(
                    dense: true,
                    selected: isSelected,
                    selectedTileColor: theme.barColor,
                    title: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                        color: isSelected ? theme.textColor : theme.textColor.withOpacity(0.75),
                      ),
                    ),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _loadChapter(index);
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
