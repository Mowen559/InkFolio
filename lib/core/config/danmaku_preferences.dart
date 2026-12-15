import 'package:flutter/foundation.dart';
import '../database/app_database.dart';

/// 弹幕色彩防晃眼渲染风格
enum DanmakuColorMode {
  soft('soft', '护眼柔彩'),
  original('original', '原生色彩'),
  white('white', '纯净纯白');

  final String key;
  final String label;
  const DanmakuColorMode(this.key, this.label);

  static DanmakuColorMode fromKey(String? raw) {
    final norm = raw?.trim().toLowerCase();
    for (final mode in values) {
      if (mode.key == norm) return mode;
    }
    return DanmakuColorMode.soft;
  }
}

/// 弹幕速度与护眼色彩偏好（独立轻量持久化，避免膨胀 AppSettings）
class DanmakuPreferences extends ChangeNotifier {
  static final DanmakuPreferences instance = DanmakuPreferences._internal();
  factory DanmakuPreferences() => instance;
  DanmakuPreferences._internal();

  static const String keyDanmakuSpeed = '__setting_danmaku_speed__';
  static const String keyDanmakuColorMode = '__setting_danmaku_color_mode__';

  static const double minSpeed = 0.5;
  static const double maxSpeed = 1.5;
  static const double defaultSpeed = 1.0;

  double _danmakuSpeed = defaultSpeed;
  DanmakuColorMode _colorMode = DanmakuColorMode.soft;
  bool _loaded = false;

  double get danmakuSpeed => _danmakuSpeed;
  DanmakuColorMode get colorMode => _colorMode;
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

  static double clampSpeed(double value) =>
      (value.isFinite ? value : defaultSpeed).clamp(minSpeed, maxSpeed).toDouble();

  Future<void> load({bool force = false}) async {
    if (_loaded && !force) return;
    try {
      final rawSpeed = double.tryParse((await _readVar(keyDanmakuSpeed)) ?? '');
      final rawMode = await _readVar(keyDanmakuColorMode);
      _danmakuSpeed = rawSpeed != null ? clampSpeed(rawSpeed) : defaultSpeed;
      _colorMode = DanmakuColorMode.fromKey(rawMode);
    } catch (_) {
      _danmakuSpeed = defaultSpeed;
      _colorMode = DanmakuColorMode.soft;
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> setDanmakuSpeed(double value) async {
    final clamped = clampSpeed(value);
    if ((_danmakuSpeed - clamped).abs() < 0.001) return;
    _danmakuSpeed = clamped;
    notifyListeners();
    try {
      await _writeVar(keyDanmakuSpeed, clamped.toStringAsFixed(2));
    } catch (_) {}
  }

  Future<void> setColorMode(DanmakuColorMode mode) async {
    if (_colorMode == mode) return;
    _colorMode = mode;
    notifyListeners();
    try {
      await _writeVar(keyDanmakuColorMode, mode.key);
    } catch (_) {}
  }

  @visibleForTesting
  void resetForTesting({
    double speed = defaultSpeed,
    DanmakuColorMode colorMode = DanmakuColorMode.soft,
    bool loaded = false,
  }) {
    _danmakuSpeed = clampSpeed(speed);
    _colorMode = colorMode;
    _loaded = loaded;
    notifyListeners();
  }
}
