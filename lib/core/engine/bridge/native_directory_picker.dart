import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../../market/rule_clipboard_detector.dart';

/// 受管本地目录选择句柄（在 iOS 上持有 Security-Scoped 作用域，使用完后务必调用 [release]）
class PickedDirectoryHandle {
  final String path;
  final bool securityScoped;
  final Future<void> Function()? _onRelease;
  bool _released = false;

  PickedDirectoryHandle({
    required this.path,
    this.securityScoped = false,
    Future<void> Function()? onRelease,
  }) : _onRelease = onRelease;

  bool get isReleased => _released;

  Future<void> release() async {
    if (_released) return;
    _released = true;
    final fn = _onRelease;
    if (fn != null) {
      try {
        await fn();
      } catch (_) {}
    }
  }
}

/// 跨端统一原生目录选择器
///
/// - iOS：优先走自研 `deepcloud/ios_directory_picker`（现代 `UTType.folder` +
///   `startAccessingSecurityScopedResource` 托管 + `UIWindowScene` 防竞态）；
/// - 其他平台 / 缺原生插件环境：平滑回退至 `FilePicker.getDirectoryPath`。
class NativeDirectoryPicker {
  NativeDirectoryPicker._();

  static const MethodChannel _iosChannel =
      MethodChannel('deepcloud/ios_directory_picker');

  @visibleForTesting
  static Future<PickedDirectoryHandle?> Function(String? dialogTitle)?
      debugPickerOverride;

  @visibleForTesting
  static bool? debugIsIosOverride;

  @visibleForTesting
  static Future<String?> Function(String? dialogTitle)?
      debugFallbackPickerOverride;

  static bool get _useIosNativeBridge =>
      debugIsIosOverride ?? (!kIsWeb && Platform.isIOS);

  static Future<PickedDirectoryHandle?> pickDirectory({
    String? dialogTitle,
    String? initialDirectory,
  }) async {
    final override = debugPickerOverride;
    if (override != null) {
      return override(dialogTitle);
    }

    RuleClipboardDetector.instance.beginSuppress();
    try {
      if (_useIosNativeBridge) {
        final iosResult = await _pickViaIosBridge(
          initialDirectory: initialDirectory,
        );
        if (iosResult.handled) return iosResult.handle;
      }

      final fallback = debugFallbackPickerOverride;
      final picked = fallback != null
          ? await fallback(dialogTitle)
          : await FilePicker.getDirectoryPath(dialogTitle: dialogTitle);
      final clean = (picked ?? '').trim();
      if (clean.isEmpty) return null;
      return PickedDirectoryHandle(path: clean);
    } finally {
      RuleClipboardDetector.instance.endSuppress();
    }
  }

  static Future<({bool handled, PickedDirectoryHandle? handle})>
      _pickViaIosBridge({String? initialDirectory}) async {
    try {
      final raw = await _iosChannel.invokeMethod<dynamic>(
        'pickDirectory',
        <String, dynamic>{
          if (initialDirectory != null && initialDirectory.trim().isNotEmpty)
            'initialDirectory': initialDirectory.trim(),
        },
      );
      if (raw == null) {
        return (handled: true, handle: null);
      }
      if (raw is String) {
        final clean = raw.trim();
        if (clean.isEmpty) return (handled: true, handle: null);
        return (handled: true, handle: PickedDirectoryHandle(path: clean));
      }
      if (raw is Map) {
        final path = '${raw['path'] ?? ''}'.trim();
        if (path.isEmpty) return (handled: true, handle: null);
        final token = '${raw['token'] ?? ''}'.trim();
        final scoped = raw['scoped'] == true;
        return (
          handled: true,
          handle: PickedDirectoryHandle(
            path: path,
            securityScoped: scoped,
            onRelease: token.isNotEmpty ? () => _releaseIosScope(token) : null,
          ),
        );
      }
      return (handled: true, handle: null);
    } on MissingPluginException {
      return (handled: false, handle: null);
    }
  }

  static Future<void> _releaseIosScope(String token) async {
    try {
      await _iosChannel.invokeMethod<dynamic>(
        'releaseScope',
        <String, dynamic>{'token': token},
      );
    } catch (_) {}
  }
}
