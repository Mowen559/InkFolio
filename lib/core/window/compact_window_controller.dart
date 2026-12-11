import 'package:flutter/foundation.dart';
import 'window_service.dart';
import 'slacker_mini_window_prefs.dart';

/// 桌面端置顶紧凑小窗状态控制器（负责记忆与还原常规窗口尺寸/置顶态）
class CompactWindowController extends ChangeNotifier {
  static final CompactWindowController instance = CompactWindowController();

  static const int compactWidth = 410;
  static const int compactHeight = 780;

  final Future<bool> Function() isDesktopCheck;
  final Future<bool> Function(bool alwaysOnTop) onSetAlwaysOnTop;
  final Future<Map<String, int>?> Function() onGetBounds;
  final Future<bool> Function({
    required int width,
    required int height,
    int? x,
    int? y,
    bool isLogical,
  }) onSetBounds;

  bool _isCompact = false;
  bool _isAlwaysOnTop = false;
  Map<String, int>? _savedBounds;
  bool _isSlackerMini = false;
  double _slackerOpacity = SlackerMiniWindowPrefs.defaultOpacity;
  bool _isBossHidden = false;
  String _bossHotKeyLabel = '';
  bool _wasPinnedBeforeBossHide = false;
  bool _slackerTransitioning = false;
  bool _slackerListenersAttached = false;
  Map<String, int>? _preSlackerBounds;
  bool _preSlackerAlwaysOnTop = false;
  SlackerMiniBounds? _cachedSlackerBounds;

  final Future<bool> Function() _slackerDesktopCheck;
  final Future<bool> Function(bool alwaysOnTop) _slackerSetAlwaysOnTop;
  final Future<Map<String, int>?> Function() _slackerGetBounds;
  final Future<bool> Function({
    required int width,
    required int height,
    int? x,
    int? y,
    bool isLogical,
  }) _slackerSetBounds;
  final Future<bool> Function({
    double aspectRatio,
    int minWidth,
    int minHeight,
  }) _setConstraints;
  final Future<bool> Function(double opacity) _setOpacity;
  final Future<({bool registered, String label})> Function()
      _registerBossHotKey;
  final Future<bool> Function() _unregisterBossHotKey;
  final Future<void> Function() _minimizeWindow;
  final Future<bool> Function() _restoreWindow;
  final SlackerMiniWindowPrefs _slackerPrefs;

  Future<void> Function()? _onBossHidePlayback;
  Future<void> Function()? _onBossRestorePlayback;
  Future<bool> Function()? _activePlayerSlackerToggle;

  bool get isSlackerMini => _isSlackerMini;
  double get slackerOpacity => _slackerOpacity;
  bool get isBossHidden => _isBossHidden;
  String get bossHotKeyLabel => _bossHotKeyLabel;

  /// 注册当前前台独立播放器的“摸鱼小窗”接管回调（仅窗口控制栏智能分流使用）
  void setActivePlayerSlackerToggle(Future<bool> Function()? handler) {
    _activePlayerSlackerToggle = handler;
  }

  /// 智能切换小窗：播放页内优先切换 16:9 摸鱼小窗，普通页维持 410x780 桌面小窗
  Future<bool> toggleSmartCompactMode() async {
    if (_isSlackerMini) {
      return exitSlackerMini();
    }
    final playerHandler = _activePlayerSlackerToggle;
    if (playerHandler != null) {
      return playerHandler();
    }
    return toggleCompactMode();
  }

  void _attachSlackerNativeListeners() {
    if (_slackerListenersAttached) return;
    _slackerListenersAttached = true;
    WindowService.addBoundsCommittedListener(_handleNativeBoundsCommitted);
    WindowService.addBossKeyListener(_handleNativeBossKey);
  }

  void _handleNativeBoundsCommitted(Map<String, int> bounds) {
    commitSlackerBounds(bounds);
  }

  void _handleNativeBossKey() {
    toggleBossKey();
  }

  /// 进入播放专属 16:9 摸鱼小窗（支持记忆尺寸坐标、透明度和老板键）
  Future<bool> enterSlackerMini() async {
    if (!await _slackerDesktopCheck()) return false;
    if (_slackerTransitioning) return _isSlackerMini;
    if (_isSlackerMini) return true;
    _slackerTransitioning = true;
    try {
      if (_isCompact) {
        await toggleCompactMode();
      }
      _preSlackerBounds = await _slackerGetBounds();
      _preSlackerAlwaysOnTop = _isAlwaysOnTop;

      final bounds = _cachedSlackerBounds ?? await _slackerPrefs.loadBounds();
      _cachedSlackerBounds = bounds;
      _slackerOpacity = await _slackerPrefs.loadOpacity();

      await _setConstraints(
        aspectRatio: SlackerMiniWindowPrefs.aspectRatio,
        minWidth: SlackerMiniWindowPrefs.minLogicalWidth,
        minHeight: SlackerMiniWindowPrefs.minLogicalHeight,
      );

      final resized = await _slackerSetBounds(
        width: bounds.width,
        height: bounds.height,
        x: bounds.x,
        y: bounds.y,
        isLogical: bounds.isLogical,
      );
      if (!resized) {
        await _setConstraints(aspectRatio: 0.0, minWidth: 320, minHeight: 420);
        return false;
      }

      final pinned = await _slackerSetAlwaysOnTop(true);
      _isAlwaysOnTop = pinned;
      await _setOpacity(_slackerOpacity);
      _attachSlackerNativeListeners();

      _isSlackerMini = true;
      notifyListeners();
      return true;
    } finally {
      _slackerTransitioning = false;
    }
  }

  /// 退出 16:9 摸鱼小窗并恢复原窗口尺寸、置顶态与 100% 不透明
  Future<bool> exitSlackerMini() async {
    if (!_isSlackerMini && !_isBossHidden) return true;
    if (_slackerTransitioning) return false;
    _slackerTransitioning = true;
    try {
      if (_isSlackerMini) {
        final currentBounds = await _slackerGetBounds();
        if (currentBounds != null) {
          await _persistRawSlackerBounds(currentBounds);
        }
      }
      if (_isBossHidden) {
        await _restoreWindow();
        _isBossHidden = false;
      }

      await _setOpacity(1.0);
      await _setConstraints(aspectRatio: 0.0, minWidth: 320, minHeight: 420);

      final restoredPin = await _slackerSetAlwaysOnTop(_preSlackerAlwaysOnTop);
      _isAlwaysOnTop = _preSlackerAlwaysOnTop ? restoredPin : false;

      final targetBounds = _preSlackerBounds;
      _preSlackerBounds = null;
      if (targetBounds != null &&
          (targetBounds['width'] ?? 0) > 0 &&
          (targetBounds['height'] ?? 0) > 0) {
        await _slackerSetBounds(
          width: targetBounds['width']!,
          height: targetBounds['height']!,
          x: targetBounds['x'],
          y: targetBounds['y'],
          isLogical: false,
        );
      }

      _isSlackerMini = false;
      notifyListeners();
      return true;
    } finally {
      _slackerTransitioning = false;
    }
  }

  /// 切换 16:9 摸鱼小窗开关
  Future<bool> toggleSlackerMini() {
    return _isSlackerMini ? exitSlackerMini() : enterSlackerMini();
  }

  /// 调节摸鱼小窗透明度（0.25 ~ 1.0）并持久化
  Future<void> setSlackerOpacity(double opacity) async {
    final clamped = SlackerMiniWindowPrefs.clampOpacity(opacity);
    _slackerOpacity = clamped;
    if (_isSlackerMini) {
      await _setOpacity(clamped);
    }
    notifyListeners();
    await _slackerPrefs.saveOpacity(clamped);
  }

  /// 持久化外部拖拽/缩放提交后的 16:9 小窗坐标与尺寸
  Future<void> commitSlackerBounds(Map<String, int> rawBounds) async {
    if (!_isSlackerMini || _slackerTransitioning) return;
    await _persistRawSlackerBounds(rawBounds);
  }

  Future<void> _persistRawSlackerBounds(Map<String, int> rawBounds) async {
    final w = rawBounds['width'];
    final h = rawBounds['height'];
    if (w == null || h == null || w < 200 || h < 110) return;
    final normalized = SlackerMiniWindowPrefs.normalizeBounds(
      width: w,
      height: h,
      x: rawBounds['x'],
      y: rawBounds['y'],
      isLogical: false,
    );
    _cachedSlackerBounds = normalized;
    await _slackerPrefs.saveBounds(normalized);
  }

  /// 注册播放器老板键回调与系统全局热键
  Future<String> registerBossHotKey({
    Future<void> Function()? onBossHidePlayback,
    Future<void> Function()? onBossRestorePlayback,
  }) async {
    _onBossHidePlayback = onBossHidePlayback;
    _onBossRestorePlayback = onBossRestorePlayback;
    _attachSlackerNativeListeners();
    if (!await _slackerDesktopCheck()) return '';
    final res = await _registerBossHotKey();
    _bossHotKeyLabel = res.registered ? res.label : '';
    notifyListeners();
    return _bossHotKeyLabel;
  }

  /// 注销老板键回调与系统全局热键（页面销毁前若仍处于老板键隐藏状态则恢复音量）
  Future<void> unregisterBossHotKey() async {
    _onBossHidePlayback = null;
    _onBossRestorePlayback = null;
    _bossHotKeyLabel = '';
    if (await _slackerDesktopCheck()) {
      await _unregisterBossHotKey();
    }
  }

  /// 触发老板键：首次按下暂停+静音+取消置顶+最小化；再次按下恢复窗口与音量（保持暂停安全态）
  Future<bool> toggleBossKey() async {
    if (!await _slackerDesktopCheck()) return false;
    if (!_isBossHidden) {
      _isBossHidden = true;
      _wasPinnedBeforeBossHide = _isAlwaysOnTop;
      await _onBossHidePlayback?.call();
      if (_wasPinnedBeforeBossHide) {
        await _slackerSetAlwaysOnTop(false);
        _isAlwaysOnTop = false;
      }
      await _minimizeWindow();
      notifyListeners();
      return true;
    }

    await _restoreWindow();
    if (_wasPinnedBeforeBossHide || _isSlackerMini) {
      final pinned = await _slackerSetAlwaysOnTop(true);
      _isAlwaysOnTop = pinned;
    }
    _wasPinnedBeforeBossHide = false;
    _isBossHidden = false;
    await _onBossRestorePlayback?.call();
    notifyListeners();
    return true;
  }

  CompactWindowController({
    Future<bool> Function()? isDesktopCheck,
    Future<bool> Function(bool alwaysOnTop)? onSetAlwaysOnTop,
    Future<Map<String, int>?> Function()? onGetBounds,
    Future<bool> Function({
      required int width,
      required int height,
      int? x,
      int? y,
      bool isLogical,
    })? onSetBounds,
    Future<bool> Function({
      double aspectRatio,
      int minWidth,
      int minHeight,
    })? onSetConstraints,
    Future<bool> Function(double opacity)? onSetOpacity,
    Future<({bool registered, String label})> Function()? onRegisterBossHotKey,
    Future<bool> Function()? onUnregisterBossHotKey,
    Future<void> Function()? onMinimize,
    Future<bool> Function()? onRestoreWindow,
    SlackerMiniWindowPrefs? slackerPrefs,
  })  : _slackerDesktopCheck =
            isDesktopCheck ?? (() async => WindowService.isDesktop),
        _slackerSetAlwaysOnTop =
            onSetAlwaysOnTop ?? WindowService.setAlwaysOnTop,
        _slackerGetBounds = onGetBounds ?? WindowService.getWindowBounds,
        _slackerSetBounds = onSetBounds ?? WindowService.setWindowBounds,
        _setConstraints =
            onSetConstraints ?? WindowService.setWindowConstraints,
        _setOpacity = onSetOpacity ?? WindowService.setWindowOpacity,
        _registerBossHotKey =
            onRegisterBossHotKey ?? WindowService.registerBossHotKey,
        _unregisterBossHotKey =
            onUnregisterBossHotKey ?? WindowService.unregisterBossHotKey,
        _minimizeWindow = onMinimize ?? WindowService.minimize,
        _restoreWindow = onRestoreWindow ?? WindowService.restoreWindow,
        _slackerPrefs = slackerPrefs ?? const SlackerMiniWindowPrefs(), isDesktopCheck = isDesktopCheck ?? (() async => WindowService.isDesktop),
        onSetAlwaysOnTop = onSetAlwaysOnTop ?? WindowService.setAlwaysOnTop,
        onGetBounds = onGetBounds ?? WindowService.getWindowBounds,
        onSetBounds = onSetBounds ?? WindowService.setWindowBounds;

  bool get isCompact => _isCompact;
  bool get isAlwaysOnTop => _isAlwaysOnTop;
  Map<String, int>? get savedBounds => _savedBounds == null ? null : Map<String, int>.from(_savedBounds!);

  /// 切换置顶紧凑小窗模式；移动端安全降级返回 false
  Future<bool> toggleCompactMode() => setCompactMode(!_isCompact);

  Future<bool> setCompactMode(bool enable) async {
    final desktop = await isDesktopCheck();
    if (!desktop) {
      _isCompact = false;
      _isAlwaysOnTop = false;
      notifyListeners();
      return false;
    }

    if (enable == _isCompact) return _isCompact;

    if (enable) {
      final current = await onGetBounds();
      if (current != null && (current['width'] ?? 0) > 0 && (current['height'] ?? 0) > 0) {
        _savedBounds = current;
      }
      await onSetBounds(width: compactWidth, height: compactHeight, isLogical: true);
      _isAlwaysOnTop = await onSetAlwaysOnTop(true);
      _isCompact = true;
    } else {
      await onSetAlwaysOnTop(false);
      _isAlwaysOnTop = false;
      if (_savedBounds != null) {
        await onSetBounds(
          width: _savedBounds!['width'] ?? 1200,
          height: _savedBounds!['height'] ?? 800,
          x: _savedBounds!['x'],
          y: _savedBounds!['y'],
          isLogical: false,
        );
      }
      _isCompact = false;
    }

    notifyListeners();
    return _isCompact;
  }

  Future<bool> setPinned(bool pinned) async {
    final desktop = await isDesktopCheck();
    if (!desktop) return false;
    _isAlwaysOnTop = await onSetAlwaysOnTop(pinned);
    notifyListeners();
    return _isAlwaysOnTop;
  }
}
