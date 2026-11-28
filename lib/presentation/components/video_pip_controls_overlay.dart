import 'package:flutter/material.dart';
import 'tv_focusable_card.dart';

/// 全局应用内悬浮视频小窗控制器覆盖层 (支持 TV D-Pad 四向寻焦、四国角落切换、快进退与展开全屏)
class VideoPipControlsOverlay extends StatelessWidget {
  final String title;
  final double progress;
  final bool isPlaying;
  final bool isCompact;
  final bool isTv;
  final FocusNode cornerFocusNode;
  final FocusNode restoreFocusNode;
  final FocusNode closeFocusNode;
  final FocusNode rewindFocusNode;
  final FocusNode playPauseFocusNode;
  final FocusNode forwardFocusNode;
  final VoidCallback onCycleCorner;
  final VoidCallback onRestoreFullPlayer;
  final VoidCallback onClosePip;
  final VoidCallback onTogglePlayPause;
  final VoidCallback onSeekBack;
  final VoidCallback onSeekForward;
  final KeyEventResult Function({required bool isTopRow, required int index, required KeyEvent event}) onButtonKey;

  const VideoPipControlsOverlay({
    super.key,
    required this.title,
    required this.progress,
    required this.isPlaying,
    required this.isCompact,
    required this.isTv,
    required this.cornerFocusNode,
    required this.restoreFocusNode,
    required this.closeFocusNode,
    required this.rewindFocusNode,
    required this.playPauseFocusNode,
    required this.forwardFocusNode,
    required this.onCycleCorner,
    required this.onRestoreFullPlayer,
    required this.onClosePip,
    required this.onTogglePlayPause,
    required this.onSeekBack,
    required this.onSeekForward,
    required this.onButtonKey,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Colors.black.withOpacity(0.66),
            Colors.transparent,
            Colors.black.withOpacity(0.72),
          ],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
            child: Row(
              children: [
                _pipButton(
                  focusNode: cornerFocusNode,
                  icon: Icons.open_with_rounded,
                  size: 15,
                  onTap: onCycleCorner,
                  onKey: (e) => onButtonKey(isTopRow: true, index: 0, event: e),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                _pipButton(
                  widgetKey: const Key('video_pip_restore_btn'),
                  focusNode: restoreFocusNode,
                  icon: Icons.open_in_full_rounded,
                  size: 16,
                  onTap: onRestoreFullPlayer,
                  onKey: (e) => onButtonKey(isTopRow: true, index: 1, event: e),
                ),
                _pipButton(
                  widgetKey: const Key('video_pip_close_btn'),
                  focusNode: closeFocusNode,
                  icon: Icons.close_rounded,
                  size: 17,
                  onTap: onClosePip,
                  onKey: (e) => onButtonKey(isTopRow: true, index: 2, event: e),
                ),
              ],
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _pipButton(
                focusNode: rewindFocusNode,
                icon: Icons.replay_10_rounded,
                size: isCompact ? 18 : 20,
                onTap: onSeekBack,
                onKey: (e) => onButtonKey(isTopRow: false, index: 0, event: e),
              ),
              const SizedBox(width: 8),
              TvFocusable(
                key: const Key('video_pip_play_pause_btn'),
                focusNode: playPauseFocusNode,
                borderRadius: BorderRadius.circular(24),
                scaleMultiplier: isTv ? 1.15 : 1.08,
                focusBorderColor: Colors.white,
                onCustomKeyEvent: (_, e) => onButtonKey(isTopRow: false, index: 1, event: e),
                onTap: onTogglePlayPause,
                child: Container(
                  padding: const EdgeInsets.all(6),
                  decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
                  child: Icon(
                    isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: isCompact ? 20 : 24,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _pipButton(
                focusNode: forwardFocusNode,
                icon: Icons.forward_10_rounded,
                size: isCompact ? 18 : 20,
                onTap: onSeekForward,
                onKey: (e) => onButtonKey(isTopRow: false, index: 2, event: e),
              ),
            ],
          ),
          LinearProgressIndicator(
            value: progress,
            minHeight: 2.5,
            backgroundColor: Colors.white24,
            valueColor: AlwaysStoppedAnimation<Color>(Theme.of(context).colorScheme.primary),
          ),
        ],
      ),
    );
  }

  Widget _pipButton({
    Key? widgetKey,
    required FocusNode focusNode,
    required IconData icon,
    required double size,
    required VoidCallback onTap,
    required KeyEventResult Function(KeyEvent event) onKey,
  }) {
    return TvFocusable(
      key: widgetKey,
      focusNode: focusNode,
      borderRadius: BorderRadius.circular(12),
      scaleMultiplier: 1.15,
      focusBorderColor: Colors.white,
      onCustomKeyEvent: (_, e) => onKey(e),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Icon(icon, color: Colors.white, size: size),
      ),
    );
  }
}
