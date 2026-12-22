import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../config/appearance_config_service.dart';
import '../theme/dcskin_adapter.dart';

/// 宿主操作系统主题明暗与强调色实时监听器（严格局部 Opt-In + WCAG 对比度归一化）。
class OsThemeBridge extends ChangeNotifier {
  OsThemeBridge._();
  static final OsThemeBridge instance = OsThemeBridge._();

  static const MethodChannel _channel = MethodChannel('com.deepcloud/os_controls');

  @visibleForTesting
  Future<Color?> Function()? debugOsAccentReader;
  @visibleForTesting
  Brightness Function()? debugBrightnessReader;

  Brightness _lastBrightness = Brightness.dark;
  Color? _lastOsAccent;
  bool _attached = false;
  VoidCallback? _prevBrightnessHandler;

  Brightness get lastBrightness => _lastBrightness;
  Color? get lastOsAccent => _lastOsAccent;
  bool get isAttached => _attached;

  /// 读取当前宿主系统亮度。
  Brightness currentPlatformBrightness() {
    if (debugBrightnessReader != null) return debugBrightnessReader!();
    return WidgetsBinding.instance.platformDispatcher.platformBrightness;
  }

  /// 查询当前宿主系统强调色；无原生通道支持时安全返回 null。
  Future<Color?> readOsAccentColor() async {
    try {
      if (debugOsAccentReader != null) {
        final raw = await debugOsAccentReader!();
        return raw == null ? null : DcSkinAdapter.normalizeContrastColor(raw);
      }
      final result = await _channel.invokeMethod<dynamic>('getAccentColor');
      if (result is int && result != 0) {
        return DcSkinAdapter.normalizeContrastColor(Color(result));
      }
      if (result is String && result.trim().isNotEmpty) {
        final parsed = DcSkinAdapter.importFromJson('{"primary":"${result.trim()}"}');
        return parsed?.primaryColor;
      }
    } catch (_) {}
    return null;
  }

  /// 挂载平台亮度与强调色同步监听（可多次幂等调用）。
  void attach([AppearanceConfigService? service]) {
    if (_attached) return;
    _attached = true;
    final dispatcher = WidgetsBinding.instance.platformDispatcher;
    _lastBrightness = currentPlatformBrightness();
    _prevBrightnessHandler = dispatcher.onPlatformBrightnessChanged;
    dispatcher.onPlatformBrightnessChanged = () {
      _prevBrightnessHandler?.call();
      unawaited(syncFromOs(service ?? AppearanceConfigService.instance));
    };
    unawaited(syncFromOs(service ?? AppearanceConfigService.instance));
  }

  /// 卸载测试回调或监听器。
  void detach() {
    if (!_attached) return;
    WidgetsBinding.instance.platformDispatcher.onPlatformBrightnessChanged = _prevBrightnessHandler;
    _prevBrightnessHandler = null;
    _attached = false;
  }

  /// 主动从宿主系统拉取明暗与强调色，仅当开启 `followOsAccent` 时刷新配色。
  Future<void> syncFromOs([AppearanceConfigService? service]) async {
    final target = service ?? AppearanceConfigService.instance;
    final nextBrightness = currentPlatformBrightness();
    final nextAccent = await readOsAccentColor();
    final changed = nextBrightness != _lastBrightness || nextAccent?.value != _lastOsAccent?.value;
    _lastBrightness = nextBrightness;
    if (nextAccent != null) _lastOsAccent = nextAccent;
    if (target.followOsAccent && nextAccent != null) {
      await target.applyOsAccentUpdate(nextAccent);
    }
    if (changed) notifyListeners();
  }
}
