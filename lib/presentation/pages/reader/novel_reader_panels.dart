import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/device_profile.dart';
import '../../../domain/models/reader_theme.dart';
import '../../components/tv_focusable_card.dart';
import 'reader_tv_helper.dart';

/// 小说阅读器底部控制与排版浮层面板 (NovelReaderBottomPanel)
class NovelReaderBottomPanel extends StatelessWidget {
  final ReaderThemeConfig theme;
  final ReaderThemeMode themeMode;
  final List<Map<String, dynamic>> chapters;
  final int currentIndex;
  final double fontSize;
  final ValueChanged<int> onJumpChapter;
  final VoidCallback? onDecreaseFont;
  final VoidCallback? onIncreaseFont;
  final ValueChanged<ReaderThemeMode> onThemeChanged;
  final FocusNode? sliderFocusNode;
  final FocusNode? decreaseFontFocusNode;

  const NovelReaderBottomPanel({
    super.key,
    required this.theme,
    required this.themeMode,
    required this.chapters,
    required this.currentIndex,
    required this.fontSize,
    required this.onJumpChapter,
    required this.onDecreaseFont,
    required this.onIncreaseFont,
    required this.onThemeChanged,
    this.sliderFocusNode,
    this.decreaseFontFocusNode,
  });

  @override
  Widget build(BuildContext context) {
    final total = chapters.length;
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
          if (chapters.isNotEmpty)
            Row(
              children: [
                Text(
                  '第 ${currentIndex + 1} 章',
                  style: TextStyle(fontSize: 13, color: theme.textColor.withOpacity(0.8)),
                ),
                Expanded(
                  child: TvFocusable(
                    focusNode: sliderFocusNode,
                    borderRadius: BorderRadius.circular(12),
                    scaleMultiplier: 1.02,
                    onCustomKeyEvent: (_, event) {
                      if (event is! KeyDownEvent) return KeyEventResult.ignored;
                      if (event.logicalKey == LogicalKeyboardKey.arrowLeft && currentIndex > 0) {
                        onJumpChapter(currentIndex - 1);
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowRight && currentIndex + 1 < total) {
                        onJumpChapter(currentIndex + 1);
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    builder: (_, isFocused) => Container(
                      decoration: BoxDecoration(
                        color: isFocused ? theme.textColor.withAlpha(20) : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: ExcludeFocus(
                        child: Slider(
                          value: currentIndex.toDouble().clamp(0, (total > 1 ? total - 1 : 1).toDouble()),
                          min: 0,
                          max: (total > 1 ? total - 1 : 1).toDouble(),
                          divisions: total > 1 ? total - 1 : 1,
                          activeColor: theme.textColor,
                          inactiveColor: theme.textColor.withOpacity(0.2),
                          onChanged: (val) => onJumpChapter(val.toInt()),
                        ),
                      ),
                    ),
                  ),
                ),
                Text(
                  '共 $total 章',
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
                  ReaderTvIconButton(
                    focusNode: decreaseFontFocusNode,
                    icon: Icons.text_decrease_rounded,
                    color: theme.textColor,
                    size: 20,
                    tooltip: '减小字号',
                    onTap: onDecreaseFont,
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text(
                      '${fontSize.toInt()}',
                      style: TextStyle(fontWeight: FontWeight.bold, color: theme.textColor),
                    ),
                  ),
                  ReaderTvIconButton(
                    icon: Icons.text_increase_rounded,
                    color: theme.textColor,
                    size: 20,
                    tooltip: '增大字号',
                    onTap: onIncreaseFont,
                  ),
                ],
              ),
              ReaderTvThemeSwatches(
                currentMode: themeMode,
                inkColor: theme.textColor,
                onChanged: onThemeChanged,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 小说阅读器目录侧滑抽屉 (NovelChapterDrawer)
class NovelChapterDrawer extends StatelessWidget {
  final ReaderThemeConfig theme;
  final List<Map<String, dynamic>> chapters;
  final int currentIndex;
  final ValueChanged<int> onSelectChapter;

  const NovelChapterDrawer({
    super.key,
    required this.theme,
    required this.chapters,
    required this.currentIndex,
    required this.onSelectChapter,
  });

  @override
  Widget build(BuildContext context) {
    final isTv = DeviceProfile.isTv(context);

    return Drawer(
      backgroundColor: theme.background,
      child: Focus(
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              (event.logicalKey == LogicalKeyboardKey.escape ||
                  event.logicalKey == LogicalKeyboardKey.goBack)) {
            Navigator.of(context).pop();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 16, 12, 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '目录 (共 ${chapters.length} 章)',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: theme.textColor),
                    ),
                    ReaderTvIconButton(
                      icon: Icons.close_rounded,
                      color: theme.textColor,
                      tooltip: '关闭目录',
                      onTap: () => Navigator.of(context).pop(),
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
                    return ReaderTvChapterListTile(
                      title: ch['title']?.toString() ?? '第${index + 1}章',
                      isSelected: index == currentIndex,
                      theme: theme,
                      autoFocus: isTv && index == currentIndex,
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
      ),
    );
  }
}
