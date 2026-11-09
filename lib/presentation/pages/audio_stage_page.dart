import 'package:flutter/material.dart';
import '../../core/audio/audio_service.dart';

/// 沉浸式全屏黑胶唱机有声听书大舞台 (AudioStagePage)
class AudioStagePage extends StatefulWidget {
  const AudioStagePage({super.key});

  @override
  State<AudioStagePage> createState() => _AudioStagePageState();
}

class _AudioStagePageState extends State<AudioStagePage>
    with SingleTickerProviderStateMixin {
  late AnimationController _vinylController;

  @override
  void initState() {
    super.initState();
    _vinylController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 20),
    );

    if (GlobalAudioService.instance.isPlaying) {
      _vinylController.repeat();
    }

    GlobalAudioService.instance.addListener(_onAudioUpdate);
  }

  @override
  void dispose() {
    GlobalAudioService.instance.removeListener(_onAudioUpdate);
    _vinylController.dispose();
    super.dispose();
  }

  void _onAudioUpdate() {
    if (mounted) {
      if (GlobalAudioService.instance.isPlaying) {
        if (!_vinylController.isAnimating) {
          _vinylController.repeat();
        }
      } else {
        _vinylController.stop();
      }
      setState(() {});
    }
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) {
      return '${d.inHours}:$m:$s';
    }
    return '$m:$s';
  }

  void _showSleepTimerModal() {
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final currentTimer = GlobalAudioService.instance.sleepTimerMinutes;
        final options = [0, 15, 30, 45, 60, 90];

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '定时停止听书',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                ...options.map((mins) {
                  final isSelected = currentTimer == mins;
                  return ListTile(
                    leading: Icon(
                      mins == 0 ? Icons.timer_off_outlined : Icons.timer_outlined,
                      color: isSelected ? Theme.of(context).colorScheme.primary : null,
                    ),
                    title: Text(mins == 0 ? '不开启定时' : '$mins 分钟后自动停止'),
                    trailing: isSelected
                        ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary)
                        : null,
                    onTap: () {
                      GlobalAudioService.instance.setSleepTimer(mins);
                      Navigator.of(ctx).pop();
                    },
                  );
                }),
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
    final recordSize = (size.width * 0.65).clamp(220.0, 360.0);

    return Scaffold(
      appBar: AppBar(
        title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            icon: Icon(
              audio.sleepTimerMinutes > 0
                  ? Icons.timer_rounded
                  : Icons.timer_outlined,
              color: audio.sleepTimerMinutes > 0 ? Colors.amber : null,
            ),
            tooltip: '定时停止',
            onPressed: _showSleepTimerModal,
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            const Spacer(),

            // 1. 拟物黑胶大唱盘 (Vinyl Record)
            Center(
              child: RotationTransition(
                turns: _vinylController,
                child: Container(
                  width: recordSize,
                  height: recordSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: const Color(0xFF141414),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.35),
                        blurRadius: 24,
                        offset: const Offset(0, 8),
                      ),
                    ],
                    border: Border.all(
                      color: const Color(0xFF2A2A2A),
                      width: 6,
                    ),
                  ),
                  child: Center(
                    child: Container(
                      width: recordSize * 0.42,
                      height: recordSize * 0.42,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: theme.colorScheme.primaryContainer,
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withOpacity(0.2),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      child: Center(
                        child: Icon(
                          Icons.album_rounded,
                          size: recordSize * 0.22,
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),

            const Spacer(),

            // 2. 剧集标题与播讲者
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  Text(
                    track.title,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    track.artist,
                    style: TextStyle(
                      fontSize: 14,
                      color: theme.hintColor,
                    ),
                  ),
                ],
              ),
            ),

            const SizedBox(height: 24),

            // 3. 播放进度条与时间显示
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                children: [
                  SliderTheme(
                    data: SliderTheme.of(context).copyWith(
                      trackHeight: 3.5,
                      thumbShape:
                          const RoundSliderThumbShape(enabledThumbRadius: 6),
                      overlayShape:
                          const RoundSliderOverlayShape(overlayRadius: 14),
                    ),
                    child: Slider(
                      value: audio.position.inSeconds
                          .clamp(0, audio.duration.inSeconds)
                          .toDouble(),
                      max: audio.duration.inSeconds > 0
                          ? audio.duration.inSeconds.toDouble()
                          : 1.0,
                      onChanged: (val) {
                        audio.seek(Duration(seconds: val.toInt()));
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          _formatDuration(audio.position),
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
            ),

            const SizedBox(height: 16),

            // 4. 播放控制中心
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  IconButton(
                    icon: const Icon(Icons.replay_10_rounded, size: 30),
                    tooltip: '快退 10 秒',
                    onPressed: () {
                      audio.seek(audio.position - const Duration(seconds: 10));
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_previous_rounded, size: 38),
                    onPressed: () => audio.previous(),
                  ),
                  Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: theme.colorScheme.primary,
                    ),
                    child: IconButton(
                      icon: Icon(
                        audio.isPlaying
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        size: 38,
                        color: Colors.white,
                      ),
                      onPressed: () => audio.togglePlay(),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.skip_next_rounded, size: 38),
                    onPressed: () => audio.next(),
                  ),
                  IconButton(
                    icon: const Icon(Icons.forward_10_rounded, size: 30),
                    tooltip: '快进 10 秒',
                    onPressed: () {
                      audio.seek(audio.position + const Duration(seconds: 10));
                    },
                  ),
                ],
              ),
            ),

            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }
}
