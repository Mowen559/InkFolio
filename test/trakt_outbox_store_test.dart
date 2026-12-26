import 'package:deepcloud_mobile/core/sync/trakt_models.dart';
import 'package:deepcloud_mobile/core/sync/trakt_outbox_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('corrupted outbox JSON throws TraktSyncException and preserves original value', () async {
    final backing = <String, String>{
      TraktOutboxStore.outboxStorageKey: '{corrupted-data',
    };
    final store = TraktOutboxStore(
      reader: (k) async => backing[k],
      writer: (k, v) async => backing[k] = v,
      cleaner: (k) async => backing.remove(k),
    );

    await expectLater(store.readAll(), throwsA(isA<TraktSyncException>()));
    expect(backing[TraktOutboxStore.outboxStorageKey], '{corrupted-data');
  });

  test('enqueue deduplicates by key and claimForSend sets verify=true before completion', () async {
    final backing = <String, String>{};
    final store = TraktOutboxStore(
      reader: (k) async => backing[k],
      writer: (k, v) async => backing[k] = v,
      cleaner: (k) async => backing.remove(k),
    );

    const op = TraktWatchedOp(
      id: 'op1',
      key: 'ep:99:s1e1',
      title: 'Show',
      isMovie: false,
      season: 1,
      episode: 1,
      tmdbId: 99,
      watchedAtMs: 1000,
    );
    expect(await store.enqueue(op), isTrue);
    expect(await store.enqueue(op.copyWith(attempts: 2)), isFalse);

    final claimed = await store.claimForSend('op1', 2000);
    expect(claimed?.verify, isTrue);
    expect(claimed?.attempts, 1);
    // Already claimed -> cannot claim twice blindly.
    expect(await store.claimForSend('op1', 3000), isNull);

    await store.markCompleted('op1');
    expect(await store.readAll(), isEmpty);
    expect(backing.containsKey(TraktOutboxStore.outboxStorageKey), isFalse);
  });
}
