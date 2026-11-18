import 'package:flutter/material.dart';
import '../../../domain/models/reader_theme.dart';
import 'txt_chapter_parser.dart';

/// TXT 阅读器顶部控制栏
class TxtReaderTopBar extends StatelessWidget {
  final ReaderThemeConfig theme;
  final String bookTitle;
  final TxtChapter? currentChapter;
  final bool isPageFlipMode;
  final VoidCallback onBack;
  final VoidCallback onTogglePageMode;

  const TxtReaderTopBar({
    super.key,
    required this.theme,
    required this.bookTitle,
    required this.currentChapter,
    required this.isPageFlipMode,
    required this.onBack,
    required this.onTogglePageMode,
  });

  @override
  Widget build(BuildContext context) {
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
            onPressed: onBack,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  bookTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: theme.textColor),
                ),
                if (currentChapter != null)
                  Text(
                    currentChapter!.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: theme.textColor.withOpacity(0.7)),
                  ),
              ],
            ),
          ),
          IconButton(
            tooltip: isPageFlipMode ? '切换为卷轴连续滑动' : '切换为左右翻页',
            icon: Icon(
              isPageFlipMode ? Icons.view_day_outlined : Icons.menu_book_outlined,
              color: theme.textColor,
              size: 22,
            ),
            onPressed: onTogglePageMode,
          ),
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
}

/// TXT 阅读器底部进度与护眼主题控制面板
class TxtReaderBottomPanel extends StatelessWidget {
  final ReaderThemeConfig theme;
  final ReaderThemeMode themeMode;
  final int currentChapterIndex;
  final int totalChapters;
  final double fontSize;
  final ValueChanged<int> onJumpChapter;
  final VoidCallback? onDecreaseFont;
  final VoidCallback? onIncreaseFont;
  final ValueChanged<ReaderThemeMode> onThemeChanged;

  const TxtReaderBottomPanel({
    super.key,
    required this.theme,
    required this.themeMode,
    required this.currentChapterIndex,
    required this.totalChapters,
    required this.fontSize,
    required this.onJumpChapter,
    required this.onDecreaseFont,
    required this.onIncreaseFont,
    required this.onThemeChanged,
  });

  @override
  Widget build(BuildContext context) {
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
          Row(
            children: [
              Text(
                '第 ${currentChapterIndex + 1} 章',
                style: TextStyle(fontSize: 13, color: theme.textColor.withOpacity(0.8)),
              ),
              Expanded(
                child: Slider(
                  value: currentChapterIndex.toDouble(),
                  min: 0,
                  max: (totalChapters <= 1 ? 1 : totalChapters - 1).toDouble(),
                  divisions: totalChapters > 1 ? totalChapters - 1 : 1,
                  activeColor: theme.textColor,
                  inactiveColor: theme.textColor.withOpacity(0.2),
                  onChanged: (val) => onJumpChapter(val.toInt()),
                ),
              ),
              Text(
                '共 $totalChapters 章',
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
                    onPressed: onDecreaseFont,
                  ),
                  Text('${fontSize.toInt()}', style: TextStyle(fontWeight: FontWeight.bold, color: theme.textColor)),
                  IconButton(
                    icon: Icon(Icons.text_increase_rounded, color: theme.textColor, size: 20),
                    onPressed: onIncreaseFont,
                  ),
                ],
              ),
              Row(
                children: ReaderThemeMode.values.map((mode) {
                  final cfg = ReaderThemeConfig.fromMode(mode);
                  final isSelected = themeMode == mode;
                  return GestureDetector(
                    onTap: () => onThemeChanged(mode),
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
}

/// TXT 阅读器章节目录侧滑抽屉
class TxtReaderChapterDrawer extends StatelessWidget {
  final ReaderThemeConfig theme;
  final List<TxtChapter> chapters;
  final int currentChapterIndex;
  final ValueChanged<int> onSelectChapter;

  const TxtReaderChapterDrawer({
    super.key,
    required this.theme,
    required this.chapters,
    required this.currentChapterIndex,
    required this.onSelectChapter,
  });

  @override
  Widget build(BuildContext context) {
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
                    '目录 (共 ${chapters.length} 章)',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: theme.textColor),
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
                itemCount: chapters.length,
                itemBuilder: (ctx, index) {
                  final ch = chapters[index];
                  final isSelected = index == currentChapterIndex;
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
                      onSelectChapter(index);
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

/// TXT 阅读器单章正文排版块
class TxtChapterBody extends StatelessWidget {
  final ReaderThemeConfig theme;
  final TxtChapter chapter;
  final double fontSize;
  final double lineHeight;

  const TxtChapterBody({
    super.key,
    required this.theme,
    required this.chapter,
    required this.fontSize,
    required this.lineHeight,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          chapter.title,
          style: TextStyle(
            fontSize: fontSize + 6,
            fontWeight: FontWeight.bold,
            color: theme.textColor,
            height: 1.4,
          ),
        ),
        const SizedBox(height: 24),
        SelectableText(
          chapter.content,
          style: TextStyle(
            fontSize: fontSize,
            height: lineHeight,
            color: theme.textColor.withOpacity(0.92),
            letterSpacing: 0.5,
          ),
        ),
      ],
    );
  }
}
