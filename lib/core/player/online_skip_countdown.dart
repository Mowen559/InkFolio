import 'online_segment_repository.dart';
import 'player_skip_intro_outro.dart';

/// Tracks active online segment countdown (5s cancelable skip prompt).
/// Local manual rules strictly take precedence over online segments.
class OnlineSkipCountdownState {
  final OnlineSkipSegment segment;
  final int secondsLeft;

  const OnlineSkipCountdownState({
    required this.segment,
    required this.secondsLeft,
  });
}

class OnlineSkipCountdownController {
  static const int defaultCountdownSeconds = 5;

  List<OnlineSkipSegment> _segments = const [];
  final Set<String> _dismissedKeys = {};
  OnlineSkipSegment? _activeSegment;
  int _secondsLeft = 0;
  int _lastTickEpochSecond = -1;

  OnlineSkipCountdownState? get activeState {
    final seg = _activeSegment;
    if (seg == null || _secondsLeft <= 0) return null;
    return OnlineSkipCountdownState(segment: seg, secondsLeft: _secondsLeft);
  }

  void setSegments(List<OnlineSkipSegment> segments) {
    _segments = List.unmodifiable(segments);
    _activeSegment = null;
    _secondsLeft = 0;
    _lastTickEpochSecond = -1;
  }

  void resetForNewEpisode() {
    _dismissedKeys.clear();
    _segments = const [];
    _activeSegment = null;
    _secondsLeft = 0;
    _lastTickEpochSecond = -1;
  }

  void cancelActive() {
    final seg = _activeSegment;
    if (seg != null) _dismissedKeys.add(seg.dedupKey);
    _activeSegment = null;
    _secondsLeft = 0;
    _lastTickEpochSecond = -1;
  }

  Duration? skipNow() {
    final seg = _activeSegment;
    if (seg == null) return null;
    _dismissedKeys.add(seg.dedupKey);
    _activeSegment = null;
    _secondsLeft = 0;
    _lastTickEpochSecond = -1;
    return seg.end;
  }

  /// Evaluates playback tick. Returns target seek Duration when countdown hits 0.
  Duration? evaluateTick({
    required Duration position,
    required SeriesSkipRule? manualRule,
    required bool hasResumeConflict,
    required bool isUserSeeking,
    required DateTime now,
    int countdownSeconds = defaultCountdownSeconds,
  }) {
    if (_segments.isEmpty || hasResumeConflict || isUserSeeking) return null;

    final candidate = _findEligibleSegment(position, manualRule);
    if (candidate == null) {
      _activeSegment = null;
      _secondsLeft = 0;
      _lastTickEpochSecond = -1;
      return null;
    }

    final initialCountdown = countdownSeconds.clamp(0, 15);
    if (initialCountdown == 0) {
      _dismissedKeys.add(candidate.dedupKey);
      return candidate.end;
    }

    final sec = now.millisecondsSinceEpoch ~/ 1000;
    if (_activeSegment?.dedupKey != candidate.dedupKey) {
      _activeSegment = candidate;
      _secondsLeft = initialCountdown;
      _lastTickEpochSecond = sec;
      return null;
    }

    if (sec == _lastTickEpochSecond) return null;
    _lastTickEpochSecond = sec;
    _secondsLeft -= 1;
    if (_secondsLeft <= 0) {
      return skipNow();
    }
    return null;
  }

  OnlineSkipSegment? _findEligibleSegment(Duration position, SeriesSkipRule? manualRule) {
    for (final seg in _segments) {
      if (_dismissedKeys.contains(seg.dedupKey)) continue;
      // Local manual rules strictly take precedence over matching online types.
      if (seg.kind == OnlineSegmentKind.intro && manualRule?.hasIntro == true) continue;
      if ((seg.kind == OnlineSegmentKind.outro || seg.kind == OnlineSegmentKind.credits) &&
          manualRule?.hasOutro == true) {
        continue;
      }
      if (seg.contains(position)) return seg;
    }
    return null;
  }
}
