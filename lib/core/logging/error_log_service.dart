import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../config/app_directory_resolver.dart';

class ErrorLogStats {
  const ErrorLogStats({
    required this.logDir,
    required this.fileCount,
    required this.totalBytes,
  });

  final String logDir;
  final int fileCount;
  final int totalBytes;

  String get formattedSize {
    if (totalBytes < 1024) return '$totalBytes B';
    if (totalBytes < 1024 * 1024) return '${(totalBytes / 1024).toStringAsFixed(1)} KB';
    return '${(totalBytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}

/// 独立错误日志服务：仅将错误级别日志按天写入 `<AppSupport>/logs/error-YYYY-MM-DD.log`，并支持自动/手动清理。
class ErrorLogService {
  ErrorLogService._();
  @visibleForTesting
  ErrorLogService.forTesting({String? logDir}) : _logDir = logDir;
  static final ErrorLogService instance = ErrorLogService._();

  static final RegExp _dailyNamePattern = RegExp(r'^error-(\d{4}-\d{2}-\d{2})\.log$');
  static final RegExp _errorHintPattern = RegExp(
    r'(Exception|Error:|失败|异常|错误|errno\s*=)',
    caseSensitive: false,
  );

  String? _logDir;
  int _retentionDays = 7;
  bool _debugPrintHooked = false;
  DebugPrintCallback? _origDebugPrint;
  Future<void> _writeQueue = Future<void>.value();

  String? get logDir => _logDir;

  Future<void> init({Directory? baseDirOverride, int retentionDays = 7}) async {
    _retentionDays = retentionDays;
    try {
      final base = baseDirOverride ?? await AppDirectoryResolver.resolveSupportDirectory();
      final dir = Directory(p.join(base.path, 'logs'));
      if (!dir.existsSync()) dir.createSync(recursive: true);
      _logDir = dir.path;
      await purgeExpiredLogs();
    } catch (_) {}
  }

  void installDebugPrintHook() {
    if (_debugPrintHooked) return;
    _debugPrintHooked = true;
    _origDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      _origDebugPrint?.call(message, wrapWidth: wrapWidth);
      captureDebugPrint(message);
    };
  }

  void captureDebugPrint(String? message) {
    if (message == null || message.trim().isEmpty) return;
    if (_errorHintPattern.hasMatch(message)) {
      logError(message);
    }
  }

  static String formatDateKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  static String? dateKeyFromDailyLogFileName(String name) =>
      _dailyNamePattern.firstMatch(name)?.group(1);

  String? getDailyLogFilePath([DateTime? now]) {
    if (_logDir == null) return null;
    return p.join(_logDir!, 'error-${formatDateKey(now ?? DateTime.now())}.log');
  }

  /// 等待所有在途异步错误日志落盘完成（测试或统计查询前调用）
  Future<void> flush() => _writeQueue;

  void logError(String message, [Object? error, StackTrace? stack, DateTime? now]) {
    final filePath = getDailyLogFilePath(now);
    if (filePath == null) return;
    final ts = (now ?? DateTime.now()).toIso8601String();
    final buf = StringBuffer('[$ts] $message');
    if (error != null) buf.write('\n  error: $error');
    if (stack != null) buf.write('\n  stack: $stack');
    buf.writeln();
    final entry = buf.toString();
    _writeQueue = _writeQueue.then((_) async {
      try {
        await File(filePath).writeAsString(entry, mode: FileMode.append, flush: false);
      } catch (_) {}
    });
  }

  Future<int> purgeExpiredLogs([DateTime? now]) async {
    if (_logDir == null) return 0;
    final dir = Directory(_logDir!);
    if (!dir.existsSync()) return 0;
    final cutoff = (now ?? DateTime.now()).subtract(Duration(days: _retentionDays));
    var removed = 0;
    try {
      for (final entity in dir.listSync()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (!_dailyNamePattern.hasMatch(name)) continue;
        final stat = entity.statSync();
        if (stat.modified.isBefore(cutoff)) {
          entity.deleteSync();
          removed++;
        }
      }
    } catch (_) {}
    return removed;
  }

  Future<ErrorLogStats> getStats() async {
    await flush();
    final dirPath = _logDir ?? '';
    if (dirPath.isEmpty) {
      return const ErrorLogStats(logDir: '', fileCount: 0, totalBytes: 0);
    }
    final dir = Directory(dirPath);
    if (!dir.existsSync()) {
      return ErrorLogStats(logDir: dirPath, fileCount: 0, totalBytes: 0);
    }
    var count = 0;
    var bytes = 0;
    try {
      for (final entity in dir.listSync()) {
        if (entity is File && p.basename(entity.path).startsWith('error-') && entity.path.endsWith('.log')) {
          count++;
          bytes += entity.lengthSync();
        }
      }
    } catch (_) {}
    return ErrorLogStats(logDir: dirPath, fileCount: count, totalBytes: bytes);
  }

  Future<({int count, int freedBytes})> clearLogs() async {
    await flush();
    if (_logDir == null) return (count: 0, freedBytes: 0);
    final dir = Directory(_logDir!);
    if (!dir.existsSync()) return (count: 0, freedBytes: 0);
    var count = 0;
    var freed = 0;
    try {
      for (final entity in dir.listSync()) {
        if (entity is File && p.basename(entity.path).startsWith('error-') && entity.path.endsWith('.log')) {
          freed += entity.lengthSync();
          entity.deleteSync();
          count++;
        }
      }
    } catch (_) {}
    return (count: count, freedBytes: freed);
  }
}
