import 'package:flutter/material.dart';
import '../../core/audio/audio_service.dart';
import '../../core/player/floating_overlay_focus_bridge.dart';
import '../../core/player/video_pip_manager.dart';
import '../pages/audio_stage_page.dart';
import 'tv_focusable_card.dart';

/// 顶栏活跃音频 / 视频应用内小窗快捷控制区 (TitleBarMediaActions)
///
/// 在 TV 与桌面端提供直观可达的焦点入口，用于直达全屏音乐舞台或切入悬浮控制条/视频小窗。
class TitleBarMediaActions extends StatelessWidget {
  final bool isTv;
  final bool onHero;

  const TitleBarMediaActions({
    super.key,
    required this.isTv,
    this.onHero = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final iconColor = onHero
        ? Colors.white.withOpacity(0.95)
        : (isDark ? Colors.white.withOpacity(0.85) : const Color(0xFF334155));

    return ListenableBuilder(
      listenable: Listenable.merge([
        GlobalAudioService.instance,
        VideoPipManager.instance,
      ]),
      builder: (context, _) {
        final audio = GlobalAudioService.instance;
        final pipActive = VideoPipManager.instance.hasActivePip;
        final audioActive = audio.currentTrack != null;
        if (!pipActive && !audioActive) return const SizedBox.shrink();

        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (pipActive)
              _buildAction(
                key: const Key('titlebar_pip_focus_btn'),
                icon: Icons.picture_in_picture_alt_rounded,
                tooltip: '操控视频小窗',
                iconColor: iconColor,
                onTap: () => FloatingOverlayFocusBridge.instance.focusVideoPip(),
              ),
            if (audioActive && isTv && !audio.isStageOpen)
              _buildAction(
                key: const Key('titlebar_audio_focus_btn'),
                icon: Icons.branding_watermark_rounded,
                tooltip: '遥控悬浮音频条',
                iconColor: iconColor,
                onTap: () => FloatingOverlayFocusBridge.instance.focusAudioBar(),
              ),
            if (audioActive)
              _buildAction(
                key: const Key('titlebar_audio_stage_btn'),
                icon: audio.isPlaying ? Icons.music_note_rounded : Icons.graphic_eq_rounded,
                tooltip: '正在播放: ${audio.currentTrack!.title}',
                iconColor: iconColor,
                onLongPress: () => FloatingOverlayFocusBridge.instance.focusAudioBar(),
                onTap: () {
                  FloatingOverlayFocusBridge.instance.releaseToPageFocus();
                  audio.isStageOpen = true;
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => const AudioStagePage(),
                      fullscreenDialog: true,
                      settings: const RouteSettings(name: '/audio_stage'),
                    ),
                  ).whenComplete(() {
                    audio.isStageOpen = false;
                  });
                },
              ),
          ],
        );
      },
    );
  }

  Widget _buildAction({
    Key? key,
    required IconData icon,
    required String tooltip,
    required Color iconColor,
    required VoidCallback onTap,
    VoidCallback? onLongPress,
  }) {
    return TvFocusable(
      key: key,
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: BorderRadius.circular(16),
      scaleMultiplier: isTv ? 1.15 : 1.05,
      showFocusBorder: isTv,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Tooltip(
          message: tooltip,
          child: SizedBox(
            width: 32,
            height: 32,
            child: Icon(icon, size: 16, color: iconColor),
          ),
        ),
      ),
    );
  }
}
