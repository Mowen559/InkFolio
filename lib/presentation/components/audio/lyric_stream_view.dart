import 'dart:async';
import 'package:flutter/material.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/player/models/lyric_line.dart';
import '../tv_focusable_card.dart';

/// 沉浸式平滑滚动高亮歌词流组件 (LyricStreamView)
class LyricStreamView extends StatefulWidget {
  final List<LyricLine> lyrics;
  final int currentIndex;
  final int offsetMs;
  final Duration? position;
  final String? lyricSource;
  final ValueChanged<LyricLine>? onSeekToLyric;
  final VoidCallback? onOpenLyricMatcher;

  const LyricStreamView({
    super.key,
    required this.lyrics,
    required this.currentIndex,
    this.offsetMs = 0,
    this.position,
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
    final isTv = DeviceProfile.isTv(context);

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
              TvFocusable(
                borderRadius: BorderRadius.circular(18),
                scaleMultiplier: isTv ? 1.06 : 1.03,
                onTap: widget.onOpenLyricMatcher,
                builder: (_, isFocused) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: isFocused ? theme.colorScheme.primary.withAlpha(32) : Colors.transparent,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: isFocused ? theme.colorScheme.primary : theme.dividerColor.withAlpha(140),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.manage_search_rounded, size: 17, color: theme.colorScheme.primary),
                      const SizedBox(width: 6),
                      const Text('搜索 / 导入歌词', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
                    ],
                  ),
                ),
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
                TvFocusable(
                  borderRadius: BorderRadius.circular(14),
                  scaleMultiplier: 1.05,
                  onTap: widget.onOpenLyricMatcher,
                  builder: (_, isFocused) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: isFocused
                          ? theme.colorScheme.primary.withAlpha(36)
                          : theme.colorScheme.surfaceContainerHighest.withAlpha(120),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.tune_rounded, size: 15, color: theme.colorScheme.primary),
                        const SizedBox(width: 5),
                        Text(
                          '${widget.lyricSource ?? '歌词已匹配'}${widget.offsetMs != 0 ? ' (${widget.offsetMs > 0 ? '+' : ''}${(widget.offsetMs / 1000).toStringAsFixed(1)}s)' : ''}',
                          style: const TextStyle(fontSize: 11.5),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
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

                return TvFocusable(
                  borderRadius: BorderRadius.circular(12),
                  scaleMultiplier: isTv ? 1.03 : 1.01,
                  showFocusBorder: isTv,
                  onTap: () => widget.onSeekToLyric?.call(line),
                  builder: (_, isFocused) => Container(
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: isFocused ? theme.colorScheme.primary.withAlpha(24) : Colors.transparent,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: AnimatedDefaultTextStyle(
                      duration: const Duration(milliseconds: 250),
                      curve: Curves.easeInOut,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: isHighlight ? 18 : 14.5,
                        fontWeight: isHighlight || isFocused ? FontWeight.bold : FontWeight.normal,
                        color: isHighlight
                            ? theme.colorScheme.primary
                            : (isFocused
                                ? theme.colorScheme.onSurface
                                : theme.colorScheme.onSurface.withOpacity(0.45)),
                        height: 1.4,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (isHighlight && line.words.isNotEmpty && widget.position != null)
                            Text.rich(
                              TextSpan(
                                children: line.words.map((w) {
                                  final effectiveMs = widget.position!.inMilliseconds + widget.offsetMs;
                                  final absStart = line.timeMs + w.startMs;
                                  final sung = effectiveMs >= absStart;
                                  return TextSpan(
                                    text: w.text,
                                    style: TextStyle(
                                      color: sung
                                          ? theme.colorScheme.primary
                                          : theme.colorScheme.primary.withAlpha(110),
                                    ),
                                  );
                                }).toList(),
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                            )
                          else
                            Text(
                              line.text,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          if (line.extendedLyrics.isNotEmpty)
                            Text(
                              line.extendedLyrics.first,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: isHighlight ? 12.5 : 11.5,
                                fontWeight: FontWeight.normal,
                                color: (isHighlight
                                        ? theme.colorScheme.primary
                                        : theme.colorScheme.onSurface)
                                    .withAlpha(155),
                              ),
                            ),
                        ],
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
