import 'package:deepcloud_mobile/core/player/pip_restore_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PipRestoreGuard', () {
    test('detects surface seek(0) after PiP restore and recovers smoothly', () {
      final guard = PipRestoreGuard();
      final t0 = DateTime(2026, 11, 25, 23, 0, 0);
      guard.arm(const Duration(minutes: 12, seconds: 30), wasPlaying: true, now: t0);
      expect(guard.isArmed, isTrue);

      // Android widListener resets playback to 00:00 300ms after restore
      final d1 = guard.evaluatePosition(
        Duration.zero,
        currentUiPos: const Duration(minutes: 12, seconds: 30),
        duration: const Duration(minutes: 45),
        now: t0.add(const Duration(milliseconds: 300)),
      );
      expect(d1.action, PipPositionAction.recoverSeek);
      expect(d1.seekTarget!.inSeconds, greaterThanOrEqualTo(750));

      // Within cooldown window (200ms later), ignores transient 0s update without spamming seek
      final d2 = guard.evaluatePosition(
        const Duration(seconds: 1),
        currentUiPos: const Duration(minutes: 12, seconds: 30),
        duration: const Duration(minutes: 45),
        now: t0.add(const Duration(milliseconds: 500)),
      );
      expect(d2.action, PipPositionAction.ignoreTransient);

      // Engine catches up to target -> disarms and accepts normally
      final d3 = guard.evaluatePosition(
        const Duration(minutes: 12, seconds: 31),
        currentUiPos: const Duration(minutes: 12, seconds: 30),
        duration: const Duration(minutes: 45),
        now: t0.add(const Duration(seconds: 1)),
      );
      expect(d3.action, PipPositionAction.accept);
      expect(guard.isArmed, isFalse);
    });

    test('steady-state unexpected jump to 00:00 triggers auto-recovery seek', () {
      final guard = PipRestoreGuard();
      final t0 = DateTime(2026, 11, 25, 23, 1, 0);
      final decision = guard.evaluatePosition(
        const Duration(seconds: 1),
        currentUiPos: const Duration(minutes: 5),
        duration: const Duration(minutes: 30),
        now: t0,
      );
      expect(decision.action, PipPositionAction.recoverSeek);
      expect(decision.seekTarget, const Duration(minutes: 5));
      expect(guard.isArmed, isTrue);
    });

    test('user seeking to 00:00 is never fought by guard', () {
      final guard = PipRestoreGuard();
      final t0 = DateTime(2026, 11, 25, 23, 2, 0);
      guard.arm(const Duration(minutes: 10), wasPlaying: true, now: t0);
      guard.disarm();

      final decision = guard.evaluatePosition(
        Duration.zero,
        currentUiPos: const Duration(minutes: 10),
        isUserSeeking: true,
        now: t0.add(const Duration(milliseconds: 200)),
      );
      expect(decision.action, PipPositionAction.accept);
    });

    test('post-restore drift check recovers paused anchor and expires cleanly after window', () {
      final guard = PipRestoreGuard();
      final t0 = DateTime(2026, 11, 25, 23, 3, 0);
      guard.arm(const Duration(minutes: 4), wasPlaying: false, now: t0);

      final target = guard.checkPostRestoreDrift(
        Duration.zero,
        duration: const Duration(minutes: 20),
        now: t0.add(const Duration(milliseconds: 350)),
      );
      expect(target, const Duration(minutes: 4));

      // After 7s window expires, guard disarms so UI progress bar never stays stuck
      final expired = guard.evaluatePosition(
        const Duration(seconds: 8),
        currentUiPos: const Duration(minutes: 4),
        duration: const Duration(minutes: 20),
        now: t0.add(const Duration(seconds: 7)),
      );
      expect(expired.action, PipPositionAction.accept);
      expect(guard.isArmed, isFalse);
    });

    test('repeated PTS<=3s drop near same spot (ad discontinuity) suppresses seek loop', () {
      final guard = PipRestoreGuard();
      final t0 = DateTime(2026, 12, 17, 10, 20, 0);

      // 1st drop near 59:58 triggers single steady-state recovery seek
      final first = guard.evaluatePosition(
        const Duration(seconds: 1),
        currentUiPos: const Duration(seconds: 3598),
        duration: const Duration(seconds: 5400),
        now: t0,
      );
      expect(first.action, PipPositionAction.recoverSeek);

      // Recovers back near keyframe 59:54 -> disarms
      final recovered = guard.evaluatePosition(
        const Duration(seconds: 3595),
        currentUiPos: const Duration(seconds: 3598),
        duration: const Duration(seconds: 5400),
        now: t0.add(const Duration(seconds: 1)),
      );
      expect(recovered.action, PipPositionAction.accept);
      expect(guard.isArmed, isFalse);

      // 4.6s later hits the same ad PTS=0 again -> must suppress and accept (no infinite loop)
      final second = guard.evaluatePosition(
        const Duration(seconds: 1),
        currentUiPos: const Duration(seconds: 3598),
        duration: const Duration(seconds: 5400),
        now: t0.add(const Duration(milliseconds: 4600)),
      );
      expect(second.action, PipPositionAction.accept);
      expect(guard.isArmed, isFalse);

      // User seek clears suppression cleanly
      final manualSeek = guard.evaluatePosition(
        const Duration(seconds: 1),
        currentUiPos: const Duration(seconds: 3598),
        duration: const Duration(seconds: 5400),
        isUserSeeking: true,
        now: t0.add(const Duration(seconds: 5)),
      );
      expect(manualSeek.action, PipPositionAction.accept);
    });
  });
}
