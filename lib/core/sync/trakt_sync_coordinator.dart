import 'package:dio/dio.dart';
import '../player/external_media_config.dart';
import 'trakt_models.dart';
import 'trakt_outbox_store.dart';

class TraktSyncResult {
  final int syncedCount;
  final int pendingCount;
  final String? error;

  const TraktSyncResult({
    required this.syncedCount,
    required this.pendingCount,
    this.error,
  });
}

/// Abstract remote transport so unit tests can verify verify-before-resend deterministically.
abstract class TraktHistoryTransport {
  Future<bool> isAlreadyWatched({
    required ExternalMediaIntegrationConfig config,
    required TraktSession session,
    required TraktWatchedOp op,
  });

  Future<bool> submitWatched({
    required ExternalMediaIntegrationConfig config,
    required TraktSession session,
    required TraktWatchedOp op,
  });
}

class DioTraktHistoryTransport implements TraktHistoryTransport {
  final Dio _dio;

  DioTraktHistoryTransport({Dio? dio}) : _dio = dio ?? createTraktDio();

  @override
  Future<bool> isAlreadyWatched({
    required ExternalMediaIntegrationConfig config,
    required TraktSession session,
    required TraktWatchedOp op,
  }) async {
    try {
      final path = op.isMovie ? 'movies' : 'shows';
      final idToken = op.tmdbId?.toString() ?? op.imdbId ?? '';
      if (idToken.isEmpty) return false;
      final resp = await _dio.get<List<dynamic>>(
        '${config.traktApiBaseUrl}/sync/history/$path/$idToken',
        options: Options(headers: buildTraktHeaders(config.traktClientId, session.accessToken)),
      );
      if (resp.statusCode != 200 || resp.data == null) return false;
      if (op.isMovie) return resp.data!.isNotEmpty;
      return resp.data!.any((row) {
        if (row is! Map) return false;
        final ep = row['episode'];
        return ep is Map && ep['season'] == op.season && ep['number'] == op.episode;
      });
    } catch (_) {
      return false;
    }
  }

  @override
  Future<bool> submitWatched({
    required ExternalMediaIntegrationConfig config,
    required TraktSession session,
    required TraktWatchedOp op,
  }) async {
    final ids = <String, dynamic>{
      if (op.tmdbId != null && op.tmdbId! > 0) 'tmdb': op.tmdbId,
      if (op.imdbId != null && op.imdbId!.isNotEmpty) 'imdb': op.imdbId,
    };
    if (ids.isEmpty) return false;
    final watchedAt = DateTime.fromMillisecondsSinceEpoch(op.watchedAtMs, isUtc: true).toIso8601String();
    final payload = op.isMovie
        ? {
            'movies': [
              {'ids': ids, 'watched_at': watchedAt}
            ]
          }
        : {
            'shows': [
              {
                'ids': ids,
                'seasons': [
                  {
                    'number': op.season,
                    'episodes': [
                      {'number': op.episode, 'watched_at': watchedAt}
                    ]
                  }
                ]
              }
            ]
          };
    final resp = await _dio.post<dynamic>(
      '${config.traktApiBaseUrl}/sync/history',
      data: payload,
      options: Options(headers: buildTraktHeaders(config.traktClientId, session.accessToken)),
    );
    return resp.statusCode == 201 || resp.statusCode == 200;
  }
}

/// Coordinates auto-enqueue at >= 85% progress and safe offline outbox flush.
class TraktSyncCoordinator {
  static const double watchedThreshold = 0.85;
  static const int minDurationSeconds = 60;

  final TraktOutboxStore store;
  final TraktHistoryTransport transport;
  final int Function() _nowMs;
  bool _syncing = false;

  TraktSyncCoordinator({
    TraktOutboxStore? store,
    TraktHistoryTransport? transport,
    int Function()? nowMs,
  })  : store = store ?? TraktOutboxStore(),
        transport = transport ?? DioTraktHistoryTransport(),
        _nowMs = nowMs ?? (() => DateTime.now().millisecondsSinceEpoch);

  Future<bool> maybeEnqueueWatched({
    required ExternalMediaIntegrationConfig config,
    required Duration position,
    required Duration duration,
    required String title,
    required bool isMovie,
    int season = 0,
    int episode = 0,
    int? tmdbId,
    String? imdbId,
  }) async {
    if (!config.isTraktActive) return false;
    final session = await store.loadSession();
    if (session == null || !session.isValid) return false;
    if (duration.inSeconds < config.minDurationSeconds) return false;
    if (position.inMilliseconds / duration.inMilliseconds < config.watchedThreshold) return false;
    if (!isMovie && (season <= 0 || episode <= 0)) return false;
    if ((tmdbId ?? 0) <= 0 && (imdbId?.trim().isEmpty ?? true)) return false;

    final now = _nowMs();
    final key = isMovie
        ? 'movie:${tmdbId ?? imdbId}'
        : 'ep:${tmdbId ?? imdbId}:s${season}e$episode';
    final op = TraktWatchedOp(
      id: '${key}_$now',
      key: key,
      title: title,
      isMovie: isMovie,
      season: season,
      episode: episode,
      tmdbId: tmdbId,
      imdbId: imdbId,
      watchedAtMs: now,
    );
    return store.enqueue(op);
  }

  Future<TraktSyncResult> flushOutbox(ExternalMediaIntegrationConfig config) async {
    if (!config.isTraktActive || _syncing) {
      return const TraktSyncResult(syncedCount: 0, pendingCount: 0);
    }
    final session = await store.loadSession();
    if (session == null || !session.isValid) {
      return const TraktSyncResult(syncedCount: 0, pendingCount: 0);
    }
    _syncing = true;
    var synced = 0;
    try {
      final ops = await store.readAll();
      for (final op in ops) {
        if (op.verify) {
          final exists = await transport.isAlreadyWatched(config: config, session: session, op: op);
          if (exists) {
            await store.markCompleted(op.id);
            synced++;
            continue;
          }
          await store.releaseForRetry(op.id, '待核对状态未命中，准备重试');
        }
        final claimed = await store.claimForSend(op.id, _nowMs());
        if (claimed == null) continue;
        try {
          final ok = await transport.submitWatched(config: config, session: session, op: claimed);
          if (ok) {
            await store.markCompleted(claimed.id);
            synced++;
          } else {
            await store.releaseForRetry(claimed.id, '远端未返回成功状态');
          }
        } catch (e) {
          // Keep verify=true when request outcome is unknown to prevent blind duplicate resend.
          break;
        }
      }
      final left = (await store.readAll()).length;
      return TraktSyncResult(syncedCount: synced, pendingCount: left);
    } on TraktSyncException catch (e) {
      return TraktSyncResult(syncedCount: synced, pendingCount: -1, error: e.message);
    } finally {
      _syncing = false;
    }
  }

  /// Explicit disconnect: removes auth tokens and pending outbox, preserving local history/favorites.
  Future<void> disconnect() async {
    await store.clearSession();
    await store.clearAll();
  }
}
