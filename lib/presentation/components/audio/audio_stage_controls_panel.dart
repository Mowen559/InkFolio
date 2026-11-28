import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/audio/audio_service.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/player/models/audio_metadata_cleaner.dart';
import '../tv_focusable_card.dart';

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
    final currentSec = _isSeeking ? _seekingSeconds : audio.position.inSeconds.toDouble();
    final totalSec = audio.duration.inSeconds > 0 ? audio.duration.inSeconds.toDouble() : 1.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TvFocusable(
            focusNode: widget.focusNode,
            borderRadius: BorderRadius.circular(14),
            scaleMultiplier: 1.02,
            onTap: () => audio.togglePlay(),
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
                audio.seek(audio.position - const Duration(seconds: 10));
                return KeyEventResult.handled;
              }
              if (key == LogicalKeyboardKey.arrowRight) {
                audio.seek(audio.position + const Duration(seconds: 10));
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            builder: (_, isFocused) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: isFocused ? theme.colorScheme.primary.withAlpha(20) : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: ExcludeFocus(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: isFocused ? 5.0 : 3.5,
                    thumbShape: RoundSliderThumbShape(enabledThumbRadius: isFocused ? 8 : 6),
                    overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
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
                      audio.seek(Duration(seconds: val.toInt()));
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

/// 音频大舞台底部主控传输栏 (包含对称平衡、中心播放大圆钮与右下角竖向三点更多按钮)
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
  }) : assert(focusNodes.length == 6);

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
    final isCompact = DeviceProfile.isCompact(context);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            // 左侧对称留白，保障中央播放大圆钮居中同时让“⋮”稳居最右侧红框位
            SizedBox(width: isCompact ? 34 : 40),
            _iconControl(
              index: 0,
              tooltip: '快退 10 秒',
              icon: Icons.replay_10_rounded,
              iconSize: 24,
              onTap: () => audio.seek(audio.position - const Duration(seconds: 10)),
            ),
            const SizedBox(width: 6),
            _iconControl(
              index: 1,
              tooltip: '上一曲',
              icon: Icons.skip_previous_rounded,
              iconSize: 30,
              onTap: () => audio.previous(),
            ),
            const SizedBox(width: 10),
            TvFocusable(
              key: const Key('audio_stage_play_pause_button'),
              focusNode: focusNodes[2],
              autoFocus: isTv,
              borderRadius: BorderRadius.circular(30),
              scaleMultiplier: 1.10,
              onCustomKeyEvent: (_, e) => _handleButtonKey(2, e),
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
            const SizedBox(width: 10),
            _iconControl(
              index: 3,
              tooltip: '下一曲',
              icon: Icons.skip_next_rounded,
              iconSize: 30,
              onTap: () => audio.next(),
            ),
            const SizedBox(width: 6),
            _iconControl(
              index: 4,
              tooltip: '快进 10 秒',
              icon: Icons.forward_10_rounded,
              iconSize: 24,
              onTap: () => audio.seek(audio.position + const Duration(seconds: 10)),
            ),
            const SizedBox(width: 4),
            _iconControl(
              widgetKey: const Key('audio_stage_more_button'),
              index: 5,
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
          child: Icon(icon, size: iconSize),
        ),
      ),
    );
  }
}
