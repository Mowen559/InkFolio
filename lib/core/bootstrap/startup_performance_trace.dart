import 'package:flutter/foundation.dart';

enum StartupMetricStage {
  mainEntry,
  appRun,
  firstFrame,
  databaseReady,
  settingsReady,
  sessionReady,
  appReady,
}

/// Records fixed startup phase names and elapsed time only.
/// Never pass user content, rule data, credentials, or URLs to this probe.
class StartupPerformanceTrace {
  StartupPerformanceTrace({
    void Function(StartupMetricStage stage, int elapsedMilliseconds)? onMark,
  }) : _onMark = onMark;

  static final instance = StartupPerformanceTrace();

  final Stopwatch _clock = Stopwatch();
  final void Function(StartupMetricStage stage, int elapsedMilliseconds)?
      _onMark;

  void start() {
    _clock
      ..reset()
      ..start();
  }

  int mark(StartupMetricStage stage) {
    if (!_clock.isRunning) start();
    final elapsed = _clock.elapsedMilliseconds;
    _onMark?.call(stage, elapsed);
    debugPrint('[StartupPerf] stage=${stage.name} elapsedMs=$elapsed');
    return elapsed;
  }
}
