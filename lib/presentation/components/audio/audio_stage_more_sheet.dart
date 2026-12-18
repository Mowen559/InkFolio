import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/audio/audio_service.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/player/audio_sound_effect_service.dart';
import '../../../core/player/desktop_lyric_controller.dart';
import '../../../core/player/sleep_timer_service.dart';
import '../../pages/reader/reader_offline_actions.dart';
import '../../kernel/kernel_slot_action_runner.dart';
import '../../kernel/kernel_slot_bar.dart';
import '../tv_focusable_card.dart';
import 'audio_sound_effect_sheet.dart';
import 'desktop_lyric_settings_sheet.dart';
import 'lyric_match_sheet.dart';
import 'sleep_timer_dialog.dart';

/// 音频大舞台右下角“更多功能”收纳面板 (AudioStageMoreSheet)
///
/// 统一收纳原顶栏中的：离线缓存音轨、睡眠定时关闭、播放倍速，以及歌词匹配与时间校准。
class AudioStageMoreSheet extends StatelessWidget {
  final BuildContext hostContext;
  final AudioService audio;
  final AudioTrack track;

  const AudioStageMoreSheet({
    super.key,
    required this.hostContext,
    required this.audio,
    required this.track,
  });

  static Future<void> show(
    BuildContext context, {
    required AudioService audio,
    required AudioTrack track,
  }) {
    final isTv = DeviceProfile.isTv(context);
    if (isTv) {
      return showDialog<void>(
        context: context,
        builder: (_) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(24),
              child: AudioStageMoreSheet(
                hostContext: context,
                audio: audio,
                track: track,
              ),
            ),
          ),
        ),
      );
    }
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: AudioStageMoreSheet(
            hostContext: context,
            audio: audio,
            track: track,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);

    return ListenableBuilder(
      listenable: Listenable.merge([audio, SleepTimerService.instance, DesktopLyricController.instance]),
      builder: (context, _) {
        final sleep = SleepTimerService.instance;
        final sleepLabel = sleep.stopAfterChapters > 1
            ? '播完接下来 ${sleep.stopAfterChapters} 集后自动停止'
            : (sleep.stopAfterCurrent
                ? '播完当前曲目后自动停止'
                : (sleep.remainingSeconds > 0 ? '剩余 ${sleep.formattedRemaining} 后暂停' : '未开启'));
        final lyricLabel = track.lyricSource ?? (audio.parsedLyrics.isNotEmpty ? '已加载歌词' : '搜索在线歌词 / 导入本地 LRC');

        return Focus(
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent &&
                (event.logicalKey == LogicalKeyboardKey.escape ||
                    event.logicalKey == LogicalKeyboardKey.goBack ||
                    event.logicalKey == LogicalKeyboardKey.contextMenu)) {
              Navigator.of(context).pop();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surface,
              borderRadius: isTv
                  ? BorderRadius.circular(24)
                  : const BorderRadius.vertical(top: Radius.circular(24)),
            ),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!isTv)
                      Center(
                        child: Container(
                          width: 36,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: theme.dividerColor.withAlpha(110),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                    Row(
                      children: [
                        Icon(Icons.tune_rounded, color: theme.colorScheme.primary, size: 20),
                        const SizedBox(width: 8),
                        const Text('播放与音频工具', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.bold)),
                        const Spacer(),
                        TvFocusable(
                          borderRadius: BorderRadius.circular(16),
                          scaleMultiplier: 1.1,
                          onTap: () => Navigator.of(context).pop(),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(Icons.close_rounded, size: 20),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    _ActionTile(
                      key: const Key('audio_more_download'),
                      autoFocus: isTv,
                      icon: Icons.download_for_offline_outlined,
                      title: '离线缓存当前音轨',
                      subtitle: '下载保存至本地离线缓存库，支持断网收听',
                      onTap: () {
                        Navigator.of(context).pop();
                        if (hostContext.mounted) {
                          ReaderOfflineActions.cacheAudioTrack(hostContext, track);
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    _ActionTile(
                      key: const Key('audio_more_sleep_timer'),
                      icon: sleep.isActive ? Icons.timer_rounded : Icons.timer_outlined,
                      iconColor: sleep.isActive ? Colors.amber.shade700 : null,
                      title: '睡眠定时关闭',
                      subtitle: sleepLabel,
                      onTap: () {
                        Navigator.of(context).pop();
                        if (hostContext.mounted) {
                          SleepTimerDialog.show(hostContext, audio);
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    _ActionTile(
                      key: const Key('audio_more_sound_effect'),
                      icon: Icons.equalizer_rounded,
                      iconColor: AudioSoundEffectService.instance.config.hasAnyActive
                          ? theme.colorScheme.primary
                          : null,
                      title: '声音调节器（音效 / 均衡器）',
                      subtitle: AudioSoundEffectService.instance.config.hasAnyActive
                          ? '已开启音效调节'
                          : '10 段均衡器 · 音调升降',
                      onTap: () {
                        Navigator.of(context).pop();
                        if (hostContext.mounted) {
                          AudioSoundEffectSheet.show(hostContext);
                        }
                      },
                    ),
                    const SizedBox(height: 8),
                    _ActionTile(
                      key: const Key('audio_more_lyric_match'),
                      icon: Icons.lyrics_outlined,
                      title: '歌词匹配与时间校准',
                      subtitle: lyricLabel,
                      onTap: () {
                        Navigator.of(context).pop();
                        if (hostContext.mounted) {
                          LyricMatchSheet.show(hostContext, audio);
                        }
                      },
                    ),
                    if (DesktopLyricController.isDesktopSupported) ...[
                      const SizedBox(height: 8),
                      _ActionTile(
                        key: const Key('audio_more_desktop_lyric'),
                        icon: Icons.subtitles_rounded,
                        iconColor: DesktopLyricController.instance.isEnabled
                            ? theme.colorScheme.primary
                            : null,
                        title: DesktopLyricController.isWindowsTaskbarMode ? '任务栏歌词' : '桌面悬浮歌词',
                        subtitle: DesktopLyricController.instance.isEnabled
                            ? (DesktopLyricController.instance.isLocked
                                ? (DesktopLyricController.isWindowsTaskbarMode ? '已开启（已固定位置）' : '已开启（已锁定穿透）')
                                : (DesktopLyricController.isWindowsTaskbarMode ? '已开启（可沿任务栏拖动）' : '已开启（可拖拽定位）'))
                            : (DesktopLyricController.isWindowsTaskbarMode ? '嵌入任务栏 · 支持上一首/暂停/下一首' : '独立置顶半透明歌词条'),
                        onTap: () {
                          Navigator.of(context).pop();
                          if (hostContext.mounted) {
                            DesktopLyricSettingsSheet.show(hostContext);
                          }
                        },
                      ),
                    ],
                    KernelSlotBar(
                      slotName: 'player.moreMenu',
                      evalContext: const {'mediaType': 'audio'},
                      onInvokeSlot: (slot) {
                        Navigator.of(context).pop();
                        if (hostContext.mounted) runKernelSlotActions(hostContext, slot);
                      },
                      itemBuilder: (_, slot, icon, onTap) => Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: _ActionTile(
                          key: ValueKey('audio_slot_${slot.uniqueKey}'),
                          icon: icon,
                          title: slot.label.isNotEmpty ? slot.label : slot.id,
                          onTap: onTap,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Icon(Icons.speed_rounded, size: 18, color: theme.colorScheme.primary),
                        const SizedBox(width: 6),
                        const Text('播放倍速', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                        const SizedBox(width: 8),
                        Text(
                          '${audio.playbackRate.toStringAsFixed(2)}x',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                            color: theme.colorScheme.primary,
                          ),
                        ),
                        const Spacer(),
                        if ((audio.playbackRate - 1.0).abs() >= 0.01)
                          TextButton(
                            onPressed: () => audio.setPlaybackRate(1.0),
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: const Text('重置 1.0x', style: TextStyle(fontSize: 12)),
                          ),
                      ],
                    ),
                    Slider(
                      key: const Key('audio_speed_slider'),
                      min: 0.5,
                      max: 3.0,
                      divisions: 250,
                      value: audio.playbackRate.clamp(0.5, 3.0),
                      onChanged: (v) => audio.setPlaybackRate((v * 100).round() / 100),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('0.5x', style: TextStyle(fontSize: 11, color: theme.hintColor)),
                          Text('1.0x', style: TextStyle(fontSize: 11, color: theme.hintColor)),
                          Text('3.0x', style: TextStyle(fontSize: 11, color: theme.hintColor)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ActionTile extends StatelessWidget {
  final IconData icon;
  final Color? iconColor;
  final String title;
  final String subtitle;
  final bool autoFocus;
  final VoidCallback onTap;

  const _ActionTile({
    super.key,
    required this.icon,
    this.iconColor,
    required this.title,
    this.subtitle = '',
    this.autoFocus = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);

    return TvFocusable(
      autoFocus: autoFocus,
      borderRadius: BorderRadius.circular(14),
      scaleMultiplier: isTv ? 1.02 : 1.01,
      onTap: onTap,
      builder: (_, isFocused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: isFocused
              ? theme.colorScheme.primaryContainer.withAlpha(135)
              : theme.colorScheme.surfaceContainerHighest.withAlpha(90),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          children: [
            Icon(icon, size: 22, color: iconColor ?? theme.colorScheme.primary),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600)),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: theme.hintColor),
                    ),
                  ],
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: theme.hintColor),
          ],
        ),
      ),
    );
  }
}
