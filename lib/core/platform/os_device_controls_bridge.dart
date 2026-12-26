import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 跨平台系统音量与亮度统一调节桥（支持无系统背光/无权限环境软件调光与媒体音量兜底）。
class OsDeviceControlsBridge extends ChangeNotifier {
  OsDeviceControlsBridge._();
  static final OsDeviceControlsBridge instance = OsDeviceControlsBridge._();

  static const MethodChannel _controlsChannel = MethodChannel('com.deepcloud/os_controls');
  static const MethodChannel _volumeChannel = MethodChannel('com.kurenai7968.volume_controller.method');
  static const double maxSoftDimmerOpacity = 0.80;

  @visibleForTesting
  Future<double?> Function()? systemVolumeGetter;
  @visibleForTesting
  Future<void> Function(double volume)? systemVolumeSetter;

  /// 运行时媒体主音量降级回调（系统通道不可用时由宿主播放器注入）。
  Future<void> Function(double volume)? mediaVolumeSetter;

  @visibleForTesting
  Future<double?> Function()? systemBrightnessGetter;
  @visibleForTesting
  Future<void> Function(double brightness)? systemBrightnessSetter;

  double _volume = 0.70;
  double _volumeBeforeMute = 0.70;
  bool _muted = false;
  bool _systemVolumeSupported = true;
  double _brightness = 1.0;
  bool _hardwareBrightnessSupported = true;
  Timer? _volumeDebounce;

  double get volume => _muted ? 0.0 : _volume;
  bool get isMuted => _muted;
  bool get isSystemVolumeSupported => _systemVolumeSupported;
  double get brightness => _brightness;
  bool get isHardwareBrightnessSupported => _hardwareBrightnessSupported;

  /// 当硬件背光不受支持或被拒绝时，自动映射为窗口级护眼暗度遮罩（上限 0.80）。
  double get softwareDimmerOpacity {
    if (_hardwareBrightnessSupported) return 0.0;
    return ((1.0 - _brightness) * maxSoftDimmerOpacity).clamp(0.0, maxSoftDimmerOpacity).toDouble();
  }

  /// 初始化并读取当前系统音量与亮度。
  Future<void> refreshState() async {
    try {
      final vol = systemVolumeGetter != null
          ? await systemVolumeGetter!()
          : await _volumeChannel.invokeMethod<double>('getVolume');
      if (vol != null && !vol.isNaN) {
        _volume = vol.clamp(0.0, 1.0);
        _muted = _volume <= 0.001;
        _systemVolumeSupported = true;
      }
    } catch (_) {
      _systemVolumeSupported = false;
    }
    try {
      final br = systemBrightnessGetter != null
          ? await systemBrightnessGetter!()
          : await _controlsChannel.invokeMethod<double>('getBrightness');
      if (br != null && !br.isNaN) {
        _brightness = br.clamp(0.0, 1.0);
        _hardwareBrightnessSupported = true;
      }
    } catch (_) {
      _hardwareBrightnessSupported = false;
    }
    notifyListeners();
  }

  /// 设置音量（0.0 ~ 1.0），内置 150ms 防抖；若系统通道不可用则自动降级至应用内媒体音量。
  void setVolume(double target, {bool immediate = false}) {
    final next = target.clamp(0.0, 1.0).toDouble();
    _volume = next;
    _muted = next <= 0.001;
    if (!_muted) _volumeBeforeMute = next;
    notifyListeners();

    _volumeDebounce?.cancel();
    if (immediate) {
      unawaited(_applyVolume(next));
    } else {
      _volumeDebounce = Timer(const Duration(milliseconds: 150), () {
        unawaited(_applyVolume(next));
      });
    }
  }

  /// 一键静音/恢复静音前音量。
  Future<void> toggleMute() async {
    if (_muted) {
      final restore = _volumeBeforeMute > 0.05 ? _volumeBeforeMute : 0.50;
      setVolume(restore, immediate: true);
    } else {
      if (_volume > 0.01) _volumeBeforeMute = _volume;
      setVolume(0.0, immediate: true);
    }
  }

  Future<void> _applyVolume(double v) async {
    try {
      if (systemVolumeSetter != null) {
        await systemVolumeSetter!(v);
      } else {
        await _volumeChannel.invokeMethod<void>('setVolume', {'volume': v, 'showSystemUI': false});
      }
      _systemVolumeSupported = true;
    } catch (_) {
      _systemVolumeSupported = false;
      try {
        await mediaVolumeSetter?.call(v);
      } catch (_) {}
      notifyListeners();
    }
  }

  /// 设置亮度（0.0 ~ 1.0）；硬件通道不支持时自动切换至软调光护眼遮罩，绝不抛异常。
  Future<void> setBrightness(double target) async {
    final next = target.clamp(0.05, 1.0).toDouble();
    _brightness = next;
    try {
      if (systemBrightnessSetter != null) {
        await systemBrightnessSetter!(next);
      } else {
        await _controlsChannel.invokeMethod<void>('setBrightness', {'brightness': next});
      }
      _hardwareBrightnessSupported = true;
    } catch (_) {
      _hardwareBrightnessSupported = false;
    }
    notifyListeners();
  }

  @visibleForTesting
  void resetForTesting() {
    _volumeDebounce?.cancel();
    _volumeDebounce = null;
    _volume = 0.70;
    _volumeBeforeMute = 0.70;
    _muted = false;
    _systemVolumeSupported = true;
    _brightness = 1.0;
    _hardwareBrightnessSupported = true;
    systemVolumeGetter = null;
    systemVolumeSetter = null;
    mediaVolumeSetter = null;
    systemBrightnessGetter = null;
    systemBrightnessSetter = null;
  }
}
