import 'package:deepcloud_mobile/core/player/external_media_config.dart';
import 'package:deepcloud_mobile/core/player/online_segment_repository.dart';
import 'package:deepcloud_mobile/core/player/online_skip_countdown.dart';
import 'package:deepcloud_mobile/core/sync/trakt_models.dart';
import 'package:deepcloud_mobile/core/sync/trakt_outbox_store.dart';
import 'package:deepcloud_mobile/core/sync/trakt_sync_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';

class _NoopTransport implements TraktHistoryTransport {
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
  }) async =>
      true;
}

void main() {
  test('normalizeEndpointUrl enforces HTTPS for remote proxies and allows loopback HTTP', () {
    expect(
      ExternalMediaIntegrationConfig.normalizeEndpointUrl(
        'http://proxy.example.com',
        fallback: ExternalMediaIntegrationConfig.defaultTraktApiBaseUrl,
      ),
      isNull,
    );
    expect(
      ExternalMediaIntegrationConfig.normalizeEndpointUrl(
        'https://proxy.example.com/',
        fallback: ExternalMediaIntegrationConfig.defaultTraktApiBaseUrl,
      ),
      'https://proxy.example.com',
    );
    expect(
      ExternalMediaIntegrationConfig.normalizeEndpointUrl(
        'http://127.0.0.1:8080/',
        fallback: ExternalMediaIntegrationConfig.defaultTraktApiBaseUrl,
      ),
      'http://127.0.0.1:8080',
    );
    expect(
      ExternalMediaIntegrationConfig.normalizeEndpointUrl(
        '   ',
        fallback: ExternalMediaIntegrationConfig.defaultTmdbApiBaseUrl,
      ),
      ExternalMediaIntegrationConfig.defaultTmdbApiBaseUrl,
    );
  });

  test('defaults stay empty for credentials and fall back to public endpoints', () {
    const cfg = ExternalMediaIntegrationConfig();
    expect(cfg.tmdbReadAccessToken, isEmpty);
    expect(cfg.traktClientId, isEmpty);
    expect(cfg.isTmdbSkipActive, isFalse);
    expect(cfg.isTraktActive, isFalse);
    expect(cfg.effectiveTmdbApiBaseUrl, 'https://api.themoviedb.org/3');
    expect(cfg.effectiveTraktApiBaseUrl, 'https://api.trakt.tv');
    expect(cfg.watchedThresholdPercent, 85);
    expect(cfg.countdownSeconds, 5);
  });

  test('custom watched threshold and countdown seconds take effect immediately', () async {
    final backing = <String, String>{};
    final store = TraktOutboxStore(
      reader: (k) async => backing[k],
      writer: (k, v) async => backing[k] = v,
      cleaner: (k) async => backing.remove(k),
    );
    await store.saveSession(const TraktSession(accessToken: 'tok'));
    final coordinator = TraktSyncCoordinator(store: store, transport: _NoopTransport(), nowMs: () => 1);

    const cfg = ExternalMediaIntegrationConfig(
      traktEnabled: true,
      traktClientId: 'cid',
      watchedThresholdPercent: 90,
      minDurationSeconds: 120,
      countdownSeconds: 3,
    );

    expect(
      await coordinator.maybeEnqueueWatched(
        config: cfg,
        position: const Duration(seconds: 170),
        duration: const Duration(seconds: 200),
        title: 'Show',
        isMovie: false,
        season: 1,
        episode: 1,
        tmdbId: 10,
      ),
      isFalse,
    );
    expect(
      await coordinator.maybeEnqueueWatched(
        config: cfg,
        position: const Duration(seconds: 180),
        duration: const Duration(seconds: 200),
        title: 'Show',
        isMovie: false,
        season: 1,
        episode: 1,
        tmdbId: 10,
      ),
      isTrue,
    );

    final countdown = OnlineSkipCountdownController()
      ..setSegments(const [
        OnlineSkipSegment(
          kind: OnlineSegmentKind.intro,
          start: Duration(seconds: 0),
          end: Duration(seconds: 60),
          provider: 'theintrodb',
        ),
      ]);
    countdown.evaluateTick(
      position: const Duration(seconds: 5),
      manualRule: null,
      hasResumeConflict: false,
      isUserSeeking: false,
      now: DateTime(2026, 12, 23, 12, 0, 0),
      countdownSeconds: 3,
    );
    expect(countdown.activeState?.secondsLeft, 3);
  });

  test('OnlineSegmentRepository respects custom theIntroDbBaseUrl', () async {
    String? requestedUrl;
    final repo = OnlineSegmentRepository(
      customFetcher: (url) async {
        requestedUrl = url;
        return const OnlineSegmentQueryResult(statusCode: 404);
      },
    );
    await repo.fetchSegments(
      config: const ExternalMediaIntegrationConfig(
        tmdbSkipEnabled: true,
        tmdbReadAccessToken: 'tok',
        enableTheIntroDb: true,
        theIntroDbBaseUrl: 'https://intro.proxy.example',
      ),
      tmdbId: 7,
      isMovie: true,
      duration: const Duration(minutes: 90),
    );
    expect(requestedUrl, startsWith('https://intro.proxy.example/v4/media?'));
  });
}
