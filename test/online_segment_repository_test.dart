import 'package:deepcloud_mobile/core/player/external_media_config.dart';
import 'package:deepcloud_mobile/core/player/online_segment_repository.dart';
import 'package:deepcloud_mobile/core/player/online_skip_countdown.dart';
import 'package:deepcloud_mobile/core/player/player_skip_intro_outro.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const activeCfg = ExternalMediaIntegrationConfig(
    tmdbSkipEnabled: true,
    tmdbReadAccessToken: 'user-token',
    enableTheIntroDb: true,
    enableIntroDbApp: false,
  );

  test('default disabled config performs zero network calls', () async {
    var calls = 0;
    final repo = OnlineSegmentRepository(
      customFetcher: (_) async {
        calls++;
        return const OnlineSegmentQueryResult(statusCode: 200, body: {});
      },
    );
    final result = await repo.fetchSegments(
      config: const ExternalMediaIntegrationConfig(),
      tmdbId: 123,
      isMovie: false,
      season: 1,
      episode: 1,
      duration: const Duration(minutes: 40),
    );
    expect(result, isEmpty);
    expect(calls, 0);
  });

  test('HTTP 500 is never negative-cached while 200 hit is cached for 7 days', () async {
    var calls = 0;
    var status = 500;
    var now = DateTime(2026, 12, 23, 12, 0, 0);
    final repo = OnlineSegmentRepository(
      clock: () => now,
      customFetcher: (_) async {
        calls++;
        if (status == 500) {
          return const OnlineSegmentQueryResult(statusCode: 500);
        }
        return const OnlineSegmentQueryResult(
          statusCode: 200,
          body: {
            'type': 'tv',
            'season': 1,
            'episode': 2,
            'intro': {'start_ms': 0, 'end_ms': 90000},
          },
        );
      },
    );

    final first = await repo.fetchSegments(
      config: activeCfg,
      tmdbId: 42,
      isMovie: false,
      season: 1,
      episode: 2,
      duration: const Duration(minutes: 40),
    );
    expect(first, isEmpty);
    expect(calls, 1);

    // Retry immediately after 500 should hit upstream again.
    status = 200;
    final second = await repo.fetchSegments(
      config: activeCfg,
      tmdbId: 42,
      isMovie: false,
      season: 1,
      episode: 2,
      duration: const Duration(minutes: 40),
    );
    expect(second.length, 1);
    expect(second.first.end, const Duration(seconds: 90));
    expect(calls, 2);

    // Within 7 days, cache serves without calling upstream.
    now = now.add(const Duration(days: 3));
    final cached = await repo.fetchSegments(
      config: activeCfg,
      tmdbId: 42,
      isMovie: false,
      season: 1,
      episode: 2,
      duration: const Duration(minutes: 40),
    );
    expect(cached.length, 1);
    expect(calls, 2);
  });

  test('HTTP 429 enforces host-level Retry-After cooldown', () async {
    var calls = 0;
    var now = DateTime(2026, 12, 23, 12, 0, 0);
    final repo = OnlineSegmentRepository(
      clock: () => now,
      customFetcher: (_) async {
        calls++;
        return const OnlineSegmentQueryResult(statusCode: 429, retryAfterSeconds: 120);
      },
    );
    await repo.fetchSegments(
      config: activeCfg,
      tmdbId: 100,
      isMovie: true,
      duration: const Duration(minutes: 100),
    );
    expect(calls, 1);

    // Inside cooldown window: skipped.
    now = now.add(const Duration(seconds: 60));
    await repo.fetchSegments(
      config: activeCfg,
      tmdbId: 101,
      isMovie: true,
      duration: const Duration(minutes: 100),
    );
    expect(calls, 1);

    // After cooldown window: allowed again.
    now = now.add(const Duration(seconds: 70));
    await repo.fetchSegments(
      config: activeCfg,
      tmdbId: 101,
      isMovie: true,
      duration: const Duration(minutes: 100),
    );
    expect(calls, 2);
  });

  test('manual skip rule takes strict precedence and 5s countdown cancel suppresses repeat', () {
    final ctrl = OnlineSkipCountdownController();
    ctrl.setSegments(const [
      OnlineSkipSegment(
        kind: OnlineSegmentKind.intro,
        start: Duration(seconds: 0),
        end: Duration(seconds: 80),
        provider: 'theintrodb',
      ),
    ]);

    const manual = SeriesSkipRule(
      seriesKey: 'k',
      seriesName: 'Test',
      introSeconds: 90,
      updatedAt: 1,
    );
    final base = DateTime(2026, 12, 23, 12, 0, 0);

    // Manual intro suppresses online intro countdown.
    ctrl.evaluateTick(
      position: const Duration(seconds: 10),
      manualRule: manual,
      hasResumeConflict: false,
      isUserSeeking: false,
      now: base,
    );
    expect(ctrl.activeState, isNull);

    // Without manual rule, countdown starts at 5s and canceling prevents repeat.
    ctrl.evaluateTick(
      position: const Duration(seconds: 10),
      manualRule: null,
      hasResumeConflict: false,
      isUserSeeking: false,
      now: base,
    );
    expect(ctrl.activeState?.secondsLeft, 5);
    ctrl.cancelActive();
    expect(ctrl.activeState, isNull);

    ctrl.evaluateTick(
      position: const Duration(seconds: 15),
      manualRule: null,
      hasResumeConflict: false,
      isUserSeeking: false,
      now: base.add(const Duration(seconds: 5)),
    );
    expect(ctrl.activeState, isNull);
  });
}
