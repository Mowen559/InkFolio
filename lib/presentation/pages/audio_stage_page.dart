import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/audio/audio_service.dart';
import '../../core/device/device_profile.dart';
import '../../core/player/models/audio_metadata_cleaner.dart';
import '../components/audio/vinyl_turntable.dart';
import '../components/audio/lyric_match_sheet.dart';
import '../components/audio/lyric_stream_view.dart';
import '../components/audio/playlist_drawer.dart';
import '../components/audio/sleep_timer_dialog.dart';
import '../components/tv_focusable_card.dart';
import 'reader/reader_offline_actions.dart';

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
      return PopScope(
        canPop: true,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) {
            GlobalAudioService.instance.isStageOpen = false;
          }
        },
        child: Scaffold(
          appBar: AppBar(),
          body: const Center(child: Text('当前暂无正在播放的音频')),
        ),
      );
    }

    final theme = Theme.of(context);
    final size = MediaQuery.of(context).size;
    final isWide = size.width >= 720;
    final activeMode = isWide ? AudioStageMode.split : _stageMode;

    final isTv = DeviceProfile.isTv(context);
    final isDark = theme.brightness == Brightness.dark;

    final cleanTrackTitle = AudioMetadataCleaner.cleanTitle(
      track.title,
      fallbackTitle: track.artist != '未知歌手' ? track.artist : track.ruleTitle,
    );

    return PopScope(
      canPop: true,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          GlobalAudioService.instance.isStageOpen = false;
        }
      },
      child: Focus(
      autofocus: false,
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;

        // 1. 遥控器确定/播放暂停键 (MediaPlayPause / MediaPlay / MediaPause / Space)
        if (key == LogicalKeyboardKey.mediaPlayPause || key == LogicalKeyboardKey.space) {
          audio.togglePlay();
          return KeyEventResult.handled;
        } else if (key == LogicalKeyboardKey.mediaPlay) {
          if (!audio.isPlaying) audio.togglePlay();
          return KeyEventResult.handled;
        } else if (key == LogicalKeyboardKey.mediaPause) {
          if (audio.isPlaying) audio.togglePlay();
          return KeyEventResult.handled;
        }
        // 2. 遥控器切歌键
        else if (key == LogicalKeyboardKey.mediaTrackNext) {
          audio.next();
          return KeyEventResult.handled;
        } else if (key == LogicalKeyboardKey.mediaTrackPrevious) {
          audio.previous();
          return KeyEventResult.handled;
        }
        // 3. 遥控器快进快退键
        else if (key == LogicalKeyboardKey.mediaFastForward) {
          audio.seek(audio.position + const Duration(seconds: 10));
          return KeyEventResult.handled;
        } else if (key == LogicalKeyboardKey.mediaRewind) {
          audio.seek(audio.position - const Duration(seconds: 10));
          return KeyEventResult.handled;
        }
        // 4. 遥控器菜单键 (Menu / ContextMenu) 直达播放队列抽屉
        else if (key == LogicalKeyboardKey.contextMenu) {
          PlaylistDrawer.show(context, audio);
          return KeyEventResult.handled;
        }

        return KeyEventResult.ignored;
      },
      child: Scaffold(
        appBar: AppBar(
          leading: Padding(
            padding: const EdgeInsets.all(6),
            child: TvFocusable(
              borderRadius: BorderRadius.circular(20),
              scaleMultiplier: isTv ? 1.15 : 1.05,
              showFocusBorder: isTv,
              onTap: () => Navigator.of(context).pop(),
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isDark ? Colors.white.withOpacity(0.08) : Colors.black.withOpacity(0.05),
                ),
                child: const Icon(Icons.close_rounded, size: 22),
              ),
            ),
          ),
          title: Text(cleanTrackTitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            if (!isWide)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: TvFocusable(
                  borderRadius: BorderRadius.circular(16),
                  scaleMultiplier: 1.15,
                  onTap: () => setState(() => _stageMode =
                      activeMode == AudioStageMode.record ? AudioStageMode.lyric : AudioStageMode.record),
                  child: Padding(
                    padding: const EdgeInsets.all(6),
                    child: Icon(activeMode == AudioStageMode.record ? Icons.lyrics_rounded : Icons.album_rounded),
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: TvFocusable(
                borderRadius: BorderRadius.circular(12),
                scaleMultiplier: 1.12,
                onTap: () => _showPlaybackRateModal(context, audio),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Text('${audio.playbackRate}x', style: TextStyle(fontWeight: FontWeight.bold, color: theme.colorScheme.primary)),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: TvFocusable(
                borderRadius: BorderRadius.circular(16),
                scaleMultiplier: 1.15,
                onTap: () => SleepTimerDialog.show(context, audio),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    audio.sleepTimerMinutes > 0 || audio.stopAfterCurrent
                        ? Icons.timer_rounded
                        : Icons.timer_outlined,
                    color: (audio.sleepTimerMinutes > 0 || audio.stopAfterCurrent)
                        ? Colors.amber
                        : null,
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: IconButton(
                tooltip: '离线缓存音轨',
                icon: const Icon(Icons.download_for_offline_outlined),
                onPressed: () => ReaderOfflineActions.cacheAudioTrack(context, track),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: TvFocusable(
                borderRadius: BorderRadius.circular(16),
                scaleMultiplier: 1.15,
                onTap: () => PlaylistDrawer.show(context, audio),
                child: const Padding(
                  padding: EdgeInsets.all(6),
                  child: Icon(Icons.queue_music_rounded),
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
        body: SafeArea(
          child: isWide
              ? _buildWideSplitLayout(audio, track, theme)
              : _buildCompactLayout(activeMode, audio, track, theme),
        ),
      ),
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
              lyricSource: track.lyricSource,
              onSeekToLyric: audio.seekToLyric,
              onOpenLyricMatcher: () => LyricMatchSheet.show(context, audio),
            ),
          ),
        ),
      ],
    );
  }

  /// 窄屏单列布局：唱盘/歌词一键切换
  Widget _buildCompactLayout(AudioStageMode mode, AudioService audio, AudioTrack track, ThemeData theme) {
    return Column(
      children: [
        Expanded(
          child: mode == AudioStageMode.lyric
              ? LyricStreamView(
                  lyrics: audio.parsedLyrics,
                  currentIndex: audio.currentLyricIndex,
                  offsetMs: audio.lyricOffsetMs,
                  lyricSource: track.lyricSource,
                  onSeekToLyric: audio.seekToLyric,
                  onOpenLyricMatcher: () => LyricMatchSheet.show(context, audio),
                )
              : Center(child: VinylTurntable(isPlaying: audio.isPlaying, coverUrl: track.coverUrl, size: 250)),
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
    final isTv = DeviceProfile.isTv(context);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 1. 快退 10 秒
            TvFocusable(
              borderRadius: BorderRadius.circular(20),
              scaleMultiplier: 1.15,
              onTap: () => audio.seek(audio.position - const Duration(seconds: 10)),
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Icon(Icons.replay_10_rounded, size: 24),
              ),
            ),
            const SizedBox(width: 8),

            // 2. 上一曲
            TvFocusable(
              borderRadius: BorderRadius.circular(22),
              scaleMultiplier: 1.15,
              onTap: () => audio.previous(),
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Icon(Icons.skip_previous_rounded, size: 30),
              ),
            ),
            const SizedBox(width: 12),

            // 3. 核心播放/暂停大圆钮 (TV 端默认自动聚焦 autoFocus: isTv)
            TvFocusable(
              autoFocus: isTv,
              borderRadius: BorderRadius.circular(30),
              scaleMultiplier: 1.10,
              onTap: () => audio.togglePlay(),
              child: Container(
                width: 58,
                height: 58,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: theme.colorScheme.primary,
                  boxShadow: [
                    BoxShadow(
                      color: theme.colorScheme.primary.withOpacity(0.35),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Center(
                  child: Icon(
                    audio.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    size: 34,
                    color: theme.colorScheme.onPrimary,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),

            // 4. 下一曲
            TvFocusable(
              borderRadius: BorderRadius.circular(22),
              scaleMultiplier: 1.15,
              onTap: () => audio.next(),
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Icon(Icons.skip_next_rounded, size: 30),
              ),
            ),
            const SizedBox(width: 8),

            // 5. 快进 10 秒
            TvFocusable(
              borderRadius: BorderRadius.circular(20),
              scaleMultiplier: 1.15,
              onTap: () => audio.seek(audio.position + const Duration(seconds: 10)),
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Icon(Icons.forward_10_rounded, size: 24),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
