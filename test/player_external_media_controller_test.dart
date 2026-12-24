import 'package:deepcloud_mobile/core/player/external_media_config.dart';
import 'package:deepcloud_mobile/core/player/online_segment_repository.dart';
import 'package:deepcloud_mobile/core/player/player_external_media_controller.dart';
import 'package:deepcloud_mobile/core/player/player_skip_intro_outro.dart';
import 'package:deepcloud_mobile/core/sync/trakt_models.dart';
import 'package:deepcloud_mobile/core/sync/trakt_outbox_store.dart';
import 'package:deepcloud_mobile/core/sync/trakt_sync_coordinator.dart';
import 'package:deepcloud_mobile/core/toolkits/tmdb_models.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTraktTransport implements TraktHistoryTransport {
  int submits = 0;

  @override
  Future<bool> isAlreadyWatched({
    required ExternalMediaIntegrationConfig config,
    required TraktSession session,
    required TraktWatchedOp op,
  }) async =>
      false;

  @override
  Future<bool> submitWatched({
    required ExternalMediaIntegrationConfig config,
    required TraktSession session,
    required TraktWatchedOp op,
  }) async {
    submits++;
    return true;
  }
}

void main() {
  test('parseMediaIdentity handles Chinese and English season/episode formats', () {
    final tvCn = PlayerExternalMediaController.parseMediaIdentity(
      seriesTitle: '三体 第一季 (2023) [1080P]',
      episodeTitle: '第03集',
      hasMultipleEpisodes: true,
    );
    expect(tvCn.isMovie, isFalse);
    expect(tvCn.season, 1);
    expect(tvCn.episode, 3);
    expect(tvCn.year, 2023);
    expect(tvCn.queryTitle, '三体');

    final tvEn = PlayerExternalMediaController.parseMediaIdentity(
      seriesTitle: 'Example Show S02',
      episodeTitle: 'E07',
      hasMultipleEpisodes: true,
    );
    expect(tvEn.isMovie, isFalse);
    expect(tvEn.season, 2);
    expect(tvEn.episode, 7);

    final movie = PlayerExternalMediaController.parseMediaIdentity(
      seriesTitle: 'Interstellar (2014) 4K',
      episodeTitle: '正片',
      hasMultipleEpisodes: false,
    );
    expect(movie.isMovie, isTrue);
    expect(movie.year, 2014);
  });

  test('controller reuses TmdbConfig, stays silent when disabled, and drives countdown + 85% trakt enqueue', () async {
    var searchCalls = 0;
    final repo = OnlineSegmentRepository(
      customFetcher: (_) async => const OnlineSegmentQueryResult(
        statusCode: 200,
        body: {
          'type': 'tv',
          'season': 1,
          'episode': 2,
          'intro': {'start_ms': 0, 'end_ms': 75000},
        },
      ),
    );
    final backing = <String, String>{};
    final store = TraktOutboxStore(
      reader: (k) async => backing[k],
      writer: (k, v) async => backing[k] = v,
      cleaner: (k) async => backing.remove(k),
    );
    await store.saveSession(const TraktSession(accessToken: 'tok'));
    final transport = _FakeTraktTransport();
    final trakt = TraktSyncCoordinator(store: store, transport: transport, nowMs: () => 1000);

    final ctrl = PlayerExternalMediaController(
      tmdbSearcher: ({required title, year, required preferMovie, required tmdbConfig}) async {
        searchCalls++;
        return ResolvedTmdbMatch(tmdbId: 555, isMovie: preferMovie, title: title, year: year);
      },
      segmentRepo: repo,
      traktCoordinator: trakt,
    );

    // Disabled config -> zero TMDB lookups.
    await ctrl.prepareForEpisode(
      seriesTitle: 'Test Show',
      episodeTitle: '第02集',
      hasMultipleEpisodes: true,
      duration: const Duration(minutes: 40),
      configOverride: const ExternalMediaIntegrationConfig(),
      tmdbConfigOverride: const TmdbConfig(),
    );
    expect(searchCalls, 0);

    // Enabled config + v3 API key from TmdbToolkitService -> works seamlessly.
    const enabledCfg = ExternalMediaIntegrationConfig(
      tmdbSkipEnabled: true,
      enableTheIntroDb: true,
      traktEnabled: true,
      traktClientId: 'cid',
    );
    await ctrl.prepareForEpisode(
      seriesTitle: 'Test Show',
      episodeTitle: '第02集',
      hasMultipleEpisodes: true,
      duration: const Duration(minutes: 40),
      configOverride: enabledCfg,
      tmdbConfigOverride: const TmdbConfig(apiKey: 'v3-api-key'),
    );
    expect(searchCalls, 1);

    final base = DateTime(2026, 12, 23, 12, 0, 0);
    const manual = SeriesSkipRule(seriesKey: 'k', seriesName: 'Test Show', introSeconds: 60, updatedAt: 1);
    ctrl.onProgressTick(
      position: const Duration(seconds: 5),
      duration: const Duration(minutes: 40),
      manualRule: manual,
      hasResumeConflict: false,
      isUserSeeking: false,
      now: base,
    );
    expect(ctrl.countdownState.value, isNull);

    Duration? seek;
    for (var i = 0; i <= 5; i++) {
      seek = ctrl.onProgressTick(
        position: Duration(seconds: 5 + i),
        duration: const Duration(minutes: 40),
        manualRule: null,
        hasResumeConflict: false,
        isUserSeeking: false,
        now: base.add(Duration(seconds: i)),
      );
    }
    expect(seek, const Duration(seconds: 75));

    ctrl.onProgressTick(
      position: const Duration(minutes: 35),
      duration: const Duration(minutes: 40),
      manualRule: null,
      hasResumeConflict: false,
      isUserSeeking: false,
      now: base.add(const Duration(seconds: 10)),
    );
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(transport.submits, 1);
    ctrl.dispose();
  });
}
