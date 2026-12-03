import 'package:flutter/foundation.dart';
import 'window_service.dart';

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
  })  : isDesktopCheck = isDesktopCheck ?? (() async => WindowService.isDesktop),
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
