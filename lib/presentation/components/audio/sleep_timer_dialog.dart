import 'package:flutter/material.dart';
import '../../../core/player/audio_service.dart';

/// 睡眠定时器设置弹窗 (含播完本集自动停止)
class SleepTimerDialog extends StatelessWidget {
  final AudioService audio;

  const SleepTimerDialog({super.key, required this.audio});

  static Future<void> show(BuildContext context, AudioService audio) {
    return showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (_) => SleepTimerDialog(audio: audio),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final remaining = audio.sleepMinutesRemaining;
    final stopAfterCurrent = audio.stopAfterCurrent;
    final options = [0, 15, 30, 45, 60, 90];

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: theme.dividerColor.withOpacity(0.4),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const Text(
              '定时停止听书',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),

            // 专有：播完本集停止选项
            SwitchListTile(
              secondary: Icon(
                Icons.hourglass_bottom_rounded,
                color: stopAfterCurrent ? theme.colorScheme.primary : null,
              ),
              title: const Text('播完当前集后自动停止'),
              value: stopAfterCurrent,
              onChanged: (val) {
                audio.setStopAfterCurrent(val);
                Navigator.of(context).pop();
              },
            ),
            const Divider(height: 1),

            ...options.map((mins) {
              final isSelected = !stopAfterCurrent && remaining == mins;
              final label = mins == 0 ? '不开启倒计时' : '$mins 分钟后停止';

              return ListTile(
                leading: Icon(
                  mins == 0 ? Icons.timer_off_outlined : Icons.timer_outlined,
                  color: isSelected ? theme.colorScheme.primary : null,
                ),
                title: Text(label),
                trailing: isSelected
                    ? Icon(Icons.check, color: theme.colorScheme.primary)
                    : null,
                onTap: () {
                  audio.setStopAfterCurrent(false);
                  audio.setSleepTimer(mins);
                  Navigator.of(context).pop();
                },
              );
            }),
          ],
        ),
      ),
    );
  }
}
