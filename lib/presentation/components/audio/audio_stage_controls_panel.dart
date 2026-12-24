import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/audio/audio_service.dart';
import '../../../core/player/models/audio_metadata_cleaner.dart';
import '../../kernel/player_panel_controller.dart';
import '../../../core/together/together_playback_coordinator.dart';
import '../tv_focusable_card.dart';
import 'audiobook_controls_strip.dart';
import 'audio_stage_track_actions.dart';

bool _blockAudioIfTogetherMemberLocked(BuildContext context) {
  if (!TogetherPlaybackCoordinator.instance.isMemberControlLocked) return false;
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      const SnackBar(
        content: Text('当前为成员跟随模式，仅房主可操控播放'),
        duration: Duration(milliseconds: 1400),
      ),
    );
  return true;
}

/// 音频大舞台歌曲标题、歌手与实时歌词胶囊头部 (AudioStageTrackHeader)
class AudioStageTrackHeader extends StatelessWidget {
  final AudioTrack track;
  final AudioService audio;

  const AudioStageTrackHeader({
    super.key,
    required this.track,
    required this.audio,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cleanTitle = AudioMetadataCleaner.cleanTitle(
      track.title,
      fallbackTitle: track.artist != '未知歌手' ? track.artist : track.ruleTitle,
    );
    final cleanArtist = AudioMetadataCleaner.cleanArtist(
      track.artist,
      fallbackArtist: track.ruleTitle ?? '未知歌手',
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      child: SizedBox(
        key: const ValueKey('audio_stage_track_header'),
        width: double.infinity,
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
            const SizedBox(height: 4),
            if (audio.currentLyricLine.isNotEmpty) ...[
              Center(
                key: const ValueKey('audio_stage_current_lyric'),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primary.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    AudioMetadataCleaner.cleanTitle(audio.currentLyricLine),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: theme.colorScheme.primary,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(height: 4),
            ],
            if (audio.isSpokenContent) AudiobookQuickActionBar(audio: audio),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                PlayerBottomReservedSlotsBar(
                  mediaType: 'audio',
                  iconColor: theme.colorScheme.onSurfaceVariant,
                ),
                AudioStageTrackActions(
                  key: const ValueKey('audio_stage_track_actions'),
                  track: track,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 音频大舞台支持 TV D-Pad 左右步进寻址的进度条 (AudioStageSeekBar)
class AudioStageSeekBar extends StatefulWidget {
  final AudioService audio;
  final FocusNode focusNode;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onMoveRight;

  const AudioStageSeekBar({
    super.key,
    required this.audio,
    required this.focusNode,
    this.onMoveUp,
    this.onMoveDown,
    this.onMoveRight,
  });

  @override
  State<AudioStageSeekBar> createState() => _AudioStageSeekBarState();
}

class _AudioStageSeekBarState extends State<AudioStageSeekBar> {
  bool _isSeeking = false;
  double _seekingSeconds = 0;

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return d.inHours > 0 ? '${d.inHours}:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final audio = widget.audio;
    if (audio.isLiveRadio) return RadioLiveIndicatorBar(audio: audio);
    final currentSec =
        _isSeeking ? _seekingSeconds : audio.position.inSeconds.toDouble();
    final totalSec = audio.duration.inSeconds > 0
        ? audio.duration.inSeconds.toDouble()
        : 1.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TvFocusable(
            focusNode: widget.focusNode,
            borderRadius: BorderRadius.circular(14),
            scaleMultiplier: 1.02,
            onTap: () {
              if (!_blockAudioIfTogetherMemberLocked(context)) {
                audio.togglePlay();
              }
            },
            onCustomKeyEvent: (_, event) {
              if (event is! KeyDownEvent) return KeyEventResult.ignored;
              final key = event.logicalKey;
              if (key == LogicalKeyboardKey.arrowUp) {
                widget.onMoveUp?.call();
                return KeyEventResult.handled;
              }
              if (key == LogicalKeyboardKey.arrowDown) {
                widget.onMoveDown?.call();
                return KeyEventResult.handled;
              }
              if (key == LogicalKeyboardKey.arrowLeft) {
                if (!_blockAudioIfTogetherMemberLocked(context)) {
                  audio.seek(audio.position - const Duration(seconds: 10));
                }
                return KeyEventResult.handled;
              }
              if (key == LogicalKeyboardKey.arrowRight) {
                if (!_blockAudioIfTogetherMemberLocked(context)) {
                  audio.seek(audio.position + const Duration(seconds: 10));
                }
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            builder: (_, isFocused) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: isFocused
                    ? theme.colorScheme.primary.withAlpha(20)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: ExcludeFocus(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: isFocused ? 5.0 : 3.5,
                    thumbShape: RoundSliderThumbShape(
                        enabledThumbRadius: isFocused ? 8 : 6),
                    overlayShape:
                        const RoundSliderOverlayShape(overlayRadius: 14),
                  ),
                  child: Slider(
                    value: currentSec.clamp(0.0, totalSec),
                    max: totalSec,
                    onChangeStart: (val) => setState(() {
                      _isSeeking = true;
                      _seekingSeconds = val;
                    }),
                    onChanged: (val) => setState(() => _seekingSeconds = val),
                    onChangeEnd: (val) {
                      if (!_blockAudioIfTogetherMemberLocked(context)) {
                        audio.seek(Duration(seconds: val.toInt()));
                      }
                      setState(() => _isSeeking = false);
                    },
                  ),
                ),
              ),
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
}

/// 音频大舞台底部主控传输栏 (播放模式、快退、切歌、中心播放大圆钮与更多按钮)
class AudioStageTransportBar extends StatelessWidget {
  final AudioService audio;
  final bool isTv;
  final List<FocusNode> focusNodes;
  final VoidCallback onOpenMore;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveRightToLyrics;

  const AudioStageTransportBar({
    super.key,
    required this.audio,
    required this.isTv,
    required this.focusNodes,
    required this.onOpenMore,
    this.onMoveUp,
    this.onMoveRightToLyrics,
  }) : assert(focusNodes.length == 7);

  static String loopModeLabel(AudioLoopMode mode) {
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

  static IconData loopModeIcon(AudioLoopMode mode) {
    switch (mode) {
      case AudioLoopMode.sequence:
        return Icons.playlist_play_rounded;
      case AudioLoopMode.listLoop:
        return Icons.repeat_rounded;
      case AudioLoopMode.singleLoop:
        return Icons.repeat_one_rounded;
      case AudioLoopMode.shuffle:
        return Icons.shuffle_rounded;
    }
  }

  KeyEventResult _handleButtonKey(int index, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp) {
      onMoveUp?.call();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (index > 0) {
        focusNodes[index - 1].requestFocus();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (index < focusNodes.length - 1) {
        focusNodes[index + 1].requestFocus();
      } else {
        onMoveRightToLyrics?.call();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final loopLabel = loopModeLabel(audio.loopMode);
    final loopIcon = loopModeIcon(audio.loopMode);
    final loopActive = audio.loopMode != AudioLoopMode.sequence;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            _iconControl(
              widgetKey: const Key('audio_stage_loop_mode_button'),
              index: 0,
              tooltip: '播放模式: $loopLabel (点击切换)',
              icon: loopIcon,
              iconSize: 22,
              iconColor: loopActive ? theme.colorScheme.primary : null,
              onTap: () {
                audio.cycleLoopMode();
                final nextLabel = loopModeLabel(audio.loopMode);
                ScaffoldMessenger.maybeOf(context)
                  ?..hideCurrentSnackBar()
                  ..showSnackBar(
                    SnackBar(
                        content: Text('已切换为：$nextLabel'),
                        duration: const Duration(milliseconds: 1100)),
                  );
              },
            ),
            const SizedBox(width: 4),
            _iconControl(
              widgetKey: const Key('audio_stage_step_back_button'),
              index: 1,
              tooltip: audio.isSpokenContent ? '回退 15 秒' : '快退 10 秒',
              icon: audio.isSpokenContent ? Icons.replay_rounded : Icons.replay_10_rounded,
              iconSize: 24,
              onTap: () {
                if (!_blockAudioIfTogetherMemberLocked(context)) {
                  audio.seekStepSeconds(audio.isSpokenContent ? -15 : -10);
                }
              },
            ),
            const SizedBox(width: 6),
            _iconControl(
              index: 2,
              tooltip: '上一曲',
              icon: Icons.skip_previous_rounded,
              iconSize: 30,
              onTap: () {
                if (!_blockAudioIfTogetherMemberLocked(context)) {
                  audio.previous();
                }
              },
            ),
            const SizedBox(width: 10),
            TvFocusable(
              key: const Key('audio_stage_play_pause_button'),
              focusNode: focusNodes[3],
              autoFocus: isTv,
              borderRadius: BorderRadius.circular(30),
              scaleMultiplier: 1.10,
              onCustomKeyEvent: (_, e) => _handleButtonKey(3, e),
              onTap: () {
                if (!_blockAudioIfTogetherMemberLocked(context)) {
                  audio.togglePlay();
                }
              },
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
                    audio.isPlaying
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    size: 34,
                    color: theme.colorScheme.onPrimary,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            _iconControl(
              index: 4,
              tooltip: '下一曲',
              icon: Icons.skip_next_rounded,
              iconSize: 30,
              onTap: () {
                if (!_blockAudioIfTogetherMemberLocked(context)) audio.next();
              },
            ),
            const SizedBox(width: 6),
            _iconControl(
              widgetKey: const Key('audio_stage_step_forward_button'),
              index: 5,
              tooltip: audio.isSpokenContent ? '快进 30 秒' : '快进 10 秒',
              icon: audio.isSpokenContent ? Icons.forward_30_rounded : Icons.forward_10_rounded,
              iconSize: 24,
              onTap: () {
                if (!_blockAudioIfTogetherMemberLocked(context)) {
                  audio.seekStepSeconds(audio.isSpokenContent ? 30 : 10);
                }
              },
            ),
            const SizedBox(width: 4),
            _iconControl(
              widgetKey: const Key('audio_stage_more_button'),
              index: 6,
              tooltip: '更多功能',
              icon: Icons.more_vert_rounded,
              iconSize: 23,
              onTap: onOpenMore,
            ),
          ],
        ),
      ),
    );
  }

  Widget _iconControl({
    Key? widgetKey,
    required int index,
    required String tooltip,
    required IconData icon,
    required double iconSize,
    Color? iconColor,
    required VoidCallback onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: TvFocusable(
        key: widgetKey,
        focusNode: focusNodes[index],
        borderRadius: BorderRadius.circular(22),
        scaleMultiplier: 1.15,
        onCustomKeyEvent: (_, e) => _handleButtonKey(index, e),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Icon(icon, size: iconSize, color: iconColor),
        ),
      ),
    );
  }
}
