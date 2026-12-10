import 'dart:async';

/// 离线下载进度节流调度器（分离结构变更与高频字节进度，避免 SQLite 写放大与 UI 刷新风暴）
class DownloadProgressDispatcher {
  final Map<String, DateTime> _lastDbPersistAt = {};
  final Map<String, double> _lastDbPersistProgress = {};
  final void Function() _onNotify;
  final Future<void> Function(String id, double progress, int bytes) _onPersistDb;

  int _taskListVersion = 0;
  Timer? _notifyThrottleTimer;
  bool _notifyPending = false;
  DateTime _lastNotifyAt = DateTime.fromMillisecondsSinceEpoch(0);

  DownloadProgressDispatcher({
    required void Function() onNotify,
    required Future<void> Function(String id, double progress, int bytes) onPersistDb,
  })  : _onNotify = onNotify,
        _onPersistDb = onPersistDb;

  int get taskListVersion => _taskListVersion;

  void bumpStructureAndNotify() {
    _taskListVersion++;
    _notifyPending = false;
    _notifyThrottleTimer?.cancel();
    _notifyThrottleTimer = null;
    _lastNotifyAt = DateTime.now();
    _onNotify();
  }

  void scheduleThrottledNotify() {
    final now = DateTime.now();
    if (now.difference(_lastNotifyAt).inMilliseconds >= 250) {
      _notifyPending = false;
      _notifyThrottleTimer?.cancel();
      _notifyThrottleTimer = null;
      _lastNotifyAt = now;
      _onNotify();
      return;
    }
    if (_notifyPending) return;
    _notifyPending = true;
    final remainingMs = (250 - now.difference(_lastNotifyAt).inMilliseconds).clamp(16, 250);
    _notifyThrottleTimer = Timer(Duration(milliseconds: remainingMs), () {
      _notifyPending = false;
      _notifyThrottleTimer = null;
      _lastNotifyAt = DateTime.now();
      _onNotify();
    });
  }

  void recordProgress(String id, double progress, int bytes) {
    scheduleThrottledNotify();
    final now = DateTime.now();
    final lastAt = _lastDbPersistAt[id];
    final lastProg = _lastDbPersistProgress[id] ?? -1.0;
    if (lastAt == null ||
        now.difference(lastAt).inMilliseconds >= 2000 ||
        (progress - lastProg).abs() >= 0.05) {
      _lastDbPersistAt[id] = now;
      _lastDbPersistProgress[id] = progress;
      unawaited(_onPersistDb(id, progress, bytes).catchError((_) {}));
    }
  }

  void clearTask(String id) {
    _lastDbPersistAt.remove(id);
    _lastDbPersistProgress.remove(id);
  }
}
