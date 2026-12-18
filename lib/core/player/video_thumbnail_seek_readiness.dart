import 'dart:async';

/// Waits for an asynchronous libmpv seek to report a position near its target.
class VideoThumbnailSeekReadiness {
  static const Duration defaultTolerance = Duration(seconds: 1);

  static Duration toleranceFor({required bool isNetworkSource}) => isNetworkSource
      ? const Duration(seconds: 10)
      : const Duration(seconds: 2);

  static bool isNearTarget(
    Duration position,
    Duration target, {
    Duration tolerance = defaultTolerance,
  }) =>
      _isNear(position, target, tolerance);

  static Future<bool> waitUntilNearTarget({
    required Duration Function() readPosition,
    required Duration target,
    required bool Function() isCurrent,
    Duration timeout = const Duration(seconds: 4),
    Duration pollInterval = const Duration(milliseconds: 50),
    Duration tolerance = defaultTolerance,
    Duration? previousPosition,
    Duration stalePositionGrace = const Duration(milliseconds: 600),
  }) async {
    final stopwatch = Stopwatch()..start();
    final requirePositionMove = previousPosition != null &&
        (previousPosition - target).inMilliseconds.abs() > 2000;
    bool isAccepted(Duration pos, Duration elapsed) {
      if (!_isNear(pos, target, tolerance)) return false;
      if (requirePositionMove &&
          elapsed < stalePositionGrace &&
          (pos - previousPosition).inMilliseconds.abs() < 400) {
        return false;
      }
      return true;
    }

    while (stopwatch.elapsed < timeout) {
      if (!isCurrent()) return false;
      if (isAccepted(readPosition(), stopwatch.elapsed)) return true;
      await Future<void>.delayed(pollInterval);
    }
    return isCurrent() && isAccepted(readPosition(), stopwatch.elapsed);
  }

  static Future<bool> waitUntilAdvanced({
    required Duration Function() readPosition,
    required Duration fromPosition,
    required bool Function() isCurrent,
    Duration timeout = const Duration(seconds: 2),
    Duration pollInterval = const Duration(milliseconds: 50),
    Duration minimumAdvance = const Duration(milliseconds: 120),
  }) async {
    final stopwatch = Stopwatch()..start();
    while (stopwatch.elapsed < timeout) {
      if (!isCurrent()) return false;
      if ((readPosition() - fromPosition).inMicroseconds >=
          minimumAdvance.inMicroseconds) {
        return true;
      }
      await Future<void>.delayed(pollInterval);
    }
    return isCurrent() &&
        (readPosition() - fromPosition).inMicroseconds >=
            minimumAdvance.inMicroseconds;
  }

  static bool _isNear(Duration position, Duration target, Duration tolerance) =>
      (position - target).inMilliseconds.abs() <= tolerance.inMilliseconds;
}
