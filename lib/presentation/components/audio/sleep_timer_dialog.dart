import 'package:flutter/material.dart';
import '../../../core/player/audio_service.dart';
import '../../../core/player/sleep_timer_service.dart';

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
          decoration: const InputDecoration(
            labelText: '输入倒计时分钟数 (1 ~ 240)',
            suffixText: '分钟',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () {
              final v = int.tryParse(ctrl.text.trim());
              Navigator.pop(ctx, v);
            },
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
    final remSec = _sleep.remainingSeconds;
    final remMins = _sleep.remainingMinutes;
    final stopAfterCurrent = _sleep.stopAfterCurrent;
    const options = [15, 30, 45, 60, 90];
    final maxH = (MediaQuery.sizeOf(context).height * 0.80).clamp(300.0, 600.0);

    return ConstrainedBox(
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
                    TextButton(
                      onPressed: () {
                        _sleep.cancel();
                        _notify('已取消睡眠定时');
                        Navigator.of(context).pop();
                      },
                      child: const Text('关闭定时', style: TextStyle(color: Colors.redAccent)),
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
                      FilledButton.tonal(
                        style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                        onPressed: () {
                          _sleep.addMinutes(10);
                          _notify('睡眠定时已顺延 10 分钟');
                        },
                        child: const Text('+10 分钟'),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                secondary: Icon(
                  Icons.hourglass_bottom_rounded,
                  color: stopAfterCurrent ? theme.colorScheme.primary : null,
                ),
                title: Text(widget.isVideo ? '播完当前集后自动暂停' : '播完当前曲目 / 章节后自动停止'),
                value: stopAfterCurrent,
                onChanged: (val) {
                  _sleep.setStopAfterCurrent(val);
                  _notify(val ? '已开启播完当前内容后自动暂停' : '已关闭播完当前停止');
                  Navigator.of(context).pop();
                },
              ),
              const Divider(height: 12),
              ...options.map((mins) {
                final isSelected = !stopAfterCurrent && remSec > 0 && remMins == mins;
                return ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(
                    Icons.timer_outlined,
                    color: isSelected ? theme.colorScheme.primary : null,
                  ),
                  title: Text('$mins 分钟后暂停'),
                  trailing: isSelected ? Icon(Icons.check_rounded, color: theme.colorScheme.primary) : null,
                  onTap: () {
                    _sleep.startTimer(mins);
                    _notify('已设置 $mins 分钟后自动暂停');
                    Navigator.of(context).pop();
                  },
                );
              }),
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.edit_notifications_outlined),
                title: const Text('自定义倒计时时长...'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _promptCustomMinutes,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
