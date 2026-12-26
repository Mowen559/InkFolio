import 'package:flutter/material.dart';
import '../../../core/player/online_segment_repository.dart';
import '../../../core/player/online_skip_countdown.dart';

/// 5-second cancelable skip countdown banner shown for online-matched segments.
class PlayerSkipCountdownBanner extends StatelessWidget {
  final OnlineSkipCountdownState state;
  final VoidCallback onSkipNow;
  final VoidCallback onCancel;

  const PlayerSkipCountdownBanner({
    super.key,
    required this.state,
    required this.onSkipNow,
    required this.onCancel,
  });

  static String _labelForKind(OnlineSegmentKind kind) {
    return switch (kind) {
      OnlineSegmentKind.recap => '回顾',
      OnlineSegmentKind.intro => '片头',
      OnlineSegmentKind.outro => '片尾',
      OnlineSegmentKind.credits => '演职表',
      OnlineSegmentKind.preview => '预告',
    };
  }

  @override
  Widget build(BuildContext context) {
    final label = _labelForKind(state.segment.kind);
    return Material(
      color: Colors.black.withAlpha(205),
      shape: StadiumBorder(
        side: BorderSide(color: Colors.amberAccent.withAlpha(160), width: 1),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 5, 6, 5),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.fast_forward_rounded, size: 15, color: Colors.amberAccent),
            const SizedBox(width: 6),
            Text(
              '${state.secondsLeft}s 后跳过$label',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 8),
            TextButton(
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                minimumSize: const Size(0, 26),
              ),
              onPressed: onSkipNow,
              child: const Text('立即跳过', style: TextStyle(color: Colors.amberAccent, fontSize: 12)),
            ),
            IconButton(
              tooltip: '取消跳过',
              icon: const Icon(Icons.close_rounded, size: 16, color: Colors.white70),
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
              onPressed: onCancel,
            ),
          ],
        ),
      ),
    );
  }
}
