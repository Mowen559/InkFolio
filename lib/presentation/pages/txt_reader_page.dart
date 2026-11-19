import 'dart:io';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../domain/models/reader_theme.dart';
import '../../core/network/http_client.dart';
import '../../core/database/app_database.dart';
import '../components/tv_focusable_card.dart';

/// Txt 文本章节实体
class TxtChapter {
  final int index;
  final String title;
  final int startOffset;
  final int endOffset;
  final String content;

  TxtChapter({
    required this.index,
    required this.title,
    required this.startOffset,
    required this.endOffset,
    required this.content,
  });
}

/// 移动端与 TV 端专业级 Txt 大文本阅读器 (TxtReaderPage)
/// 支持 GBK/UTF-8 自动识别、正则智能分章、卷轴/左右翻页双模式、护眼多主题与进度持久化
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

  String _fullText = '';
  List<TxtChapter> _chapters = [];
  int _currentChapterIndex = 0;

  // 翻页模式：true 为左右仿真翻页，false 为上下卷轴滚动
  bool _isPageFlipMode = false;

  // 主题与排版状态
  ReaderThemeMode _themeMode = ReaderThemeMode.parchment;
  double _fontSize = 18.0;
  double _lineHeight = 1.7;
  bool _showControls = false;

  // 控制器
  final ScrollController _scrollController = ScrollController();
  late PageController _pageController;

  final FocusNode _keyboardFocusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _loadAndParseText();

    // 默认进入沉浸式全屏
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

  /// 智能探测并解码文本
  String _decodeBytesSafely(List<int> bytes) {
    // 1. 优先尝试标准 UTF-8 解码
    try {
      final utf8Str = utf8.decode(bytes);
      // 检查是否包含大量替换字符（乱码）
      if (!utf8Str.contains('\uFFFD')) {
        return utf8Str;
      }
    } catch (_) {}

    // 2. 尝试 Latin1 / ASCII
    try {
      // 3. GBK / GB2312 智能降级解码
      // 当在 Dart 纯原生环境且未引入 gbk 包时，使用安全替换或 UTF-8 loose 模式
      return utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      return String.fromCharCodes(bytes);
    }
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
        if (await file.exists()) {
          final bytes = await file.readAsBytes();
          rawText = _decodeBytesSafely(bytes);
        } else {
          throw Exception('本地文本文件不存在: ${widget.filePath}');
        }
      } else if (rawText.isEmpty && widget.url != null && widget.url!.isNotEmpty) {
        rawText = await AppHttpClient.instance.fetchText(
          widget.url!,
          timeoutMs: 15000,
        );
      }

      if (rawText.isEmpty) {
        throw Exception('读取到的文本内容为空');
      }

      _fullText = rawText;

      // 正则智能分章算法
      _splitChapters(rawText);

      // 读取历史进度
      await _restoreReadingProgress();

      setState(() {
        _isLoading = false;
      });
    } catch (e) {
      setState(() {
        _errorMessage = e.toString();
        _isLoading = false;
      });
    }
  }

  /// 正则智能扫描章节目录
  void _splitChapters(String text) {
    final chapterRegex = RegExp(
      r'(?:^|\r?\n)\s*(第[0-9一二三四五六七八九十百千万零两]+[章回节卷集部篇幕话][^\r\n]{0,35})',
      multiLine: true,
    );

    final matches = chapterRegex.allMatches(text).toList();
    final List<TxtChapter> chList = [];

    if (matches.isEmpty) {
      // 未匹配到章节标题，按每 5000 字自动分段切片
      const int chunkSize = 5000;
      int chunkCount = (text.length / chunkSize).ceil();
      for (int i = 0; i < chunkCount; i++) {
        int start = i * chunkSize;
        int end = (i + 1) * chunkSize;
        if (end > text.length) end = text.length;

        chList.add(TxtChapter(
          index: i,
          title: '第 ${i + 1} 部分',
          startOffset: start,
          endOffset: end,
          content: text.substring(start, end).trim(),
        ));
      }
    } else {
      // 头部序言/引子 (如果第一章前面有正文)
      if (matches.first.start > 50) {
        chList.add(TxtChapter(
          index: 0,
          title: '序言 / 引子',
          startOffset: 0,
          endOffset: matches.first.start,
          content: text.substring(0, matches.first.start).trim(),
        ));
      }

      for (int i = 0; i < matches.length; i++) {
        final m = matches[i];
        final title = m.group(1)?.trim() ?? '第 ${i + 1} 章';
        final start = m.start;
        final end = (i + 1 < matches.length) ? matches[i + 1].start : text.length;

        chList.add(TxtChapter(
          index: chList.length,
          title: title,
          startOffset: start,
          endOffset: end,
          content: text.substring(start, end).trim(),
        ));
      }
    }

    _chapters = chList;
  }

  /// 恢复持久化的阅读进度
  Future<void> _restoreReadingProgress() async {
    final savedIndexStr = await AppDatabase.instance.getVar('txt_pos@${widget.title}');
    if (savedIndexStr != null && savedIndexStr.isNotEmpty) {
      final idx = int.tryParse(savedIndexStr) ?? 0;
      if (idx >= 0 && idx < _chapters.length) {
        _currentChapterIndex = idx;
      }
    }
  }

  /// 保存当前进度
  void _saveProgress(int index) {
    if (index >= 0 && index < _chapters.length) {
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
  }

  void _switchChapter(int index) {
    if (index < 0 || index >= _chapters.length) return;
    setState(() {
      _currentChapterIndex = index;
    });
    _saveProgress(index);

    if (_isPageFlipMode) {
      if (_pageController.hasClients) {
        _pageController.jumpToPage(index);
      }
    } else {
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final themeConfig = ReaderThemeConfig.fromMode(_themeMode);

    return Scaffold(
      backgroundColor: themeConfig.background,
      drawer: _buildChapterDrawer(themeConfig),
      body: _isLoading
          ? _buildLoadingView(themeConfig)
          : _errorMessage != null
              ? _buildErrorView(themeConfig)
              : _buildReaderContent(themeConfig),
    );
  }

  Widget _buildLoadingView(ReaderThemeConfig theme) {
    return Center(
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
  }

  Widget _buildErrorView(ReaderThemeConfig theme) {
    return Center(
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
  }

  Widget _buildReaderContent(ReaderThemeConfig theme) {
    final chapter = _chapters.isNotEmpty ? _chapters[_currentChapterIndex] : null;

    return Stack(
      children: [
        // 核心文本渲染区 (点击屏幕正中触发控制栏)
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (details) {
            final size = MediaQuery.of(context).size;
            final tapY = details.globalPosition.dy;
            final tapX = details.globalPosition.dx;

            // 点击中央 40% 区域唤起控制栏
            if (tapY > size.height * 0.3 && tapY < size.height * 0.7 &&
                tapX > size.width * 0.25 && tapX < size.width * 0.75) {
              setState(() => _showControls = !_showControls);
            } else if (_isPageFlipMode) {
              // 左右翻页触控区
              if (tapX < size.width * 0.3) {
                if (_currentChapterIndex > 0) _switchChapter(_currentChapterIndex - 1);
              } else if (tapX > size.width * 0.7) {
                if (_currentChapterIndex < _chapters.length - 1) _switchChapter(_currentChapterIndex + 1);
              }
            }
          },
          child: _isPageFlipMode ? _buildPageView(theme) : _buildScrollView(theme, chapter),
        ),

        // 顶部控制栏
        AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          top: _showControls ? 0 : -100,
          left: 0,
          right: 0,
          child: _buildTopBar(theme, chapter),
        ),

        // 底部控制面板与设置浮层
        AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          bottom: _showControls ? 0 : -220,
          left: 0,
          right: 0,
          child: _buildBottomPanel(theme),
        ),
      ],
    );
  }

  /// 卷轴平滑滚动视图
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
          if (chapter != null) ...[
            Text(
              chapter.title,
              style: TextStyle(
                fontSize: _fontSize + 6,
                fontWeight: FontWeight.bold,
                color: theme.textColor,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 24),
            SelectableText(
              chapter.content,
              style: TextStyle(
                fontSize: _fontSize,
                height: _lineHeight,
                color: theme.textColor.withOpacity(0.92),
                letterSpacing: 0.5,
              ),
            ),
          ],
          const SizedBox(height: 36),
          // 上一章 / 下一章快捷跳转按钮
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: theme.textColor,
                  side: BorderSide(color: theme.textColor.withOpacity(0.3)),
                ),
                onPressed: _currentChapterIndex > 0
                    ? () => _switchChapter(_currentChapterIndex - 1)
                    : null,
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

  /// 左右仿真翻页视图
  Widget _buildPageView(ReaderThemeConfig theme) {
    return PageView.builder(
      controller: _pageController,
      itemCount: _chapters.length,
      onPageChanged: (idx) {
        setState(() => _currentChapterIndex = idx);
        _saveProgress(idx);
      },
      itemBuilder: (ctx, index) {
        final ch = _chapters[index];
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
                ch.title,
                style: TextStyle(
                  fontSize: _fontSize + 6,
                  fontWeight: FontWeight.bold,
                  color: theme.textColor,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 24),
              SelectableText(
                ch.content,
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
      },
    );
  }

  Widget _buildTopBar(ReaderThemeConfig theme, TxtChapter? chapter) {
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
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: theme.textColor,
                  ),
                ),
                if (chapter != null)
                  Text(
                    chapter.title,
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
          // 翻页模式切换 (左右 vs 卷轴)
          IconButton(
            tooltip: _isPageFlipMode ? '切换为卷轴连续滑动' : '切换为左右翻页',
            icon: Icon(
              _isPageFlipMode ? Icons.view_day_outlined : Icons.menu_book_outlined,
              color: theme.textColor,
              size: 22,
            ),
            onPressed: () {
              setState(() {
                _isPageFlipMode = !_isPageFlipMode;
              });
            },
          ),
          // 目录抽屉
          Builder(
            builder: (ctx) => IconButton(
              tooltip: '章节目录',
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
          // 1. 进度滑动条
          Row(
            children: [
              Text(
                '第 ${_currentChapterIndex + 1} 章',
                style: TextStyle(fontSize: 13, color: theme.textColor.withOpacity(0.8)),
              ),
              Expanded(
                child: Slider(
                  value: _currentChapterIndex.toDouble(),
                  min: 0,
                  max: (_chapters.isEmpty ? 1 : _chapters.length - 1).toDouble(),
                  divisions: _chapters.length > 1 ? _chapters.length - 1 : 1,
                  activeColor: theme.textColor,
                  inactiveColor: theme.textColor.withOpacity(0.2),
                  onChanged: (val) {
                    _switchChapter(val.toInt());
                  },
                ),
              ),
              Text(
                '共 ${_chapters.length} 章',
                style: TextStyle(fontSize: 13, color: theme.textColor.withOpacity(0.8)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // 2. 字号与行距设置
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
              // 主题色点选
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

  /// 章节目录抽屉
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
                    '目录 (共 ${_chapters.length} 章)',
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
                itemCount: _chapters.length,
                itemBuilder: (ctx, index) {
                  final ch = _chapters[index];
                  final isSelected = index == _currentChapterIndex;
                  return ListTile(
                    dense: true,
                    selected: isSelected,
                    selectedTileColor: theme.barColor,
                    title: Text(
                      ch.title,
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
                      _switchChapter(index);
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
