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
  static const String keyShowScroll = '__setting_danmaku_show_scroll__';
  static const String keyShowTop = '__setting_danmaku_show_top__';
  static const String keyShowBottom = '__setting_danmaku_show_bottom__';
  static const String keyShowReverse = '__setting_danmaku_show_reverse__';
  static const String keyStrokeWidthScale = '__setting_danmaku_stroke_scale__';
  static const String keyTextGradient = '__setting_danmaku_text_gradient__';
  static const String keyFontFamily = '__setting_danmaku_font_family__';

  static const double minSpeed = 0.5;
  static const double maxSpeed = 1.5;
  static const double defaultSpeed = 1.0;
  static const double minStrokeScale = 0.0;
  static const double maxStrokeScale = 2.0;
  static const double defaultStrokeScale = 1.0;

  double _danmakuSpeed = defaultSpeed;
  DanmakuColorMode _colorMode = DanmakuColorMode.soft;
  bool _showScroll = true;
  bool _showTop = true;
  bool _showBottom = true;
  bool _showReverse = true;
  double _strokeWidthScale = defaultStrokeScale;
  bool _textGradient = false;
  String _fontFamily = '';
  bool _loaded = false;

  double get danmakuSpeed => _danmakuSpeed;
  DanmakuColorMode get colorMode => _colorMode;
  bool get showScroll => _showScroll;
  bool get showTop => _showTop;
  bool get showBottom => _showBottom;
  bool get showReverse => _showReverse;
  double get strokeWidthScale => _strokeWidthScale;
  bool get textGradient => _textGradient;
  String get fontFamily => _fontFamily;
  bool get isLoaded => _loaded;

  /// 判定指定弹幕模式当前是否允许渲染（4=底部、5=顶部、6=逆向、其余=滚动）
  bool isModeVisible(int rawMode) {
    switch (rawMode) {
      case 4:
        return _showBottom;
      case 5:
        return _showTop;
      case 6:
        return _showReverse;
      default:
        return _showScroll;
    }
  }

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

  static double clampStrokeScale(double value) =>
      (value.isFinite ? value : defaultStrokeScale).clamp(minStrokeScale, maxStrokeScale).toDouble();

  Future<void> _persist(String key, String val) async {
    try {
      await _writeVar(key, val);
    } catch (_) {}
  }

  Future<void> load({bool force = false}) async {
    if (_loaded && !force) return;
    try {
      final rawSpeed = double.tryParse((await _readVar(keyDanmakuSpeed)) ?? '');
      final rawMode = await _readVar(keyDanmakuColorMode);
      final rawStroke = double.tryParse((await _readVar(keyStrokeWidthScale)) ?? '');
      _danmakuSpeed = rawSpeed != null ? clampSpeed(rawSpeed) : defaultSpeed;
      _colorMode = DanmakuColorMode.fromKey(rawMode);
      _showScroll = (await _readVar(keyShowScroll)) != '0';
      _showTop = (await _readVar(keyShowTop)) != '0';
      _showBottom = (await _readVar(keyShowBottom)) != '0';
      _showReverse = (await _readVar(keyShowReverse)) != '0';
      _strokeWidthScale = rawStroke != null ? clampStrokeScale(rawStroke) : defaultStrokeScale;
      _textGradient = (await _readVar(keyTextGradient)) == '1';
      _fontFamily = (await _readVar(keyFontFamily))?.trim() ?? '';
    } catch (_) {
      _danmakuSpeed = defaultSpeed;
      _colorMode = DanmakuColorMode.soft;
      _showScroll = true;
      _showTop = true;
      _showBottom = true;
      _showReverse = true;
      _strokeWidthScale = defaultStrokeScale;
      _textGradient = false;
      _fontFamily = '';
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> setDanmakuSpeed(double value) async {
    final clamped = clampSpeed(value);
    if ((_danmakuSpeed - clamped).abs() < 0.001) return;
    _danmakuSpeed = clamped;
    notifyListeners();
    await _persist(keyDanmakuSpeed, clamped.toStringAsFixed(2));
  }

  Future<void> setColorMode(DanmakuColorMode mode) async {
    if (_colorMode == mode) return;
    _colorMode = mode;
    notifyListeners();
    await _persist(keyDanmakuColorMode, mode.key);
  }

  Future<void> setShowScroll(bool v) async {
    if (_showScroll == v) return;
    _showScroll = v;
    notifyListeners();
    await _persist(keyShowScroll, v ? '1' : '0');
  }

  Future<void> setShowTop(bool v) async {
    if (_showTop == v) return;
    _showTop = v;
    notifyListeners();
    await _persist(keyShowTop, v ? '1' : '0');
  }

  Future<void> setShowBottom(bool v) async {
    if (_showBottom == v) return;
    _showBottom = v;
    notifyListeners();
    await _persist(keyShowBottom, v ? '1' : '0');
  }

  Future<void> setShowReverse(bool v) async {
    if (_showReverse == v) return;
    _showReverse = v;
    notifyListeners();
    await _persist(keyShowReverse, v ? '1' : '0');
  }

  Future<void> setStrokeWidthScale(double value) async {
    final clamped = clampStrokeScale(value);
    if ((_strokeWidthScale - clamped).abs() < 0.001) return;
    _strokeWidthScale = clamped;
    notifyListeners();
    await _persist(keyStrokeWidthScale, clamped.toStringAsFixed(2));
  }

  Future<void> setTextGradient(bool v) async {
    if (_textGradient == v) return;
    _textGradient = v;
    notifyListeners();
    await _persist(keyTextGradient, v ? '1' : '0');
  }

  Future<void> setFontFamily(String family) async {
    final clean = family.trim();
    if (_fontFamily == clean) return;
    _fontFamily = clean;
    notifyListeners();
    await _persist(keyFontFamily, clean);
  }

  @visibleForTesting
  void resetForTesting({
    double speed = defaultSpeed,
    DanmakuColorMode colorMode = DanmakuColorMode.soft,
    bool showScroll = true,
    bool showTop = true,
    bool showBottom = true,
    bool showReverse = true,
    double strokeWidthScale = defaultStrokeScale,
    bool textGradient = false,
    String fontFamily = '',
    bool loaded = false,
  }) {
    _danmakuSpeed = clampSpeed(speed);
    _colorMode = colorMode;
    _showScroll = showScroll;
    _showTop = showTop;
    _showBottom = showBottom;
    _showReverse = showReverse;
    _strokeWidthScale = clampStrokeScale(strokeWidthScale);
    _textGradient = textGradient;
    _fontFamily = fontFamily;
    _loaded = loaded;
    notifyListeners();
  }
}
