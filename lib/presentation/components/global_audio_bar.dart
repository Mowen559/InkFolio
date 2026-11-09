import 'package:flutter/material.dart';
import '../../core/audio/audio_service.dart';
import '../pages/audio_stage_page.dart';

/// 全局常驻微型拟物化音频悬浮条 (GlobalAudioBar)
class GlobalAudioBar extends StatefulWidget {
  const GlobalAudioBar({super.key});

  @override
  State<GlobalAudioBar> createState() => _GlobalAudioBarState();
}

class _GlobalAudioBarState extends State<GlobalAudioBar>
    with SingleTickerProviderStateMixin {
  late AnimationController _rotationController;

  @override
  void initState() {
    super.initState();
    _rotationController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..repeat();

    GlobalAudioService.instance.addListener(_onAudioChange);
  }

  @override
  void dispose() {
    GlobalAudioService.instance.removeListener(_onAudioChange);
    _rotationController.dispose();
    super.dispose();
  }

  void _onAudioChange() {
    if (mounted) {
      if (GlobalAudioService.instance.isPlaying) {
        if (!_rotationController.isAnimating) {
          _rotationController.repeat();
        }
      } else {
        _rotationController.stop();
      }
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final audio = GlobalAudioService.instance;
    final track = audio.currentTrack;

    if (track == null) return const SizedBox.shrink();

    final theme = Theme.of(context);
    final progress = audio.duration.inMilliseconds > 0
        ? audio.position.inMilliseconds / audio.duration.inMilliseconds
        : 0.0;

    return GestureDetector(
      onTap: () {
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => const AudioStagePage(),
            fullscreenDialog: true,
          ),
        );
      },
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: theme.colorScheme.surfaceVariant.withOpacity(0.92),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withOpacity(0.12),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
          border: Border.all(
            color: theme.colorScheme.primary.withOpacity(0.2),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                // 1. 拟物化旋转黑胶唱片
                RotationTransition(
                  turns: _rotationController,
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.black87,
                      border: Border.all(color: Colors.grey.shade800, width: 2),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withOpacity(0.3),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                    child: Center(
                      child: Container(
                        width: 14,
                        height: 14,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),

                // 2. 标题与播讲者
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        track.title,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        track.artist,
                        style: TextStyle(
                          fontSize: 12,
                          color: theme.textTheme.bodySmall?.color?.withOpacity(0.7),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),

                // 3. 播放控制按钮
                IconButton(
                  icon: Icon(
                    audio.isPlaying
                        ? Icons.pause_circle_filled_rounded
                        : Icons.play_circle_filled_rounded,
                    size: 32,
                    color: theme.colorScheme.primary,
                  ),
                  onPressed: () => audio.togglePlay(),
                ),
                IconButton(
                  icon: const Icon(Icons.skip_next_rounded, size: 26),
                  onPressed: () => audio.next(),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, size: 20),
                  tooltip: '关闭音频',
                  onPressed: () => audio.stop(),
                ),
              ],
            ),
            const SizedBox(height: 6),

            // 细线播放进度条
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: progress.clamp(0.0, 1.0),
                minHeight: 2.5,
                backgroundColor: theme.dividerColor.withOpacity(0.15),
                valueColor: AlwaysStoppedAnimation<Color>(
                  theme.colorScheme.primary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
