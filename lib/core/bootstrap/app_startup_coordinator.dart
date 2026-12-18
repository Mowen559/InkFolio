import 'dart:async';

import 'package:flutter/foundation.dart';

import 'startup_performance_trace.dart';

enum AppStartupPhase { idle, preparing, ready, failed }

class AppStartupCoordinator extends ChangeNotifier {
  AppStartupCoordinator({StartupPerformanceTrace? trace})
      : _trace = trace ?? StartupPerformanceTrace.instance;

  static final instance = AppStartupCoordinator();

  final StartupPerformanceTrace _trace;
  AppStartupPhase _phase = AppStartupPhase.idle;
  Future<void> Function()? _initializer;
  Future<void>? _running;

  AppStartupPhase get phase => _phase;
  bool get isReady => _phase == AppStartupPhase.ready;
  bool get hasFailed => _phase == AppStartupPhase.failed;

  Future<void> initialize(Future<void> Function() initializer) {
    _initializer = initializer;
    return _run();
  }

  Future<void> retry() =>
      hasFailed && _initializer != null ? _run() : Future<void>.value();

  Future<void> _run() {
    if (_running != null) return _running!;
    if (isReady) return Future<void>.value();

    _phase = AppStartupPhase.preparing;
    notifyListeners();
    final completer = Completer<void>();
    _running = completer.future;
    unawaited(_execute(_initializer!, completer));
    return completer.future;
  }

  Future<void> _execute(
    Future<void> Function() initializer,
    Completer<void> completer,
  ) async {
    try {
      await initializer();
      _phase = AppStartupPhase.ready;
      _trace.mark(StartupMetricStage.appReady);
    } catch (error) {
      _phase = AppStartupPhase.failed;
      debugPrint('[Startup] 初始化失败 (${error.runtimeType})');
    } finally {
      _running = null;
      notifyListeners();
      completer.complete();
    }
  }
}
