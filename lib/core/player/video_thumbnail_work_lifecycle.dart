import 'dart:async';

import 'package:dio/dio.dart';

typedef VideoThumbnailJob = Future<void> Function(
  CancelToken cancelToken,
  int generation,
);

/// Starts background work after stable playback and invalidates stale sessions.
class VideoThumbnailWorkLifecycle {
  final Duration stableWindow;
  Timer? _timer;
  CancelToken? _cancelToken;
  String? _identity;
  String? _completedIdentity;
  int _generation = 0;
  bool _disposed = false;

  VideoThumbnailWorkLifecycle({
    this.stableWindow = const Duration(milliseconds: 800),
  });

  bool isCurrent(int generation, CancelToken token) =>
      !_disposed &&
      generation == _generation &&
      identical(_cancelToken, token) &&
      !token.isCancelled;

  void update({
    required String identity,
    required bool firstFrameReady,
    required bool buffering,
    required VideoThumbnailJob run,
  }) {
    if (_disposed) return;
    if (_identity != identity) {
      _cancel();
      _identity = identity;
      _completedIdentity = null;
    }
    if (!firstFrameReady || buffering) {
      _cancel();
      return;
    }
    if (_completedIdentity == identity ||
        _timer != null ||
        _cancelToken != null) {
      return;
    }
    _timer = Timer(stableWindow, () {
      _timer = null;
      if (_disposed || _identity != identity) return;
      final token = CancelToken();
      final generation = ++_generation;
      _cancelToken = token;
      unawaited(_run(identity, generation, token, run));
    });
  }

  Future<void> _run(
    String identity,
    int generation,
    CancelToken token,
    VideoThumbnailJob run,
  ) async {
    try {
      await run(token, generation);
      if (isCurrent(generation, token)) _completedIdentity = identity;
    } catch (_) {
      if (isCurrent(generation, token)) _completedIdentity = identity;
    } finally {
      if (identical(_cancelToken, token)) _cancelToken = null;
    }
  }

  void _cancel() {
    _timer?.cancel();
    _timer = null;
    _generation++;
    final token = _cancelToken;
    _cancelToken = null;
    if (token != null && !token.isCancelled) {
      token.cancel('thumbnail session ended');
    }
  }

  void dispose() {
    if (_disposed) return;
    _cancel();
    _disposed = true;
  }
}
