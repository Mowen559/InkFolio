import 'package:flutter/foundation.dart';
import '../database/app_database.dart';

/// 离线下载并发与线程偏好配置（任务数 1~5，HLS 切片线程数 1~8）
class DownloadPreferences extends ChangeNotifier {
  static final DownloadPreferences instance = DownloadPreferences._internal();
  factory DownloadPreferences() => instance;
  DownloadPreferences._internal();

  static const String keyMaxConcurrentTasks = '__setting_download_max_concurrent__';
  static const String keyHlsSegmentThreads = '__setting_download_hls_threads__';

  static const int minConcurrentTasks = 1;
  static const int maxConcurrentTasksLimit = 5;
  static const int defaultMaxConcurrentTasks = 2;

  static const int minHlsSegmentThreads = 1;
  static const int maxHlsSegmentThreads = 8;
  static const int defaultHlsSegmentThreads = 3;

  int _maxConcurrentTasks = defaultMaxConcurrentTasks;
  int _hlsSegmentThreads = defaultHlsSegmentThreads;
  bool _loaded = false;

  int get maxConcurrentTasks => _maxConcurrentTasks;
  int get hlsSegmentThreads => _hlsSegmentThreads;
  bool get isLoaded => _loaded;

  @visibleForTesting
  static Future<void> Function(String key, String value)? debugWriterOverride;
  @visibleForTesting
  static Future<String?> Function(String key)? debugReaderOverride;

  Future<String?> _readVar(String key) async {
    final reader = debugReaderOverride;
    if (reader != null) return reader(key);
    return AppDatabase.instance.getVar(key);
  }

  Future<void> _writeVar(String key, String value) async {
    final writer = debugWriterOverride;
    if (writer != null) {
      await writer(key, value);
      return;
    }
    await AppDatabase.instance.putVar(key, value);
  }

  static int clampConcurrentTasks(int value) =>
      value.clamp(minConcurrentTasks, maxConcurrentTasksLimit);

  static int clampHlsThreads(int value) =>
      value.clamp(minHlsSegmentThreads, maxHlsSegmentThreads);

  Future<void> load({bool force = false}) async {
    if (_loaded && !force) return;
    try {
      final rawTasks = int.tryParse((await _readVar(keyMaxConcurrentTasks)) ?? '');
      final rawThreads = int.tryParse((await _readVar(keyHlsSegmentThreads)) ?? '');
      _maxConcurrentTasks = rawTasks != null
          ? clampConcurrentTasks(rawTasks)
          : defaultMaxConcurrentTasks;
      _hlsSegmentThreads = rawThreads != null
          ? clampHlsThreads(rawThreads)
          : defaultHlsSegmentThreads;
    } catch (_) {
      _maxConcurrentTasks = defaultMaxConcurrentTasks;
      _hlsSegmentThreads = defaultHlsSegmentThreads;
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> setMaxConcurrentTasks(int value) async {
    final clamped = clampConcurrentTasks(value);
    if (_maxConcurrentTasks == clamped) return;
    _maxConcurrentTasks = clamped;
    notifyListeners();
    try {
      await _writeVar(keyMaxConcurrentTasks, clamped.toString());
    } catch (_) {}
  }

  Future<void> setHlsSegmentThreads(int value) async {
    final clamped = clampHlsThreads(value);
    if (_hlsSegmentThreads == clamped) return;
    _hlsSegmentThreads = clamped;
    notifyListeners();
    try {
      await _writeVar(keyHlsSegmentThreads, clamped.toString());
    } catch (_) {}
  }

  Future<void> resetToDefaults() async {
    final changed = _maxConcurrentTasks != defaultMaxConcurrentTasks ||
        _hlsSegmentThreads != defaultHlsSegmentThreads;
    _maxConcurrentTasks = defaultMaxConcurrentTasks;
    _hlsSegmentThreads = defaultHlsSegmentThreads;
    if (changed) notifyListeners();
    try {
      await _writeVar(keyMaxConcurrentTasks, defaultMaxConcurrentTasks.toString());
      await _writeVar(keyHlsSegmentThreads, defaultHlsSegmentThreads.toString());
    } catch (_) {}
  }

  @visibleForTesting
  void resetForTest() {
    _maxConcurrentTasks = defaultMaxConcurrentTasks;
    _hlsSegmentThreads = defaultHlsSegmentThreads;
    _loaded = false;
  }
}
