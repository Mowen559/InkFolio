import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/player/models/lyric_line.dart';

/// 沉浸式平滑滚动高亮歌词流组件 (LyricStreamView)
class LyricStreamView extends StatefulWidget {
  final List<LyricLine> lyrics;
  final int currentIndex;
  final int offsetMs;
  final String? lyricSource;
  final ValueChanged<LyricLine>? onSeekToLyric;
  final VoidCallback? onOpenLyricMatcher;

  const LyricStreamView({
    super.key,
    required this.lyrics,
    required this.currentIndex,
    this.offsetMs = 0,
    this.lyricSource,
    this.onSeekToLyric,
    this.onOpenLyricMatcher,
  });

  @override
  State<LyricStreamView> createState() => _LyricStreamViewState();
}

class _LyricStreamViewState extends State<LyricStreamView> {
  final ScrollController _scrollController = ScrollController();
  bool _isUserScrolling = false;
  Timer? _resumeAutoScrollTimer;
  static const double _itemHeight = 56.0;

  @override
  void didUpdateWidget(LyricStreamView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.currentIndex != oldWidget.currentIndex && !_isUserScrolling) {
      _scrollToCurrentIndex();
    }
  }

  @override
  void dispose() {
    _resumeAutoScrollTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  void _scrollToCurrentIndex() {
    if (!mounted || widget.lyrics.isEmpty || widget.currentIndex < 0) return;
    if (!_scrollController.hasClients) return;

    final targetOffset = (widget.currentIndex * _itemHeight) - 160.0;
    final clampedOffset = targetOffset.clamp(
      0.0,
      _scrollController.position.maxScrollExtent,
    );

    _scrollController.animateTo(
      clampedOffset,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  void _onUserScrollStart() {
    _isUserScrolling = true;
    _resumeAutoScrollTimer?.cancel();
    _resumeAutoScrollTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _isUserScrolling = false);
        _scrollToCurrentIndex();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    if (widget.lyrics.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.lyrics_outlined,
              size: 48,
              color: theme.hintColor.withOpacity(0.4),
            ),
            const SizedBox(height: 12),
            Text(
              '暂无滚动歌词 · 倾听旋律',
              style: TextStyle(
                fontSize: 15,
                color: theme.hintColor.withOpacity(0.6),
                letterSpacing: 1.2,
              ),
            ),
            if (widget.onOpenLyricMatcher != null) ...[
              const SizedBox(height: 14),
              OutlinedButton.icon(
                onPressed: widget.onOpenLyricMatcher,
                icon: const Icon(Icons.manage_search_rounded, size: 17),
                label: const Text('搜索 / 导入歌词'),
              ),
            ],
          ],
        ),
      );
    }

    return Column(
      children: [
        if (widget.onOpenLyricMatcher != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                ActionChip(
                  visualDensity: VisualDensity.compact,
                  avatar: Icon(Icons.tune_rounded, size: 15, color: theme.colorScheme.primary),
                  label: Text(
                    '${widget.lyricSource ?? '歌词已匹配'}${widget.offsetMs != 0 ? ' (${widget.offsetMs > 0 ? '+' : ''}${(widget.offsetMs / 1000).toStringAsFixed(1)}s)' : ''}',
                    style: const TextStyle(fontSize: 11.5),
                  ),
                  onPressed: widget.onOpenLyricMatcher,
                ),
              ],
            ),
          ),
        // 歌词流视图
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification is ScrollStartNotification &&
                  notification.dragDetails != null) {
                _onUserScrollStart();
              }
              return false;
            },
            child: ListView.builder(
              controller: _scrollController,
              padding: const EdgeInsets.symmetric(vertical: 180, horizontal: 20),
              itemCount: widget.lyrics.length,
              itemExtent: _itemHeight,
              itemBuilder: (context, index) {
                final line = widget.lyrics[index];
                final isHighlight = index == widget.currentIndex;

                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onSeekToLyric?.call(line),
                  child: Center(
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeInOut,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: isHighlight ? 18 : 14.5,
                        fontWeight: isHighlight ? FontWeight.bold : FontWeight.normal,
                        color: isHighlight
                            ? theme.colorScheme.primary
                            : theme.colorScheme.onSurface.withOpacity(0.45),
                        height: 1.4,
                      ),
                      child: Text(
                        line.text,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}
