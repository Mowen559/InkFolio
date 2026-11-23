import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/player/models/lyric_line.dart';

/// 沉浸式平滑滚动高亮歌词流组件 (LyricStreamView)
class LyricStreamView extends StatefulWidget {
  final List<LyricLine> lyrics;
  final int currentIndex;
  final int offsetMs;
  final ValueChanged<LyricLine>? onSeekToLyric;

  const LyricStreamView({
    super.key,
    required this.lyrics,
    required this.currentIndex,
    this.offsetMs = 0,
    this.onSeekToLyric,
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
          ],
        ),
      );
    }

    return Column(
      children: [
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
