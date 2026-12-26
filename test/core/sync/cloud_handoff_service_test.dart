import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/sync/cloud_handoff_service.dart';

void main() {
  setUp(() => CloudHandoffService.instance.resetThrottleForTesting());

  test('throttles playback reports to 60s default & >=10s delta, force flushes immediately', () async {
    final sent = <int>[];
    Future<void> upload(Map<String, dynamic> p) async => sent.add(p['positionSeconds'] as int);
    Future<void> save(String k, String v) async {}

    final svc = CloudHandoffService.instance;
    await svc.reportPlaybackPointer(
      seriesTitle: 'S', episodeTitle: 'E1', ruleTitle: 'R',
      positionSeconds: 10, durationSeconds: 1000, videoUrl: 'https://v/1.m3u8',
      nowMsOverride: 1000, loggedInOverride: true, e2eeEnabledOverride: true, uploaderOverride: upload, localSaveOverride: save,
    );
    expect(sent, [10]);

    // Within 60s -> skipped
    await svc.reportPlaybackPointer(
      seriesTitle: 'S', episodeTitle: 'E1', ruleTitle: 'R',
      positionSeconds: 30, durationSeconds: 1000, videoUrl: 'https://v/1.m3u8',
      nowMsOverride: 30000, loggedInOverride: true, e2eeEnabledOverride: true, uploaderOverride: upload, localSaveOverride: save,
    );
    expect(sent, [10]);

    // After 60s but delta < 10s -> skipped
    await svc.reportPlaybackPointer(
      seriesTitle: 'S', episodeTitle: 'E1', ruleTitle: 'R',
      positionSeconds: 15, durationSeconds: 1000, videoUrl: 'https://v/1.m3u8',
      nowMsOverride: 70000, loggedInOverride: true, e2eeEnabledOverride: true, uploaderOverride: upload, localSaveOverride: save,
    );
    expect(sent, [10]);

    // After 60s and delta >= 10s -> sent
    await svc.reportPlaybackPointer(
      seriesTitle: 'S', episodeTitle: 'E1', ruleTitle: 'R',
      positionSeconds: 70, durationSeconds: 1000, videoUrl: 'https://v/1.m3u8',
      nowMsOverride: 70000, loggedInOverride: true, e2eeEnabledOverride: true, uploaderOverride: upload, localSaveOverride: save,
    );
    expect(sent, [10, 70]);

    // Pause/exit force=true bypasses interval
    await svc.reportPlaybackPointer(
      seriesTitle: 'S', episodeTitle: 'E1', ruleTitle: 'R',
      positionSeconds: 72, durationSeconds: 1000, videoUrl: 'https://v/1.m3u8',
      force: true, nowMsOverride: 72000, loggedInOverride: true, e2eeEnabledOverride: true, uploaderOverride: upload, localSaveOverride: save,
    );
    expect(sent, [10, 70, 72]);
  });

  test('coalesces concurrent updates into single latestSlot and backs off silently on error', () async {
    final gate = Completer<void>();
    final sent = <int>[];
    final svc = CloudHandoffService.instance;

    final first = svc.reportPlaybackPointer(
      seriesTitle: 'S', episodeTitle: 'E1', ruleTitle: 'R',
      positionSeconds: 20, durationSeconds: 1000, videoUrl: 'https://v/1.m3u8',
      nowMsOverride: 1000, loggedInOverride: true, e2eeEnabledOverride: true, localSaveOverride: (_, __) async {},
      uploaderOverride: (p) async {
        sent.add(p['positionSeconds'] as int);
        if (sent.length == 1) await gate.future;
      },
    );
    await svc.reportPlaybackPointer(
      seriesTitle: 'S', episodeTitle: 'E1', ruleTitle: 'R',
      positionSeconds: 40, durationSeconds: 1000, videoUrl: 'https://v/1.m3u8',
      force: true, nowMsOverride: 2000, loggedInOverride: true, e2eeEnabledOverride: true, localSaveOverride: (_, __) async {},
      uploaderOverride: (p) async => sent.add(p['positionSeconds'] as int),
    );
    await svc.reportPlaybackPointer(
      seriesTitle: 'S', episodeTitle: 'E1', ruleTitle: 'R',
      positionSeconds: 60, durationSeconds: 1000, videoUrl: 'https://v/1.m3u8',
      force: true, nowMsOverride: 3000, loggedInOverride: true, e2eeEnabledOverride: true, localSaveOverride: (_, __) async {},
      uploaderOverride: (p) async => sent.add(p['positionSeconds'] as int),
    );
    gate.complete();
    await first;
    // Intermediate 40 was overwritten by latestSlot 60!
    expect(sent, [20, 60]);

    // Consecutive failure triggers silent backoff without throwing
    await svc.reportPlaybackPointer(
      seriesTitle: 'S', episodeTitle: 'E1', ruleTitle: 'R',
      positionSeconds: 100, durationSeconds: 1000, videoUrl: 'https://v/1.m3u8',
      force: true, nowMsOverride: 100000, loggedInOverride: true, e2eeEnabledOverride: true, localSaveOverride: (_, __) async {},
      uploaderOverride: (_) async => throw Exception('offline'),
    );
    expect(svc.consecutiveFailures, 1);
  });

  test('blocks plaintext cloud handoff upload when E2EE toggle is OFF while saving locally', () async {
    var savedLocal = false;
    var uploaded = false;
    await CloudHandoffService.instance.reportPlaybackPointer(
      seriesTitle: 'SecretShow', episodeTitle: 'E1', ruleTitle: 'R',
      positionSeconds: 60, durationSeconds: 1000, videoUrl: 'https://secret.example/v.m3u8?token=xyz',
      force: true, nowMsOverride: 1000, loggedInOverride: true, e2eeEnabledOverride: false,
      localSaveOverride: (k, v) async => savedLocal = k == 'last_active_playback_pointer',
      uploaderOverride: (_) async => uploaded = true,
    );
    expect(savedLocal, isTrue);
    expect(uploaded, isFalse);
  });
}
