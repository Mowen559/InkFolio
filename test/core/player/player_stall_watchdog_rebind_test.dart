import 'package:deepcloud_mobile/core/player/player_stall_watchdog.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PlayerStallWatchdog surface rebind grace period', () {
    test('suppresses buffering stall inside 4s grace window after rebind', () {
      final watchdog = PlayerStallWatchdog(
        hardStallThreshold: const Duration(milliseconds: 2500),
        surfaceRebindGrace: const Duration(seconds: 4),
      );
      final t0 = DateTime(2026, 12, 28, 10, 0, 0);
      watchdog.resetForNewEpisode(t0);
      watchdog.notifySurfaceRebind(t0);

      expect(watchdog.isInSurfaceRebindGrace(t0.add(const Duration(seconds: 2))), isTrue);

      final insideGrace = watchdog.evaluate(
        isBuffering: true,
        isPlaying: true,
        isInitialized: true,
        hasRenderedFirstFrame: true,
        isResolving: false,
        isRecovering: false,
        isSeeking: false,
        position: const Duration(minutes: 5),
        now: t0.add(const Duration(seconds: 3)),
      );
      expect(insideGrace, StallRecoveryAction.none);

      // Once grace expires, normal stall detection resumes
      expect(watchdog.isInSurfaceRebindGrace(t0.add(const Duration(seconds: 4))), isFalse);
      final afterGraceStart = watchdog.evaluate(
        isBuffering: true,
        isPlaying: true,
        isInitialized: true,
        hasRenderedFirstFrame: true,
        isResolving: false,
        isRecovering: false,
        isSeeking: false,
        position: const Duration(minutes: 5),
        now: t0.add(const Duration(seconds: 5)),
      );
      expect(afterGraceStart, StallRecoveryAction.none);

      final afterGraceStall = watchdog.evaluate(
        isBuffering: true,
        isPlaying: true,
        isInitialized: true,
        hasRenderedFirstFrame: true,
        isResolving: false,
        isRecovering: false,
        isSeeking: false,
        position: const Duration(minutes: 5),
        now: t0.add(const Duration(seconds: 8)),
      );
      expect(afterGraceStall, StallRecoveryAction.hardStallFailover);
    });

    test('syncExternalRebindTimestamp deduplicates same timestamp and ignores stale timestamps', () {
      final watchdog = PlayerStallWatchdog(
        surfaceRebindGrace: const Duration(seconds: 4),
      );
      final rebindAt = DateTime(2026, 12, 28, 10, 5, 0);

      watchdog.syncExternalRebindTimestamp(rebindAt, now: rebindAt.add(const Duration(seconds: 1)));
      expect(watchdog.isInSurfaceRebindGrace(rebindAt.add(const Duration(seconds: 2))), isTrue);

      // Stale timestamp (> 4s old) must not re-arm grace window
      final oldRebind = DateTime(2026, 12, 28, 10, 4, 0);
      watchdog.syncExternalRebindTimestamp(oldRebind, now: rebindAt.add(const Duration(seconds: 5)));
      expect(watchdog.isInSurfaceRebindGrace(rebindAt.add(const Duration(seconds: 5))), isFalse);
    });
  });
}
