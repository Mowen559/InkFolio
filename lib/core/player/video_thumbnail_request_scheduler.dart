import 'dart:async';

typedef VideoThumbnailTargetCapture = Future<void> Function(
  Duration position,
  int requestId,
);

/// Debounces scrubbing and runs only one seek/capture at a time.
class VideoThumbnailRequestScheduler {
  final Duration debounce;
  final VideoThumbnailTargetCapture capture;
  Timer? _timer;
  Duration? _latestTarget;
  int _requestId = 0;
  bool _busy = false;
  bool _ready = false;
  bool _disposed = false;

  VideoThumbnailRequestScheduler({
    required this.capture,
    this.debounce = const Duration(milliseconds: 110),
  });

  bool isCurrent(int requestId) => !_disposed && requestId == _requestId;

  void request(Duration position) {
    if (_disposed) return;
    _latestTarget = position;
    _ready = false;
    _requestId++;
    _timer?.cancel();
    _timer = Timer(debounce, () {
      _timer = null;
      _ready = true;
      unawaited(_drain());
    });
  }

  Future<void> _drain() async {
    if (_disposed || _busy || !_ready || _latestTarget == null) return;
    _busy = true;
    _ready = false;
    final requestId = _requestId;
    final target = _latestTarget!;
    _latestTarget = null;
    try {
      await capture(target, requestId);
    } catch (_) {
      // A failed preview must not affect the primary playback session.
    } finally {
      _busy = false;
      if (_ready && _latestTarget != null && !_disposed) {
        unawaited(_drain());
      }
    }
  }

  void cancel() {
    if (_disposed) return;
    _requestId++;
    _latestTarget = null;
    _ready = false;
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    if (_disposed) return;
    cancel();
    _disposed = true;
  }
}
