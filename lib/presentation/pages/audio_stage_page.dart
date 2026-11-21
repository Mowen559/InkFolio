import 'package:flutter/material.dart';
import '../../core/audio/audio_service.dart';
import '../../core/player/models/audio_metadata_cleaner.dart';
import '../components/audio/vinyl_turntable.dart';
import '../components/audio/lyric_stream_view.dart';
import '../components/audio/playlist_drawer.dart';
import '../components/audio/sleep_timer_dialog.dart';

enum AudioStageMode { record, lyric, split }

/// 沉浸式全屏黑胶唱机有声听书大舞台 (AudioStagePage)
class AudioStagePage extends StatefulWidget {
  const AudioStagePage({super.key});

  @override
  State<AudioStagePage> createState() => _AudioStagePageState();
}

class _AudioStagePageState extends State<AudioStagePage> {
  AudioStageMode _stageMode = AudioStageMode.record;
  bool _isSeeking = false;
  double _seekingSeconds = 0;

  @override
  void initState() {
    super.initState();
    GlobalAudioService.instance.isStageOpen = true;
    GlobalAudioService.instance.addListener(_onAudioUpdate);
  }

  @override
  void dispose() {
    GlobalAudioService.instance.isStageOpen = false;
    GlobalAudioService.instance.removeListener(_onAudioUpdate);
    super.dispose();
  }

  void _onAudioUpdate() {
    if (mounted) setState(() {});
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) return '${d.inHours}:$m:$s';
    return '$m:$s';
  }

  void _showPlaybackRateModal(BuildContext context, AudioService audio) {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('播放倍速', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: AudioService.supportedPlaybackRates.map((rate) {
                    final isSel = (audio.playbackRate - rate).abs() < 0.01;
                    return ChoiceChip(
                      label: Text('${rate}x'),
                      selected: isSel,
                      onSelected: (_) {
                        audio.setPlaybackRate(rate);
                        Navigator.of(context).pop();
                      },
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final audio = GlobalAudioService.instance;
    final track = audio.currentTrack;

    if (track == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: Text('当前暂无正在播放的音频')),
      );
    }

    final theme = Theme.of(context);
    final size = MediaQuery.of(context).size;
    final isWide = size.width >= 720;
    final activeMode = isWide ? AudioStageMode.split : _stageMode;

    final cleanTrackTitle = AudioMetadataCleaner.cleanTitle(
      track.title,
      fallbackTitle: track.artist != '未知歌手' ? track.artist : track.ruleTitle,
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(cleanTrackTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (!isWide)
            IconButton(
              icon: Icon(
                activeMode == AudioStageMode.record
                    ? Icons.lyrics_rounded
                    : Icons.album_rounded,
              ),
              tooltip: activeMode == AudioStageMode.record ? '查看歌词' : '查看唱盘',
              onPressed: () {
                setState(() {
                  _stageMode = activeMode == AudioStageMode.record
                      ? AudioStageMode.lyric
                      : AudioStageMode.record;
                });
              },
            ),
          TextButton(
            onPressed: () => _showPlaybackRateModal(context, audio),
            child: Text(
              '${audio.playbackRate}x',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: theme.colorScheme.primary,
              ),
            ),
          ),
          IconButton(
            icon: Icon(
              audio.sleepTimerMinutes > 0 || audio.stopAfterCurrent
                  ? Icons.timer_rounded
                  : Icons.timer_outlined,
              color: (audio.sleepTimerMinutes > 0 || audio.stopAfterCurrent)
                  ? Colors.amber
                  : null,
            ),
            tooltip: '定时停止',
            onPressed: () => SleepTimerDialog.show(context, audio),
          ),
          IconButton(
            icon: const Icon(Icons.queue_music_rounded),
            tooltip: '播放队列',
            onPressed: () => PlaylistDrawer.show(context, audio),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: SafeArea(
        child: isWide
            ? _buildWideSplitLayout(audio, track, theme)
            : _buildCompactLayout(activeMode, audio, track, theme),
      ),
    );
  }

  /// 宽屏双拼布局：左侧唱机与控制，右侧沉浸歌词流
  Widget _buildWideSplitLayout(
    AudioService audio,
    AudioTrack track,
    ThemeData theme,
  ) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 左半边：唱盘 + 歌曲信息 + 进度与控制 (防溢出保护)
        Expanded(
          flex: 5,
          child: ClipRect(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
              child: Column(
                children: [
                  Expanded(
                    child: Center(
                      child: VinylTurntable(
                        isPlaying: audio.isPlaying,
                        coverUrl: track.coverUrl,
                        size: 260,
                      ),
                    ),
                  ),
                  _buildTrackInfo(track, audio, theme),
                  const SizedBox(height: 8),
                  _buildProgressBar(audio, theme),
                  const SizedBox(height: 4),
                  _buildControlButtons(audio, theme),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
        ),

        const VerticalDivider(width: 1, thickness: 1),

        // 右半边：沉浸歌词流 (防溢出保护)
        Expanded(
          flex: 6,
          child: ClipRect(
            child: LyricStreamView(
              lyrics: audio.parsedLyrics,
              currentIndex: audio.currentLyricIndex,
              offsetMs: audio.lyricOffsetMs,
              onSeekToLyric: audio.seekToLyric,
              onAdjustOffset: audio.adjustLyricOffset,
              onResetOffset: audio.resetLyricOffset,
            ),
          ),
        ),
      ],
    );
  }

  /// 窄屏单列布局：唱盘/歌词一键切换
  Widget _buildCompactLayout(
    AudioStageMode mode,
    AudioService audio,
    AudioTrack track,
    ThemeData theme,
  ) {
    return Column(
      children: [
        Expanded(
          child: mode == AudioStageMode.lyric
              ? LyricStreamView(
                  lyrics: audio.parsedLyrics,
                  currentIndex: audio.currentLyricIndex,
                  offsetMs: audio.lyricOffsetMs,
                  onSeekToLyric: audio.seekToLyric,
                  onAdjustOffset: audio.adjustLyricOffset,
                  onResetOffset: audio.resetLyricOffset,
                )
              : Center(
                  child: VinylTurntable(
                    isPlaying: audio.isPlaying,
                    coverUrl: track.coverUrl,
                    size: 250,
                  ),
                ),
        ),
        _buildTrackInfo(track, audio, theme),
        const SizedBox(height: 8),
        _buildProgressBar(audio, theme),
        const SizedBox(height: 4),
        _buildControlButtons(audio, theme),
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _buildTrackInfo(AudioTrack track, AudioService audio, ThemeData theme) {
    final cleanTitle = AudioMetadataCleaner.cleanTitle(
      track.title,
      fallbackTitle: track.artist != '未知歌手' ? track.artist : track.ruleTitle,
    );
    final cleanArtist = AudioMetadataCleaner.cleanArtist(
      track.artist,
      fallbackArtist: track.ruleTitle ?? '未知歌手',
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            cleanTitle,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 3),
          Text(
            cleanArtist,
            style: TextStyle(fontSize: 13, color: theme.hintColor),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (audio.currentLyricLine.isNotEmpty) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withOpacity(0.08),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                AudioMetadataCleaner.cleanTitle(audio.currentLyricLine),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: theme.colorScheme.primary,
                ),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildProgressBar(AudioService audio, ThemeData theme) {
    final currentSec = _isSeeking
        ? _seekingSeconds
        : audio.position.inSeconds.toDouble();
    final totalSec = audio.duration.inSeconds > 0
        ? audio.duration.inSeconds.toDouble()
        : 1.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3.5,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            ),
            child: Slider(
              value: currentSec.clamp(0.0, totalSec),
              max: totalSec,
              onChangeStart: (val) {
                setState(() {
                  _isSeeking = true;
                  _seekingSeconds = val;
                });
              },
              onChanged: (val) {
                setState(() => _seekingSeconds = val);
              },
              onChangeEnd: (val) {
                audio.seek(Duration(seconds: val.toInt()));
                setState(() => _isSeeking = false);
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  _formatDuration(Duration(seconds: currentSec.toInt())),
                  style: TextStyle(fontSize: 12, color: theme.hintColor),
                ),
                Text(
                  _formatDuration(audio.duration),
                  style: TextStyle(fontSize: 12, color: theme.hintColor),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildControlButtons(AudioService audio, ThemeData theme) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          IconButton(
            icon: const Icon(Icons.replay_10_rounded, size: 26),
            tooltip: '快退 10 秒',
            onPressed: () => audio.seek(audio.position - const Duration(seconds: 10)),
          ),
          IconButton(
            icon: const Icon(Icons.skip_previous_rounded, size: 34),
            onPressed: () => audio.previous(),
          ),
          Container(
            width: 58,
            height: 58,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: theme.colorScheme.primary,
              boxShadow: [
                BoxShadow(
                  color: theme.colorScheme.primary.withOpacity(0.3),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: IconButton(
              icon: Icon(
                audio.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                size: 34,
                color: theme.colorScheme.onPrimary,
              ),
              onPressed: () => audio.togglePlay(),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.skip_next_rounded, size: 34),
            onPressed: () => audio.next(),
          ),
          IconButton(
            icon: const Icon(Icons.forward_10_rounded, size: 26),
            tooltip: '快进 10 秒',
            onPressed: () => audio.seek(audio.position + const Duration(seconds: 10)),
          ),
        ],
      ),
    );
  }
}
