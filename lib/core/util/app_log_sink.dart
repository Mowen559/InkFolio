import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../config/app_directory_resolver.dart';
import '../logging/error_log_service.dart';

/// 应用级调试日志落盘通道
///
/// 目的：MCP 的 `get_error_logs` 读的是 `<support>/logs/error-<date>.log`，
/// 而 `debugPrint` 只进 logcat，手机没接 adb 时根本看不到。
/// 这里把关键链路（[PngHls] / [Crypto]）同时写进同一个日志文件，MCP 一读就能取证。
///
/// 目录解析优先复用 [ErrorLogService.instance.logDir]（与 MCP 读取器同一路径），
/// 未初始化时回退 [AppDirectoryResolver.resolveSupportDirectory] / logs。
/// 解析失败不永久禁用通道——下一次调用仍会重试，避免"静默失明"。
///
/// 写入串行化：实测并发 `writeAsString(mode: append)` 会以同一偏移落盘互相覆盖
/// （89B 的 `[require call]` 行截掉 149B 自检行的前缀，只剩 60B 尾巴），
/// 所以所有 write 必须经过静态队列排队，逐条追加。
class AppLogSink {
  AppLogSink._();

  static String? _dirPath;
  static Future<void> _writeChain = Future<void>.value();

  /// 解析并缓存日志目录；失败返回 null（不缓存失败结果，允许重试）。
  static Future<String?> ensureDir() async {
    final cached = _dirPath;
    if (cached != null && cached.isNotEmpty) return cached;
    try {
      final existing = ErrorLogService.instance.logDir;
      if (existing != null && existing.isNotEmpty) {
        _dirPath = existing;
        return existing;
      }
    } catch (_) {}
    try {
      final support = await AppDirectoryResolver.resolveSupportDirectory();
      final dir = Directory('${support.path}${Platform.pathSeparator}logs');
      if (!dir.existsSync()) dir.createSync(recursive: true);
      _dirPath = dir.path;
      return dir.path;
    } catch (_) {}
    // hiker-isolate 等后台 isolate 没有插件通道（path_provider 会抛 MissingPluginException），
    // 用 Android 进程临时目录反推 <data>/files/logs（systemTemp = <data>/cache）。
    try {
      if (Platform.isAndroid) {
        final dataDir = Directory.systemTemp.parent;
        final dir = Directory('${dataDir.path}${Platform.pathSeparator}files${Platform.pathSeparator}logs');
        if (!dir.existsSync()) dir.createSync(recursive: true);
        _dirPath = dir.path;
        return dir.path;
      }
    } catch (_) {}
    return null;
  }

  /// 同步读取当前已解析的日志目录（供自检日志展示）。
  static String? get currentDir => _dirPath;

  @visibleForTesting
  static void setDirForTest(String? dir) {
    _dirPath = dir;
  }

  @visibleForTesting
  static Future<void> flushForTest() => _writeChain;

  static Future<void> write(String tag, String message) {
    final line = '[${DateTime.now().toIso8601String()}] $tag $message';
    debugPrint(line);
    final task = _writeChain.then((_) => _appendLine(line));
    _writeChain = task.then((_) {}, onError: (_) {});
    return task;
  }

  static Future<void> _appendLine(String line) async {
    try {
      final dir = await ensureDir();
      if (dir == null || dir.isEmpty) return;
      final now = DateTime.now();
      final name = 'error-${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}.log';
      final file = File('$dir${Platform.pathSeparator}$name');
      await file.writeAsString('$line\n', mode: FileMode.append, flush: true);
    } catch (_) {
      // 单次写失败只丢这一条，不永久关闭通道
    }
  }

  static void fire(String tag, String message) {
    unawaited(write(tag, message));
  }
}
