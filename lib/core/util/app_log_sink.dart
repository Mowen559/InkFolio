import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 应用级调试日志落盘通道
///
/// 目的：MCP 的 `get_error_logs` 读的是 `<support>/logs/error-<date>.log`，
/// 而 `debugPrint` 只进 logcat，手机没接 adb 时根本看不到。
/// 这里把关键链路（[PngHls] / [Crypto]）同时写进同一个日志文件，MCP 一读就能取证。
class AppLogSink {
  AppLogSink._();

  static bool _disabled = false;

  static Future<void> write(String tag, String message) async {
    if (_disabled) return;
    final line = '[${DateTime.now().toIso8601String()}] $tag $message';
    debugPrint(line);
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory('${support.path}${Platform.pathSeparator}logs');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      final now = DateTime.now();
      final name = 'error-${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}.log';
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      await file.writeAsString('$line\n', mode: FileMode.append, flush: true);
    } catch (_) {
      _disabled = true;
    }
  }

  static void fire(String tag, String message) {
    unawaited(write(tag, message));
  }
}
