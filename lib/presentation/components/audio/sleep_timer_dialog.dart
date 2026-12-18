import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/player/audio_service.dart';
import '../../../core/player/sleep_timer_service.dart';
import '../tv_focusable_card.dart';
import 'tv_sleep_settings.dart';

/// 音视频通用睡眠定时器设置弹窗 (支持预设分钟、自定义时长、+10分钟顺延与播完本集停止)
class SleepTimerDialog extends StatefulWidget {
  final AudioService? audio;
  final bool isVideo;
  final ValueChanged<String>? onStatusToast;

  const SleepTimerDialog({
    super.key,
    this.audio,
    this.isVideo = false,
    this.onStatusToast,
  });

  static Future<void> show(BuildContext context, AudioService audio) {
    return showUniversal(context, audio: audio, isVideo: false);
  }

  static Future<void> showUniversal(
    BuildContext context, {
    AudioService? audio,
    bool isVideo = false,
    ValueChanged<String>? onStatusToast,
  }) {
    if (DeviceProfile.isTv(context)) return showTvSleepSettings(context, onStatusToast);
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => SleepTimerDialog(
        audio: audio,
        isVideo: isVideo,
        onStatusToast: onStatusToast,
      ),
    );
  }

  @override
  State<SleepTimerDialog> createState() => _SleepTimerDialogState();
}

class _SleepTimerDialogState extends State<SleepTimerDialog> {
  final SleepTimerService _sleep = SleepTimerService.instance;

  @override
  void initState() {
    super.initState();
    _sleep.addListener(_onSleepChanged);
  }

  @override
  void dispose() {
    _sleep.removeListener(_onSleepChanged);
    super.dispose();
  }

  void _onSleepChanged() {
    if (mounted) setState(() {});
  }

  void _notify(String msg) {
    widget.onStatusToast?.call(msg);
  }

  Future<void> _promptCustomMinutes() async {
    final ctrl = TextEditingController();
    final mins = await showDialog<int>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('自定义睡眠定时'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          keyboardType: TextInputType.number,
          onSubmitted: (v) => Navigator.pop(ctx, int.tryParse(v.trim())),
          decoration: const InputDecoration(
            labelText: '输入倒计时分钟数 (1 ~ 240)',
            suffixText: '分钟',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, int.tryParse(ctrl.text.trim())),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    if (mins != null && mins > 0 && mounted) {
      final clamped = mins.clamp(1, 240);
      _sleep.startTimer(clamped);
      _notify('已设置 $clamped 分钟后自动暂停');
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceProfile.isTv(context);
    final remSec = _sleep.remainingSeconds;
    final remMins = _sleep.remainingMinutes;
    final stopAfterCurrent = _sleep.stopAfterCurrent;
    const options = [15, 30, 45, 60, 90];
    final maxH = (MediaQuery.sizeOf(context).height * 0.80).clamp(300.0, 600.0);

    return Focus(
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.escape ||
                event.logicalKey == LogicalKeyboardKey.goBack)) {
          Navigator.of(context).pop();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxH),
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.dividerColor.withAlpha(110),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Row(
                  children: [
                    Icon(Icons.bedtime_rounded, color: theme.colorScheme.primary, size: 22),
                    const SizedBox(width: 8),
                    Text(
                      widget.isVideo ? '视频睡眠定时关闭' : '睡眠定时关闭',
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    ),
                    const Spacer(),
                    if (_sleep.isActive)
                      TvFocusable(
                        borderRadius: BorderRadius.circular(10),
                        scaleMultiplier: 1.05,
                        onTap: () {
                          _sleep.cancel();
                          _notify('已取消睡眠定时');
                          Navigator.of(context).pop();
                        },
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          child: Text('关闭定时', style: TextStyle(color: Colors.redAccent, fontWeight: FontWeight.w600)),
                        ),
                      ),
                  ],
                ),
                if (remSec > 0) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primary.withAlpha(24),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.timer_rounded, size: 18, color: theme.colorScheme.primary),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '将在 ${_sleep.formattedRemaining} 后自动暂停',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                        TvFocusable(
                          borderRadius: BorderRadius.circular(12),
                          scaleMultiplier: 1.06,
                          onTap: () {
                            _sleep.addMinutes(10);
                            _notify('睡眠定时已顺延 10 分钟');
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: theme.colorScheme.primaryContainer,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Text(
                              '+10 分钟',
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.bold,
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                _buildOptionRow(
                  theme: theme,
                  isTv: isTv,
                  autoFocus: isTv,
                  icon: Icons.hourglass_bottom_rounded,
                  iconColor: stopAfterCurrent ? theme.colorScheme.primary : null,
                  title: widget.isVideo ? '播完当前集后自动暂停' : '播完当前曲目 / 章节后自动停止',
                  trailing: Switch(
                    value: stopAfterCurrent,
                    onChanged: null,
                  ),
                  onTap: () {
                    final next = !stopAfterCurrent;
                    _sleep.setStopAfterCurrent(next);
                    _notify(next ? '已开启播完当前内容后自动暂停' : '已关闭播完当前停止');
                    Navigator.of(context).pop();
                  },
                ),
                if (!widget.isVideo) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [1, 2, 3, 5].map((n) {
                      final active = _sleep.stopAfterChapters == n;
                      return ChoiceChip(
                        label: Text(n == 1 ? '播完本集' : '播完 $n 集'),
                        selected: active,
                        onSelected: (_) {
                          _sleep.setStopAfterChapters(n);
                          _notify('将在播完接下来 $n 集后自动停止');
                          Navigator.of(context).pop();
                        },
                      );
                    }).toList(),
                  ),
                ],
                const Divider(height: 12),
                ...options.map((mins) {
                  final isSelected = !stopAfterCurrent && remSec > 0 && remMins == mins;
                  return _buildOptionRow(
                    theme: theme,
                    isTv: isTv,
                    icon: Icons.timer_outlined,
                    iconColor: isSelected ? theme.colorScheme.primary : null,
                    title: '$mins 分钟后暂停',
                    isSelected: isSelected,
                    trailing: isSelected ? Icon(Icons.check_rounded, color: theme.colorScheme.primary) : null,
                    onTap: () {
                      _sleep.startTimer(mins);
                      _notify('已设置 $mins 分钟后自动暂停');
                      Navigator.of(context).pop();
                    },
                  );
                }),
                _buildOptionRow(
                  theme: theme,
                  isTv: isTv,
                  icon: Icons.edit_notifications_outlined,
                  title: '自定义倒计时时长...',
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: _promptCustomMinutes,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOptionRow({
    required ThemeData theme,
    required bool isTv,
    required IconData icon,
    required String title,
    required VoidCallback onTap,
    Color? iconColor,
    Widget? trailing,
    bool autoFocus = false,
    bool isSelected = false,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: TvFocusable(
        autoFocus: autoFocus,
        borderRadius: BorderRadius.circular(12),
        scaleMultiplier: isTv ? 1.02 : 1.01,
        onTap: onTap,
        builder: (_, isFocused) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: isFocused
                ? theme.colorScheme.primaryContainer.withAlpha(130)
                : (isSelected ? theme.colorScheme.primary.withAlpha(18) : Colors.transparent),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(icon, color: iconColor, size: 22),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: isSelected || isFocused ? FontWeight.w600 : FontWeight.normal,
                  ),
                ),
              ),
              if (trailing != null) trailing,
            ],
          ),
        ),
      ),
    );
  }
}
