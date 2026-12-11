import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef WindowBoundsCommittedListener = void Function(Map<String, int> bounds);

/// 跨平台窗口服务与 Native 通信中枢
class WindowService {
  static const MethodChannel _channel = MethodChannel('deepcloud/window');
  static final Set<WindowBoundsCommittedListener> _boundsCommittedListeners =
      <WindowBoundsCommittedListener>{};
  static final Set<VoidCallback> _bossKeyListeners = <VoidCallback>{};
  static bool _inboundHandlerAttached = false;

  static void _ensureInboundHandler() {
    if (_inboundHandlerAttached || !isDesktop) return;
    _inboundHandlerAttached = true;
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  static Future<dynamic> _handleNativeCall(MethodCall call) async {
    switch (call.method) {
      case 'onWindowBoundsCommitted':
        final raw = call.arguments;
        if (raw is Map) {
          final parsed = <String, int>{
            for (final entry in raw.entries)
              if (entry.value is num)
                entry.key.toString(): (entry.value as num).round(),
          };
          for (final listener
              in List<WindowBoundsCommittedListener>.from(
                _boundsCommittedListeners,
              )) {
            listener(parsed);
          }
        }
        return null;
      case 'onBossKey':
        for (final listener in List<VoidCallback>.from(_bossKeyListeners)) {
          listener();
        }
        return null;
      default:
        return null;
    }
  }

  static void addBoundsCommittedListener(
    WindowBoundsCommittedListener listener,
  ) {
    _ensureInboundHandler();
    _boundsCommittedListeners.add(listener);
  }

  static void removeBoundsCommittedListener(
    WindowBoundsCommittedListener listener,
  ) {
    _boundsCommittedListeners.remove(listener);
  }

  static void addBossKeyListener(VoidCallback listener) {
    _ensureInboundHandler();
    _bossKeyListeners.add(listener);
  }

  static void removeBossKeyListener(VoidCallback listener) {
    _bossKeyListeners.remove(listener);
  }

  static bool get isDesktop =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  static bool get isWindows => !kIsWeb && Platform.isWindows;
  static bool get isMacOS => !kIsWeb && Platform.isMacOS;

  /// 最小化窗口 (仅桌面端生效)
  static Future<void> minimize() async {
    if (!isDesktop) return;
    try {
      await _channel.invokeMethod('minimize');
    } catch (_) {}
  }

  /// 最大化 / 还原窗口
  static Future<bool> maximize() async {
    if (!isDesktop) return false;
    try {
      final res = await _channel.invokeMethod<bool>('maximize');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 查询当前是否处于最大化状态
  static Future<bool> isMaximized() async {
    if (!isDesktop) return false;
    try {
      final res = await _channel.invokeMethod<bool>('isMaximized');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 关闭窗口
  static Future<void> close() async {
    if (!isDesktop) return;
    try {
      await _channel.invokeMethod('close');
    } catch (_) {}
  }

  /// 拖拽窗口移动 (用于自定义无边框顶栏)
  static Future<void> startDragging() async {
    if (!isWindows) return;
    try {
      await _channel.invokeMethod('startDragging');
    } catch (_) {}
  }

  /// 全屏切换
  static Future<bool> setFullscreen(bool fullscreen) async {
    if (!isDesktop) return false;
    try {
      final res = await _channel.invokeMethod<bool>(
        'setFullscreen',
        {'fullscreen': fullscreen},
      );
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 查询全屏状态
  static Future<bool> isFullscreen() async {
    if (!isDesktop) return false;
    try {
      final res = await _channel.invokeMethod<bool>('isFullscreen');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 设置窗口置顶状态（仅桌面端生效，移动端安全降级返回 false）
  static Future<bool> setAlwaysOnTop(bool alwaysOnTop) async {
    if (!isDesktop) return false;
    try {
      final res = await _channel.invokeMethod<bool>(
        'setAlwaysOnTop',
        {'alwaysOnTop': alwaysOnTop},
      );
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 读取当前窗口坐标与尺寸（仅桌面端生效）
  static Future<Map<String, int>?> getWindowBounds() async {
    if (!isDesktop) return null;
    try {
      final res = await _channel.invokeMapMethod<String, dynamic>('getWindowBounds');
      if (res == null) return null;
      return {
        'x': (res['x'] as num?)?.toInt() ?? 0,
        'y': (res['y'] as num?)?.toInt() ?? 0,
        'width': (res['width'] as num?)?.toInt() ?? 0,
        'height': (res['height'] as num?)?.toInt() ?? 0,
      };
    } catch (_) {
      return null;
    }
  }

  /// 调整窗口尺寸与位置（仅桌面端生效）
  static Future<bool> setWindowBounds({
    required int width,
    required int height,
    int? x,
    int? y,
    bool isLogical = false,
    int? minWidth,
    int? minHeight,
  }) async {
    if (!isDesktop) return false;
    try {
      final res = await _channel.invokeMethod<bool>('setWindowBounds', {
        'width': width,
        'height': height,
        if (x != null) 'x': x,
        if (y != null) 'y': y,
        'isLogical': isLogical,
        if (minWidth != null) 'minWidth': minWidth,
        if (minHeight != null) 'minHeight': minHeight,
      });
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 设置桌面窗口宽高比与最小逻辑尺寸约束（aspectRatio <= 0 表示解除比例锁定）
  static Future<bool> setWindowConstraints({
    double aspectRatio = 0.0,
    int minWidth = 320,
    int minHeight = 420,
  }) async {
    if (!isWindows) return false;
    _ensureInboundHandler();
    try {
      final res = await _channel.invokeMethod<bool>('setWindowConstraints', {
        'aspectRatio': aspectRatio,
        'minWidth': minWidth,
        'minHeight': minHeight,
      });
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 设置窗口透明度（0.25 ~ 1.0，仅 Windows 生效）
  static Future<bool> setWindowOpacity(double opacity) async {
    if (!isWindows) return false;
    final clamped = opacity.clamp(0.25, 1.0).toDouble();
    try {
      final res = await _channel.invokeMethod<bool>(
        'setWindowOpacity',
        {'opacity': clamped},
      );
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 注册全局老板键热键（仅 Windows 生效，返回 {registered, label}）
  static Future<({bool registered, String label})> registerBossHotKey() async {
    if (!isWindows) return (registered: false, label: '');
    _ensureInboundHandler();
    try {
      final res = await _channel.invokeMethod<Map<Object?, Object?>>(
        'registerBossHotKey',
      );
      if (res == null) return (registered: false, label: '');
      return (
        registered: res['registered'] == true,
        label: res['label']?.toString() ?? '',
      );
    } catch (_) {
      return (registered: false, label: '');
    }
  }

  /// 注销全局老板键热键（仅 Windows 生效）
  static Future<bool> unregisterBossHotKey() async {
    if (!isWindows) return false;
    try {
      final res = await _channel.invokeMethod<bool>('unregisterBossHotKey');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 从最小化或隐藏状态恢复窗口并置前（仅桌面端生效）
  static Future<bool> restoreWindow() async {
    if (!isDesktop) return false;
    try {
      final res = await _channel.invokeMethod<bool>('restoreWindow');
      return res ?? false;
    } catch (_) {
      return false;
    }
  }
}
