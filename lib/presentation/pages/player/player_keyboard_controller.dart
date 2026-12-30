import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/tv_remote_key_mapper.dart';

/// 播放器键盘与 TV 遥控器快捷键控制中枢
///
/// 专职负责桌面键盘快捷键（空格/回车/方向键/D/F/Esc等）与大屏 TV 遥控器核心按键映射。
class PlayerKeyboardController {
  PlayerKeyboardController._();

  /// 处理按键事件并触发对应播放回调
  static void handleKeyEvent({
    required KeyEvent event,
    required bool showControls,
    required bool isPlaying,
    required Duration position,
    required Duration duration,
    required double currentVolume,
    required bool danmakuEnabled,
    required bool isFullscreen,
    required int currentEpIndex,
    required int totalEpisodes,
    required VoidCallback onWakeControls,
    required VoidCallback onPlayOrPause,
    required VoidCallback onPlay,
    required VoidCallback onPause,
    required VoidCallback onOpenEpisodeDrawer,
    required void Function(Duration target) onSeek,
    required void Function(int newEpIndex) onSwitchEpisode,
    required void Function(double newVolume) onVolumeChanged,
    required VoidCallback onToggleMute,
    required VoidCallback onToggleDanmaku,
    required void Function(bool fullscreen) onToggleFullscreen,
    required bool Function() onBackAction,
    required VoidCallback onTriggerBack,
    required void Function(String text, IconData? icon) showOsd,
    required VoidCallback startHideTimer,
    required VoidCallback cancelHideTimer,
  }) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return;
    final key = event.logicalKey;
    final isRepeat = event is KeyRepeatEvent;
    final isRepeatableKey = key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.mediaRewind ||
        key == LogicalKeyboardKey.mediaFastForward;
    if (isRepeat && !isRepeatableKey) return;

    // 1. 确定键 / 播放暂停 (遥控器 OK / Select / Enter / Space / MediaPlayPause)
    if (TvRemoteKeyMapper.isPlayPauseTrigger(key)) {
      if (!showControls) {
        onWakeControls();
        startHideTimer();
      } else {
        onPlayOrPause();
        showOsd(
          isPlaying ? '暂停' : '播放',
          isPlaying ? Icons.pause : Icons.play_arrow,
        );
        if (isPlaying) {
          cancelHideTimer();
        } else {
          startHideTimer();
        }
      }
    }
    // 2. 遥控器专属媒体按键
    else if (key == LogicalKeyboardKey.mediaPlay) {
      onPlay();
      showOsd('播放', Icons.play_arrow);
      startHideTimer();
    } else if (key == LogicalKeyboardKey.mediaPause) {
      onPause();
      showOsd('暂停', Icons.pause);
      cancelHideTimer();
    }
    // 3. 遥控器菜单键 (Menu / ContextMenu / Info) -> 直达剧集选集
    else if (TvRemoteKeyMapper.isMenuKey(key)) {
      if (totalEpisodes > 0) {
        onOpenEpisodeDrawer();
      }
    }
    // 4. 快退 10 秒 (ArrowLeft / MediaRewind)
    else if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.mediaRewind) {
      if (duration <= Duration.zero) return;
      final target = position - const Duration(seconds: 10);
      onSeek(target < Duration.zero ? Duration.zero : target);
      showOsd('快退 10 秒', Icons.fast_rewind);
      startHideTimer();
    }
    // 5. 快进 10 秒 (ArrowRight / MediaFastForward)
    else if (key == LogicalKeyboardKey.arrowRight || key == LogicalKeyboardKey.mediaFastForward) {
      if (duration <= Duration.zero) return;
      final target = position + const Duration(seconds: 10);
      onSeek(target > duration ? duration : target);
      showOsd('快进 10 秒', Icons.fast_forward);
      startHideTimer();
    }
    // 6. 上一集 / 下一集 (Bracket / MediaTrack / TV Channel+-)
    else if (TvRemoteKeyMapper.isPreviousEpisodeKey(key) &&
        currentEpIndex > 0) {
      onSwitchEpisode(currentEpIndex - 1);
    } else if (TvRemoteKeyMapper.isNextEpisodeKey(key) &&
        totalEpisodes > 0 &&
        currentEpIndex + 1 < totalEpisodes) {
      onSwitchEpisode(currentEpIndex + 1);
    }
    // 7. 音量增大 (ArrowUp)
    else if (key == LogicalKeyboardKey.arrowUp) {
      final newVol = (currentVolume + 10.0).clamp(0.0, 100.0);
      onVolumeChanged(newVol);
      showOsd('音量 ${newVol.toInt()}%', Icons.volume_up);
      startHideTimer();
    }
    // 8. 音量减小 (ArrowDown)
    else if (key == LogicalKeyboardKey.arrowDown) {
      final newVol = (currentVolume - 10.0).clamp(0.0, 100.0);
      onVolumeChanged(newVol);
      showOsd('音量 ${newVol.toInt()}%', newVol == 0 ? Icons.volume_off : Icons.volume_down);
      startHideTimer();
    }
    // 9. 功能热键 (M=静音, D=弹幕开关, F/F11=全屏)
    else if (key == LogicalKeyboardKey.keyM) {
      onToggleMute();
    } else if (key == LogicalKeyboardKey.keyD) {
      onToggleDanmaku();
    } else if (key == LogicalKeyboardKey.keyF || key == LogicalKeyboardKey.f11) {
      onToggleFullscreen(!isFullscreen);
    }
    // 10. 返回键分级防护 (Escape / GoBack / BrowserBack)
    else if (TvRemoteKeyMapper.isBackKey(key)) {
      final canExit = onBackAction();
      if (canExit) {
        onTriggerBack();
      }
    }
  }
}
