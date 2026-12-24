import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// iOS 可选 `NodeMobile`（L2）运行时动态探针与启动桥（`deepcloud/ios_node`）
///
/// 未开启 `include_ios_node` 的默认轻量包始终返回 `available == false`，
/// 从而由 `PlatformCapabilityMatrix` 与 `NeutralWorkerRuntimeBridge` 准确分流。
class IosNodeHostBridge {
  IosNodeHostBridge._();

  static const MethodChannel _channel = MethodChannel('deepcloud/ios_node');

  @visibleForTesting
  static bool? debugIsIosOverride;

  @visibleForTesting
  static Future<Map<String, dynamic>> Function(String method, Map<String, dynamic> args)?
      debugInvokeOverride;

  static bool? _cachedAvailable;

  static bool get _isIos => debugIsIosOverride ?? (!kIsWeb && Platform.isIOS);

  @visibleForTesting
  static void resetForTest() {
    debugIsIosOverride = null;
    debugInvokeOverride = null;
    _cachedAvailable = null;
  }

  /// 探测当前 iOS 包是否实际包含可执行的 `NodeMobile` 符号
  static Future<bool> isAvailable({bool refresh = false}) async {
    if (!refresh && _cachedAvailable != null) return _cachedAvailable!;
    if (!_isIos && debugInvokeOverride == null) return false;
    try {
      final raw = debugInvokeOverride != null
          ? await debugInvokeOverride!('probe', const {})
          : await _channel.invokeMethod<dynamic>('probe');
      final ok = raw is Map && raw['available'] == true;
      _cachedAvailable = ok;
      return ok;
    } catch (_) {
      _cachedAvailable = false;
      return false;
    }
  }

  /// 启动进程内 NodeMobile 宿主脚本（仅当 `isAvailable()` 为 true 时有效）
  static Future<Map<String, dynamic>> startHost(List<String> args) async {
    if (!_isIos && debugInvokeOverride == null) {
      return const {'ok': false, 'error': 'not ios'};
    }
    try {
      final raw = debugInvokeOverride != null
          ? await debugInvokeOverride!('start', {'args': args})
          : await _channel.invokeMethod<dynamic>('start', {'args': args});
      return raw is Map
          ? Map<String, dynamic>.from(raw)
          : const {'ok': false, 'error': 'empty reply'};
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }
}
