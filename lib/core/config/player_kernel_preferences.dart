import 'package:flutter/foundation.dart';
import '../database/app_database.dart';

/// 播放内核偏好：
/// - [mediaKit]：默认 libmpv / media_kit（保留现有全部高级能力）
/// - [hikerCompat]：Android Media3 ExoPlayer HLS 直连兼容内核（实验，最小可用）
enum PlayerKernelMode { mediaKit, hikerCompat }

class PlayerKernelPreferences extends ChangeNotifier {
  static final PlayerKernelPreferences instance =
      PlayerKernelPreferences._internal();
  PlayerKernelPreferences._internal();

  static const String storageKey = '__setting_player_kernel_mode__';

  PlayerKernelMode _mode = PlayerKernelMode.mediaKit;
  bool _loaded = false;

  @visibleForTesting
  Future<String?> Function(String key)? debugReaderOverride;
  @visibleForTesting
  Future<void> Function(String key, String value)? debugWriterOverride;

  PlayerKernelMode get mode => _mode;
  bool get isLoaded => _loaded;
  bool get hikerCompatEnabled => _mode == PlayerKernelMode.hikerCompat;

  Future<void> ensureLoaded({bool force = false}) async {
    if (_loaded && !force) return;
    try {
      final raw = debugReaderOverride != null
          ? await debugReaderOverride!(storageKey)
          : await AppDatabase.instance.getVar(storageKey);
      _mode = raw == 'hiker_compat'
          ? PlayerKernelMode.hikerCompat
          : PlayerKernelMode.mediaKit;
    } catch (_) {
      _mode = PlayerKernelMode.mediaKit;
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> setMode(PlayerKernelMode mode) async {
    if (_mode == mode && _loaded) return;
    _mode = mode;
    _loaded = true;
    notifyListeners();
    try {
      final value =
          mode == PlayerKernelMode.hikerCompat ? 'hiker_compat' : 'libmpv';
      if (debugWriterOverride != null) {
        await debugWriterOverride!(storageKey, value);
      } else {
        await AppDatabase.instance.putVar(storageKey, value);
      }
    } catch (_) {}
  }

  Future<void> setHikerCompatEnabled(bool enabled) => setMode(
      enabled ? PlayerKernelMode.hikerCompat : PlayerKernelMode.mediaKit);

  @visibleForTesting
  void resetForTest({PlayerKernelMode mode = PlayerKernelMode.mediaKit}) {
    _mode = mode;
    _loaded = true;
    debugReaderOverride = null;
    debugWriterOverride = null;
    notifyListeners();
  }
}
