import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/player/audio_service.dart';
import '../tv_focusable_card.dart';
import 'audiobook_chapter_drawer_bar.dart';

/// 播放队列与听书选集底部抽屉 (PlaylistDrawer)
class PlaylistDrawer extends StatefulWidget {
  final AudioService audio;

  const PlaylistDrawer({super.key, required this.audio});

  static Future<void> show(BuildContext context, AudioService audio) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => PlaylistDrawer(audio: audio),
    );
  }

  @override
  State<PlaylistDrawer> createState() => _PlaylistDrawerState();
}

class _PlaylistDrawerState extends State<PlaylistDrawer> {
  static const double _listItemExtent = 64.0;
  bool _isGridView = false;
  int _selectedRangeIndex = 0;
  final ScrollController _listScrollController = ScrollController();
  final ScrollController _gridScrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    final audio = widget.audio;
    final isAudiobook = audio.currentTrack?.effectiveIsAudiobook ?? false;
    final displayList = isAudiobook && !audio.audiobookAscOrder ? audio.playlist.reversed.toList() : audio.playlist;
    final curIdx = displayList.indexWhere((t) => t.id == audio.currentTrack?.id);
    if (isAudiobook && displayList.length > AudiobookChapterRangeBar.pageSize && curIdx >= 0) {
      _selectedRangeIndex = curIdx ~/ AudiobookChapterRangeBar.pageSize;
    } else {
      _selectedRangeIndex = -1;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent(animate: false));
  }

  @override
  void dispose() {
    _listScrollController.dispose();
    _gridScrollController.dispose();
    super.dispose();
  }

  void _scrollToCurrent({bool animate = true}) {
    if (!mounted) return;
    final audio = widget.audio;
    final playlist = audio.playlist;
    final isAudiobook = audio.currentTrack?.effectiveIsAudiobook ?? false;
    final displayList = isAudiobook && !audio.audiobookAscOrder
        ? playlist.reversed.toList()
        : playlist;
    final curInFull = displayList.indexWhere((t) => t.id == audio.currentTrack?.id);
    if (isAudiobook && displayList.length > AudiobookChapterRangeBar.pageSize && curInFull >= 0 && _selectedRangeIndex >= 0) {
      final targetBucket = curInFull ~/ AudiobookChapterRangeBar.pageSize;
      if (_selectedRangeIndex != targetBucket) {
        setState(() => _selectedRangeIndex = targetBucket);
      }
    }
    final sliced = isAudiobook ? AudiobookChapterRangeBar.sliceList(displayList, _selectedRangeIndex) : displayList;
    final currentIdx = sliced.indexWhere((t) => t.id == audio.currentTrack?.id);
    if (currentIdx < 0) return;

    final controller = (_isGridView && isAudiobook)
        ? _gridScrollController
        : _listScrollController;
    if (!controller.hasClients) return;

    final pos = controller.position;
    final double targetOffset;
    if (_isGridView && isAudiobook) {
      const cols = 5;
      const spacing = 10.0;
      const padding = 14.0;
      final viewportW = MediaQuery.of(context).size.width;
      final tileW = ((viewportW - padding * 2 - spacing * (cols - 1)) / cols).clamp(40.0, 220.0);
      final rowExtent = (tileW / 1.4) + spacing;
      final rowIdx = currentIdx ~/ cols;
      targetOffset = (rowIdx * rowExtent - pos.viewportDimension * 0.35).clamp(0.0, pos.maxScrollExtent);
    } else {
      targetOffset = (currentIdx * _listItemExtent - pos.viewportDimension * 0.35).clamp(0.0, pos.maxScrollExtent);
    }

    if (animate) {
      controller.animateTo(targetOffset, duration: const Duration(milliseconds: 260), curve: Curves.easeOutCubic);
    } else {
      controller.jumpTo(targetOffset);
    }
  }

  String _getLoopModeLabel(AudioLoopMode mode) {
    switch (mode) {
      case AudioLoopMode.sequence:
        return '顺序播放';
      case AudioLoopMode.listLoop:
        return '列表循环';
      case AudioLoopMode.singleLoop:
        return '单曲循环';
      case AudioLoopMode.shuffle:
        return '随机播放';
    }
  }

  IconData _getLoopModeIcon(AudioLoopMode mode) {
    switch (mode) {
      case AudioLoopMode.sequence:
        return Icons.repeat_one_outlined;
      case AudioLoopMode.listLoop:
        return Icons.repeat_rounded;
      case AudioLoopMode.singleLoop:
        return Icons.repeat_one_rounded;
      case AudioLoopMode.shuffle:
        return Icons.shuffle_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);
    final audio = widget.audio;
    final playlist = audio.playlist;
    final isAudiobook = audio.currentTrack?.effectiveIsAudiobook ?? false;

    final displayList = isAudiobook && !audio.audiobookAscOrder
        ? playlist.reversed.toList()
        : playlist;
    final visibleList = isAudiobook
        ? AudiobookChapterRangeBar.sliceList(displayList, _selectedRangeIndex)
        : displayList;

    return Focus(
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.escape ||
                event.logicalKey == LogicalKeyboardKey.goBack)) {
          Navigator.of(context).pop();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Container(
        height: MediaQuery.of(context).size.height * 0.65,
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10, bottom: 6),
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: theme.dividerColor.withOpacity(0.4),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
              child: Row(
                children: [
                  TvFocusable(
                    autoFocus: isTv && playlist.isEmpty,
                    borderRadius: BorderRadius.circular(12),
                    scaleMultiplier: 1.05,
                    onTap: () => setState(() => audio.cycleLoopMode()),
                    builder: (_, isFocused) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: isFocused ? theme.colorScheme.primary.withAlpha(28) : Colors.transparent,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(_getLoopModeIcon(audio.loopMode), size: 19, color: theme.colorScheme.primary),
                          const SizedBox(width: 6),
                          Text(
                            '${_getLoopModeLabel(audio.loopMode)} (${playlist.length})',
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (playlist.isNotEmpty && audio.currentTrack != null)
                    _headerIconBtn(
                      icon: Icons.my_location_rounded,
                      tooltip: '定位当前章节',
                      onTap: () => _scrollToCurrent(animate: true),
                    ),
                  if (isAudiobook) ...[
                    _headerIconBtn(
                      icon: Icons.swap_vert_rounded,
                      color: audio.audiobookAscOrder ? null : theme.colorScheme.primary,
                      tooltip: audio.audiobookAscOrder ? '正序 (点击切换倒序)' : '倒序 (点击切换正序)',
                      onTap: () {
                        setState(() => audio.setAudiobookAscOrder(!audio.audiobookAscOrder));
                        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent(animate: false));
                      },
                    ),
                    _headerIconBtn(
                      icon: _isGridView ? Icons.view_list_rounded : Icons.grid_view_rounded,
                      tooltip: _isGridView ? '切换为列表视图' : '切换为选集网格',
                      onTap: () {
                        setState(() => _isGridView = !_isGridView);
                        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrent(animate: false));
                      },
                    ),
                  ],
                  _headerIconBtn(
                    icon: Icons.delete_outline_rounded,
                    tooltip: '清空列表',
                    onTap: () {
                      audio.clearQueue();
                      Navigator.of(context).pop();
                    },
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            if (isAudiobook && displayList.length > AudiobookChapterRangeBar.pageSize)
              AudiobookChapterRangeBar(
                totalCount: displayList.length,
                selectedRangeIndex: _selectedRangeIndex,
                onSelectRange: (next) => setState(() => _selectedRangeIndex = next),
              ),
            Expanded(
              child: playlist.isEmpty
                  ? const Center(child: Text('播放列表为空'))
                  : _isGridView && isAudiobook
                      ? _buildGridView(visibleList, audio, theme, isTv)
                      : _buildListView(visibleList, audio, theme, isTv),
            ),
          ],
        ),
      ),
    );
  }

  Widget _headerIconBtn({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    Color? color,
  }) {
    return Tooltip(
      message: tooltip,
      child: TvFocusable(
        borderRadius: BorderRadius.circular(14),
        scaleMultiplier: 1.1,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(icon, size: 21, color: color),
        ),
      ),
    );
  }

  Widget _buildListView(
    List<AudioTrack> list,
    AudioService audio,
    ThemeData theme,
    bool isTv,
  ) {
    final currentIdx = list.indexWhere((t) => t.id == audio.currentTrack?.id);
    final initialIdx = currentIdx >= 0 ? currentIdx : 0;

    return ListView.builder(
      controller: _listScrollController,
      itemExtent: _listItemExtent,
      itemCount: list.length,
      itemBuilder: (context, index) {
        final track = list[index];
        final isPlaying = track.id == audio.currentTrack?.id;

        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
          child: Row(
            children: [
              Expanded(
                child: TvFocusable(
                  autoFocus: isTv && index == initialIdx,
                  borderRadius: BorderRadius.circular(12),
                  scaleMultiplier: 1.015,
                  onTap: () {
                    audio.playTrack(track);
                    Navigator.of(context).pop();
                  },
                  onLongPress: () => audio.playNext(track),
                  builder: (_, isFocused) => Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: isFocused
                          ? theme.colorScheme.primaryContainer.withAlpha(130)
                          : (isPlaying ? theme.colorScheme.primary.withAlpha(22) : Colors.transparent),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        if (isPlaying)
                          Icon(Icons.equalizer_rounded, color: theme.colorScheme.primary, size: 20)
                        else
                          SizedBox(
                            width: 24,
                            child: Text(
                              '${index + 1}',
                              style: TextStyle(
                                fontSize: 13,
                                color: theme.hintColor.withOpacity(0.6),
                                fontFamily: 'monospace',
                              ),
                            ),
                          ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                track.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: isPlaying || isFocused ? FontWeight.bold : FontWeight.normal,
                                  color: isPlaying ? theme.colorScheme.primary : null,
                                ),
                              ),
                              if (track.artist.isNotEmpty)
                                Text(
                                  track.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 12, color: theme.hintColor),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              TvFocusable(
                borderRadius: BorderRadius.circular(14),
                scaleMultiplier: 1.1,
                onTap: () => audio.playNext(track),
                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(Icons.playlist_play_rounded, size: 21),
                ),
              ),
              TvFocusable(
                borderRadius: BorderRadius.circular(14),
                scaleMultiplier: 1.1,
                onTap: () => audio.removeFromQueue(track.id),
                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(Icons.close_rounded, size: 18),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildGridView(
    List<AudioTrack> list,
    AudioService audio,
    ThemeData theme,
    bool isTv,
  ) {
    final currentIdx = list.indexWhere((t) => t.id == audio.currentTrack?.id);
    final initialIdx = currentIdx >= 0 ? currentIdx : 0;

    return GridView.builder(
      controller: _gridScrollController,
      padding: const EdgeInsets.all(14),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 5,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: 1.4,
      ),
      itemCount: list.length,
      itemBuilder: (context, index) {
        final track = list[index];
        final isPlaying = track.id == audio.currentTrack?.id;
        final chNum = track.chapterIndex != null ? '${track.chapterIndex! + 1}' : '${index + 1}';

        return TvFocusable(
          autoFocus: isTv && index == initialIdx,
          borderRadius: BorderRadius.circular(10),
          scaleMultiplier: 1.06,
          onTap: () {
            audio.playTrack(track);
            Navigator.of(context).pop();
          },
          builder: (_, isFocused) => Container(
            decoration: BoxDecoration(
              color: isPlaying
                  ? theme.colorScheme.primaryContainer
                  : (isFocused
                      ? theme.colorScheme.primary.withAlpha(40)
                      : theme.colorScheme.surfaceContainerHighest.withOpacity(0.5)),
              borderRadius: BorderRadius.circular(10),
              border: isPlaying
                  ? Border.all(color: theme.colorScheme.primary, width: 1.5)
                  : null,
            ),
            child: Center(
              child: Text(
                chNum,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: isPlaying || isFocused ? FontWeight.bold : FontWeight.normal,
                  color: isPlaying ? theme.colorScheme.primary : null,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
