import 'package:deepcloud_mobile/core/player/external_media_config.dart';
import 'package:deepcloud_mobile/core/sync/trakt_models.dart';
import 'package:deepcloud_mobile/core/sync/trakt_outbox_store.dart';
import 'package:deepcloud_mobile/core/sync/trakt_sync_coordinator.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTransport implements TraktHistoryTransport {
  bool remoteWatched = false;
  bool shouldThrowOnSubmit = false;
  int submitCalls = 0;
  int verifyCalls = 0;

  @override
  Future<bool> isAlreadyWatched({
    required ExternalMediaIntegrationConfig config,
    required TraktSession session,
    required TraktWatchedOp op,
  }) async {
    verifyCalls++;
    return remoteWatched;
  }

  @override
  Future<bool> submitWatched({
    required ExternalMediaIntegrationConfig config,
    required TraktSession session,
    required TraktWatchedOp op,
  }) async {
    submitCalls++;
    if (shouldThrowOnSubmit) throw Exception('network timeout');
    return true;
  }
}

void main() {
  const cfg = ExternalMediaIntegrationConfig(
    traktEnabled: true,
    traktClientId: 'user-client-id',
  );

  test('enqueues watched op only at >=85% progress and >=60s duration', () async {
    final backing = <String, String>{};
    final store = TraktOutboxStore(
      reader: (k) async => backing[k],
      writer: (k, v) async => backing[k] = v,
      cleaner: (k) async => backing.remove(k),
    );
    await store.saveSession(const TraktSession(accessToken: 'tok'));
    final coordinator = TraktSyncCoordinator(store: store, transport: _FakeTransport(), nowMs: () => 5000);

    // Too short
    expect(
      await coordinator.maybeEnqueueWatched(
        config: cfg,
        position: const Duration(seconds: 48),
        duration: const Duration(seconds: 50),
        title: 'Clip',
        isMovie: true,
        tmdbId: 1,
      ),
      isFalse,
    );
    // Below 85%
    expect(
      await coordinator.maybeEnqueueWatched(
        config: cfg,
        position: const Duration(seconds: 80),
        duration: const Duration(seconds: 100),
        title: 'Show',
        isMovie: false,
        season: 1,
        episode: 3,
        tmdbId: 2,
      ),
      isFalse,
    );
    // At 85%
    expect(
      await coordinator.maybeEnqueueWatched(
        config: cfg,
        position: const Duration(seconds: 85),
        duration: const Duration(seconds: 100),
        title: 'Show',
        isMovie: false,
        season: 1,
        episode: 3,
        tmdbId: 2,
      ),
      isTrue,
    );
  });

  test('interrupted submit stays verify=true and verifies remotely instead of resending blindly', () async {
    final backing = <String, String>{};
    final store = TraktOutboxStore(
      reader: (k) async => backing[k],
      writer: (k, v) async => backing[k] = v,
      cleaner: (k) async => backing.remove(k),
    );
    await store.saveSession(const TraktSession(accessToken: 'tok'));
    final transport = _FakeTransport()..shouldThrowOnSubmit = true;
    final coordinator = TraktSyncCoordinator(store: store, transport: transport, nowMs: () => 1000);

    await coordinator.maybeEnqueueWatched(
      config: cfg,
      position: const Duration(seconds: 90),
      duration: const Duration(seconds: 100),
      title: 'Show',
      isMovie: false,
      season: 1,
      episode: 1,
      tmdbId: 77,
    );

    final first = await coordinator.flushOutbox(cfg);
    expect(first.syncedCount, 0);
    expect(first.pendingCount, 1);
    expect(transport.submitCalls, 1);
    expect((await store.readAll()).first.verify, isTrue);

    // Next sync: remote already has the watch, so verify succeeds without duplicate POST.
    transport.shouldThrowOnSubmit = false;
    transport.remoteWatched = true;
    final second = await coordinator.flushOutbox(cfg);
    expect(transport.verifyCalls, 1);
    expect(transport.submitCalls, 1);
    expect(second.syncedCount, 1);
    expect(second.pendingCount, 0);
  });
}
