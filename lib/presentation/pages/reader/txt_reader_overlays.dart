import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/reader/txt_content_processor.dart';
import '../../../core/reader/txt_tts_controller.dart';
import '../../../domain/models/reader_theme.dart';
import '../../components/tv_focusable_card.dart';
import '../../kernel/kernel_slot_bar.dart';
import 'reader_tv_helper.dart';

/// TXT 阅读器顶部控制栏
class TxtReaderTopBar extends StatelessWidget {
  final ReaderThemeConfig theme;
  final String bookTitle;
  final TxtChapter? currentChapter;
  final bool isPageFlipMode;
  final bool isTtsSpeaking;
  final FocusNode? backFocusNode;
  final VoidCallback onBack;
  final VoidCallback? onToggleTts;
  final VoidCallback onTogglePageMode;
  final VoidCallback onOpenDrawer;

  const TxtReaderTopBar({
    super.key,
    required this.theme,
    required this.bookTitle,
    required this.currentChapter,
    required this.isPageFlipMode,
    this.isTtsSpeaking = false,
    this.backFocusNode,
    required this.onBack,
    this.onToggleTts,
    required this.onTogglePageMode,
    required this.onOpenDrawer,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(top: MediaQuery.paddingOf(context).top + 6, left: 10, right: 12, bottom: 10),
      color: theme.barColor.withAlpha(245),
      child: Row(
        children: [
          ReaderTvIconButton(
            focusNode: backFocusNode,
            icon: Icons.arrow_back_ios_new_rounded,
            color: theme.textColor,
            size: 20,
            tooltip: '返回',
            onTap: onBack,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  bookTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.bold, color: theme.textColor),
                ),
                if (currentChapter != null)
                  Text(
                    currentChapter!.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 12, color: theme.textColor.withAlpha(175)),
                  ),
              ],
            ),
          ),
          if (onToggleTts != null)
            ReaderTvIconButton(
              tooltip: isTtsSpeaking ? '停止听书朗读' : '开始离线听书朗读',
              icon: isTtsSpeaking ? Icons.stop_circle_rounded : Icons.headphones_rounded,
              color: isTtsSpeaking ? Colors.redAccent : theme.textColor,
              size: 22,
              onTap: onToggleTts,
            ),
          KernelSlotBar(slotName: 'reader.toolbar', evalContext: const {'mediaType': 'novel'}, foregroundColor: theme.textColor),
          ReaderTvIconButton(
            tooltip: isPageFlipMode ? '切换为卷轴滚动' : '切换为左右翻页',
            icon: isPageFlipMode ? Icons.view_day_outlined : Icons.menu_book_outlined,
            color: theme.textColor,
            size: 22,
            onTap: onTogglePageMode,
          ),
          ReaderTvIconButton(
            tooltip: '章节目录与搜索',
            icon: Icons.list_alt_rounded,
            color: theme.textColor,
            size: 23,
            onTap: onOpenDrawer,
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
  final VoidCallback onPercentageJump;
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
    required this.onPercentageJump,
    required this.onDecreaseFont,
    required this.onIncreaseFont,
    required this.onThemeChanged,
  });

  @override
  Widget build(BuildContext context) {
    final pct = totalChapters <= 0 ? 0.0 : ((currentChapterIndex + 1) / totalChapters * 100);
    final maxVal = (totalChapters <= 1 ? 1 : totalChapters - 1).toDouble();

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
              Text('第 ${currentChapterIndex + 1} 章', style: TextStyle(fontSize: 12.5, color: theme.textColor.withAlpha(200))),
              Expanded(
                child: TvFocusable(
                  borderRadius: BorderRadius.circular(12),
                  scaleMultiplier: 1.02,
                  onCustomKeyEvent: (_, event) {
                    if (event is! KeyDownEvent) return KeyEventResult.ignored;
                    if (event.logicalKey == LogicalKeyboardKey.arrowLeft && currentChapterIndex > 0) {
                      onJumpChapter(currentChapterIndex - 1);
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight && currentChapterIndex + 1 < totalChapters) {
                      onJumpChapter(currentChapterIndex + 1);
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
                        value: currentChapterIndex.toDouble().clamp(0, maxVal),
                        min: 0,
                        max: maxVal,
                        activeColor: theme.textColor,
                        inactiveColor: theme.textColor.withAlpha(55),
                        onChanged: (val) => onJumpChapter(val.toInt()),
                      ),
                    ),
                  ),
                ),
              ),
              TvFocusable(
                borderRadius: BorderRadius.circular(8),
                scaleMultiplier: 1.06,
                onTap: onPercentageJump,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Text(
                    '${pct.toStringAsFixed(1)}%',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.bold,
                      color: theme.textColor,
                      decoration: TextDecoration.underline,
                    ),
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
                  ReaderTvIconButton(
                    icon: Icons.text_decrease_rounded,
                    color: theme.textColor,
                    size: 19,
                    tooltip: '减小字号',
                    onTap: onDecreaseFont,
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Text('${fontSize.toInt()}', style: TextStyle(fontWeight: FontWeight.bold, color: theme.textColor)),
                  ),
                  ReaderTvIconButton(
                    icon: Icons.text_increase_rounded,
                    color: theme.textColor,
                    size: 19,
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

/// TXT 离线听书底部迷你浮窗状态条
class TxtTtsMiniBar extends StatelessWidget {
  final ReaderThemeConfig theme;
  final TxtTtsController ttsController;
  final TxtChapter? chapter;

  const TxtTtsMiniBar({
    super.key,
    required this.theme,
    required this.ttsController,
    required this.chapter,
  });

  @override
  Widget build(BuildContext context) {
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
                '正在朗读 (${ttsController.progressLabel}): ${ttsController.currentSegment}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 12.5, color: theme.textColor),
              ),
            ),
            TvFocusable(
              borderRadius: BorderRadius.circular(10),
              scaleMultiplier: 1.05,
              onTap: () => ttsController.cycleRate(chapter),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text('${ttsController.speechRate}x', style: TextStyle(color: theme.textColor, fontWeight: FontWeight.bold)),
              ),
            ),
            ReaderTvIconButton(
              tooltip: '停止朗读',
              icon: Icons.stop_circle_outlined,
              color: Colors.redAccent,
              size: 20,
              onTap: () => ttsController.stop(),
            ),
          ],
        ),
      ),
    );
  }
}
