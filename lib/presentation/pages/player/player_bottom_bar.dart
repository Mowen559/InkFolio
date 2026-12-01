import 'package:flutter/material.dart';
import '../../components/danmaku_heatmap.dart';
import '../../kernel/kernel_slot_bar.dart';
import '../../../core/player/danmaku_service.dart';
import 'player_bottom_controls_layout.dart';

/// 播放器底部控制条与进度控制组件 (PlayerBottomBar)
///
/// 专职负责：
/// 1. 播放进度滑块 (Slider) 与缓冲条展示；
/// 2. 弹幕高能热力图 (DanmakuHeatmap) 对齐叠放；
/// 3. 播放/暂停、快进/快退 10 秒、上一集/下一集；
/// 4. 选集入口与全屏切换开关。
class PlayerBottomBar extends StatelessWidget {
  final Duration position;
  final Duration duration;
  final Duration bufferPosition;
  final bool isPlaying;
  final bool isFullscreen;
  final bool isSmallScreen;
  final double screenWidth;
  final List<DanmakuItem> danmakuList;
  final List<dynamic>? episodes;
  final int currentEpIndex;
  final VoidCallback onTogglePlayPause;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onSeekForward;
  final VoidCallback onSeekBackward;
  final VoidCallback? onPreviousEpisode;
  final VoidCallback? onNextEpisode;
  final VoidCallback onOpenEpisodeDrawer;
  final VoidCallback onToggleFullscreen;
  final VoidCallback onInteractionStart;
  final VoidCallback onInteractionEnd;
  final bool? centerPlaybackControls;

  const PlayerBottomBar({
    super.key,
    required this.position,
    required this.duration,
    required this.bufferPosition,
    required this.isPlaying,
    required this.isFullscreen,
    required this.isSmallScreen,
    required this.screenWidth,
    required this.danmakuList,
    required this.episodes,
    required this.currentEpIndex,
    required this.onTogglePlayPause,
    required this.onSeek,
    required this.onSeekForward,
    required this.onSeekBackward,
    this.onPreviousEpisode,
    this.onNextEpisode,
    required this.onOpenEpisodeDrawer,
    required this.onToggleFullscreen,
    required this.onInteractionStart,
    required this.onInteractionEnd,
    this.centerPlaybackControls,
  });

  static String formatDuration(Duration d) {
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    if (d.inHours > 0) {
      return '${d.inHours}:$minutes:$seconds';
    }
    return '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    return Positioned(
      bottom: 0,
      left: 0,
      right: 0,
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: (_) => onInteractionStart(),
        onPointerUp: (_) => onInteractionEnd(),
        onPointerCancel: (_) => onInteractionEnd(),
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: isSmallScreen ? 14 : 24,
            vertical: isSmallScreen ? 8 : 12,
          ),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              colors: [Colors.transparent, Colors.black87],
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
            ),
          ),
          child: SafeArea(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildProgressRow(context),
                if (isSmallScreen) _buildSmallControlRow(context) else _buildLargeControlRow(context),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildProgressRow(BuildContext context) {
    return Row(
      children: [
        Text(
          formatDuration(position),
          style: TextStyle(
            color: Colors.white70,
            fontSize: isSmallScreen ? 11.5 : 13,
          ),
        ),
        Expanded(
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (danmakuList.isNotEmpty && duration.inSeconds > 0)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: DanmakuHeatmap(
                    danmakuList: danmakuList,
                    duration: duration,
                    height: isSmallScreen ? 18 : 22,
                    waveColor: Theme.of(context).colorScheme.primary.withOpacity(0.45),
                  ),
                ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  thumbShape: RoundSliderThumbShape(enabledThumbRadius: isSmallScreen ? 5 : 6),
                  overlayShape: RoundSliderOverlayShape(overlayRadius: isSmallScreen ? 10 : 12),
                  activeTrackColor: Theme.of(context).colorScheme.primary,
                  secondaryActiveTrackColor: Colors.white54,
                  inactiveTrackColor: Colors.white24,
                  thumbColor: Colors.white,
                ),
                child: Slider(
                  value: position.inSeconds.clamp(0, duration.inSeconds).toDouble(),
                  secondaryTrackValue: duration.inSeconds > 0
                      ? bufferPosition.inSeconds.clamp(0, duration.inSeconds).toDouble()
                      : 0.0,
                  max: duration.inSeconds > 0 ? duration.inSeconds.toDouble() : 1.0,
                  onChangeStart: (_) => onInteractionStart(),
                  onChangeEnd: (_) => onInteractionEnd(),
                  onChanged: (val) => onSeek(Duration(seconds: val.toInt())),
                ),
              ),
            ],
          ),
        ),
        Text(
          formatDuration(duration),
          style: TextStyle(
            color: Colors.white70,
            fontSize: isSmallScreen ? 11.5 : 13,
          ),
        ),
      ],
    );
  }

  Widget _buildSmallControlRow(BuildContext context) {
    final primaryControls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (episodes != null && episodes!.length > 1)
          IconButton(
            icon: Icon(
              Icons.skip_previous_rounded,
              color: onPreviousEpisode != null ? Colors.white : Colors.white30,
              size: 26,
            ),
            padding: const EdgeInsets.all(4),
            constraints: const BoxConstraints(),
            tooltip: '上一集',
            onPressed: onPreviousEpisode,
          ),
        if (screenWidth >= 380) ...[
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.replay_10, color: Colors.white, size: 24),
            padding: const EdgeInsets.all(4),
            constraints: const BoxConstraints(),
            tooltip: '快退 10 秒',
            onPressed: onSeekBackward,
          ),
        ],
        const SizedBox(width: 8),
        IconButton(
          icon: Icon(
            isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
            color: Colors.white,
            size: 40,
          ),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(),
          tooltip: isPlaying ? '暂停' : '播放',
          onPressed: onTogglePlayPause,
        ),
        if (screenWidth >= 380) ...[
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.forward_10, color: Colors.white, size: 24),
            padding: const EdgeInsets.all(4),
            constraints: const BoxConstraints(),
            tooltip: '快进 10 秒',
            onPressed: onSeekForward,
          ),
        ],
        if (episodes != null && episodes!.length > 1) ...[
          const SizedBox(width: 8),
          IconButton(
            icon: Icon(
              Icons.skip_next_rounded,
              color: onNextEpisode != null ? Colors.white : Colors.white30,
              size: 26,
            ),
            padding: const EdgeInsets.all(4),
            constraints: const BoxConstraints(),
            tooltip: '下一集',
            onPressed: onNextEpisode,
          ),
        ],
      ],
    );
    final secondaryActions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const KernelSlotBar(slotName: 'player.controlBar', evalContext: {'mediaType': 'video'}, foregroundColor: Colors.white),
        if (episodes != null && episodes!.isNotEmpty)
          if (screenWidth >= 480)
            TextButton.icon(
              style: TextButton.styleFrom(
                foregroundColor: Colors.white,
                backgroundColor: Colors.white24,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                visualDensity: VisualDensity.compact,
              ),
              icon: const Icon(Icons.list, size: 16),
              label: Text('选集 (${episodes!.length})', style: const TextStyle(fontSize: 12)),
              onPressed: onOpenEpisodeDrawer,
            )
          else
            IconButton(
              icon: const Icon(Icons.list, color: Colors.white, size: 22),
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(),
              tooltip: '选集',
              onPressed: onOpenEpisodeDrawer,
            ),
        const SizedBox(width: 8),
        IconButton(
          icon: Icon(
            isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
            color: Colors.white,
            size: 26,
          ),
          padding: const EdgeInsets.all(4),
          constraints: const BoxConstraints(),
          tooltip: isFullscreen ? '退出全屏' : '全屏',
          onPressed: onToggleFullscreen,
        ),
      ],
    );
    return PlayerBottomControlsLayout.buildRowWithSettings(
      primaryControls: primaryControls,
      secondaryActions: secondaryActions,
      overrideCentered: centerPlaybackControls,
    );
  }

  Widget _buildLargeControlRow(BuildContext context) {
    final primaryControls = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (episodes != null && episodes!.length > 1)
          IconButton(
            icon: Icon(
              Icons.skip_previous_rounded,
              color: onPreviousEpisode != null ? Colors.white : Colors.white30,
              size: 26,
            ),
            tooltip: '上一集',
            onPressed: onPreviousEpisode,
          ),
        IconButton(
          icon: const Icon(Icons.replay_10, color: Colors.white, size: 26),
          tooltip: '快退 10 秒 (←)',
          onPressed: onSeekBackward,
        ),
        const SizedBox(width: 4),
        IconButton(
          icon: Icon(
            isPlaying ? Icons.pause_circle_filled : Icons.play_circle_filled,
            color: Colors.white,
            size: 42,
          ),
          tooltip: isPlaying ? '暂停 (空格)' : '播放 (空格)',
          onPressed: onTogglePlayPause,
        ),
        const SizedBox(width: 4),
        IconButton(
          icon: const Icon(Icons.forward_10, color: Colors.white, size: 26),
          tooltip: '快进 10 秒 (→)',
          onPressed: onSeekForward,
        ),
        if (episodes != null && episodes!.length > 1)
          IconButton(
            icon: Icon(
              Icons.skip_next_rounded,
              color: onNextEpisode != null ? Colors.white : Colors.white30,
              size: 26,
            ),
            tooltip: '下一集 (N)',
            onPressed: onNextEpisode,
          ),
      ],
    );
    final secondaryActions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const KernelSlotBar(slotName: 'player.controlBar', evalContext: {'mediaType': 'video'}, foregroundColor: Colors.white),
        if (episodes != null && episodes!.isNotEmpty)
          TextButton.icon(
            style: TextButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: Colors.white24,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            ),
            icon: const Icon(Icons.list, size: 18),
            label: Text('选集 (${episodes!.length})', style: const TextStyle(fontSize: 13)),
            onPressed: onOpenEpisodeDrawer,
          ),
        const SizedBox(width: 12),
        IconButton(
          icon: Icon(
            isFullscreen ? Icons.fullscreen_exit : Icons.fullscreen,
            color: Colors.white,
            size: 28,
          ),
          tooltip: isFullscreen ? '退出全屏 (Esc/F)' : '全屏 (F)',
          onPressed: onToggleFullscreen,
        ),
      ],
    );
    return PlayerBottomControlsLayout.buildRowWithSettings(
      primaryControls: primaryControls,
      secondaryActions: secondaryActions,
      overrideCentered: centerPlaybackControls,
    );
  }
}
