import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../presentation/components/unified_import_sheet.dart';

/// 桌面端拖拽文件（`WM_DROPFILES`）与剪贴板文件（`CF_HDROP`）桥接器。
class DesktopFileDropBridge {
  DesktopFileDropBridge._();
  static final DesktopFileDropBridge instance = DesktopFileDropBridge._();

  static const MethodChannel _channel = MethodChannel('deepcloud/import_io');

  GlobalKey<NavigatorState>? _navigatorKey;
  bool _attached = false;

  void attach(GlobalKey<NavigatorState> navigatorKey) {
    _navigatorKey = navigatorKey;
    if (_attached || !Platform.isWindows) return;
    _attached = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onFilesDropped') {
        final raw = call.arguments;
        if (raw is List) {
          final paths = raw
              .map((e) => e?.toString().trim() ?? '')
              .where((s) => s.isNotEmpty)
              .toList(growable: false);
          if (paths.isNotEmpty) {
            final ctx = _navigatorKey?.currentContext;
            if (ctx != null && ctx.mounted) {
              await UnifiedImportSheet.show(ctx, initialFilePaths: paths);
            }
          }
        }
      }
    });
  }

  /// 读取 Windows 剪贴板中复制的文件列表（`CF_HDROP`），非 Windows 或无文件时返回空列表。
  static Future<List<String>> readClipboardFiles() async {
    if (!Platform.isWindows) return const [];
    try {
      final res = await _channel.invokeMethod<List<dynamic>>('readClipboardFiles');
      if (res == null) return const [];
      return res
          .map((e) => e?.toString().trim() ?? '')
          .where((s) => s.isNotEmpty)
          .toList(growable: false);
    } catch (_) {
      return const [];
    }
  }
}
