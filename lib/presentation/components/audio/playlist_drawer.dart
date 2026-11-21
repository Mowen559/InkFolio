import 'package:flutter/material.dart';
import '../../../core/player/audio_service.dart';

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
  bool _isGridView = false;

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
    final audio = widget.audio;
    final playlist = audio.playlist;
    final isAudiobook = audio.currentTrack?.isAudiobook ?? false;

    final displayList = isAudiobook && !audio.audiobookAscOrder
        ? playlist.reversed.toList()
        : playlist;

    return Container(
      height: MediaQuery.of(context).size.height * 0.65,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(
        children: [
          // 顶部拖拽把手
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

          // 头部控制栏
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
            child: Row(
              children: [
                // 循环模式切换
                InkWell(
                  onTap: () => setState(() => audio.cycleLoopMode()),
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _getLoopModeIcon(audio.loopMode),
                          size: 19,
                          color: theme.colorScheme.primary,
                        ),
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

                // 听书正/倒序切换
                if (isAudiobook)
                  IconButton(
                    icon: Icon(
                      Icons.swap_vert_rounded,
                      color: audio.audiobookAscOrder ? null : theme.colorScheme.primary,
                    ),
                    tooltip: audio.audiobookAscOrder ? '正序 (点击切换倒序)' : '倒序 (点击切换正序)',
                    onPressed: () {
                      setState(() {
                        audio.setAudiobookAscOrder(!audio.audiobookAscOrder);
                      });
                    },
                  ),

                // 听书网格/列表视图切换
                if (isAudiobook)
                  IconButton(
                    icon: Icon(_isGridView ? Icons.view_list_rounded : Icons.grid_view_rounded),
                    tooltip: _isGridView ? '切换为列表视图' : '切换为选集网格',
                    onPressed: () => setState(() => _isGridView = !_isGridView),
                  ),

                // 清空队列
                IconButton(
                  icon: const Icon(Icons.delete_outline_rounded, size: 21),
                  tooltip: '清空列表',
                  onPressed: () {
                    audio.clearQueue();
                    Navigator.of(context).pop();
                  },
                ),
              ],
            ),
          ),
          const Divider(height: 1),

          // 列表内容
          Expanded(
            child: playlist.isEmpty
                ? const Center(child: Text('播放列表为空'))
                : _isGridView && isAudiobook
                    ? _buildGridView(displayList, audio, theme)
                    : _buildListView(displayList, audio, theme),
          ),
        ],
      ),
    );
  }

  Widget _buildListView(List<AudioTrack> list, AudioService audio, ThemeData theme) {
    return ListView.builder(
      itemCount: list.length,
      itemBuilder: (context, index) {
        final track = list[index];
        final isPlaying = track.id == audio.currentTrack?.id;

        return ListTile(
          dense: true,
          leading: isPlaying
              ? Icon(Icons.equalizer_rounded, color: theme.colorScheme.primary, size: 20)
              : SizedBox(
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
          title: Text(
            track.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: isPlaying ? FontWeight.bold : FontWeight.normal,
              color: isPlaying ? theme.colorScheme.primary : null,
            ),
          ),
          subtitle: track.artist.isNotEmpty ? Text(track.artist, maxLines: 1) : null,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: const Icon(Icons.playlist_play_rounded, size: 22),
                tooltip: '下一首播放',
                onPressed: () => audio.playNext(track),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded, size: 18),
                tooltip: '从列表移除',
                onPressed: () => audio.removeFromQueue(track.id),
              ),
            ],
          ),
          onTap: () {
            audio.playTrack(track);
            Navigator.of(context).pop();
          },
        );
      },
    );
  }

  Widget _buildGridView(List<AudioTrack> list, AudioService audio, ThemeData theme) {
    return GridView.builder(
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

        return InkWell(
          onTap: () {
            audio.playTrack(track);
            Navigator.of(context).pop();
          },
          borderRadius: BorderRadius.circular(10),
          child: Container(
            decoration: BoxDecoration(
              color: isPlaying
                  ? theme.colorScheme.primaryContainer
                  : theme.colorScheme.surfaceContainerHighest.withOpacity(0.5),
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
                  fontWeight: isPlaying ? FontWeight.bold : FontWeight.normal,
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
