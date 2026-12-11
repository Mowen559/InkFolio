import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import '../rules/authoring/authoring_output.dart';
import 'error_log_service.dart';

/// 面向 MCP 的只读错误日志读取器：负责路径发现、安全日期校验、关键字过滤、脱敏与字节预算截断。
class ErrorLogMcpReader {
  ErrorLogMcpReader._();

  static const int defaultTailLines = 100;
  static const int maxTailLines = 500;
  static const int maxOutputBytes = 32768;
  static final RegExp _dateKeyRe = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static final RegExp _dailyFileRe = RegExp(r'^error-(\d{4}-\d{2}-\d{2})\.log$');
  static final RegExp _secretExtraRe = RegExp(
    r'(password|secret)\s*([:=])\s*([^\r\n]+)',
    caseSensitive: false,
  );

  static String redact(String line) {
    final base = AuthoringOutput.redact(line);
    return base.replaceAllMapped(_secretExtraRe, (m) => '${m[1]}${m[2]}[REDACTED]');
  }

  static String resolveDateKey(String? rawDate) {
    final clean = rawDate?.trim() ?? '';
    if (clean.isEmpty) return ErrorLogService.formatDateKey(DateTime.now());
    if (!_dateKeyRe.hasMatch(clean)) {
      throw FormatException('无效的日期参数 date: $clean，必须为 YYYY-MM-DD 格式');
    }
    return clean;
  }

  static List<Map<String, dynamic>> listDailyFiles(String logDir, {int limit = 14}) {
    if (logDir.isEmpty) return const [];
    final dir = Directory(logDir);
    if (!dir.existsSync()) return const [];
    final files = <Map<String, dynamic>>[];
    try {
      for (final entity in dir.listSync()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        final match = _dailyFileRe.firstMatch(name);
        if (match == null) continue;
        final stat = entity.statSync();
        files.add({
          'date': match.group(1),
          'name': name,
          'path': entity.path,
          'sizeBytes': stat.size,
          'modifiedAt': stat.modified.toIso8601String(),
        });
      }
    } catch (_) {}
    files.sort((a, b) => (b['date'] as String).compareTo(a['date'] as String));
    return files.take(limit).toList();
  }

  static Map<String, dynamic> buildPathSummary(ErrorLogService service, {int maxFiles = 14}) {
    final logDir = service.logDir ?? '';
    final todayPath = service.getDailyLogFilePath() ?? '';
    final todayExists = todayPath.isNotEmpty && File(todayPath).existsSync();
    final files = listDailyFiles(logDir, limit: maxFiles);
    var totalBytes = 0;
    for (final f in files) {
      totalBytes += (f['sizeBytes'] as int? ?? 0);
    }
    return {
      'logDir': logDir,
      'todayErrorLogPath': todayPath,
      'todayExists': todayExists,
      'fileCount': files.length,
      'totalBytes': totalBytes,
      'files': files,
    };
  }

  static Map<String, dynamic> readLogs({
    ErrorLogService? service,
    String? date,
    int? tailLines,
    String? keyword,
  }) {
    final svc = service ?? ErrorLogService.instance;
    final dateKey = resolveDateKey(date);
    final logDir = svc.logDir ?? '';
    final filePath = logDir.isEmpty ? '' : p.join(logDir, 'error-$dateKey.log');
    final limit = (tailLines ?? defaultTailLines).clamp(1, maxTailLines);
    final kw = keyword?.trim().toLowerCase() ?? '';
    final availableFiles = listDailyFiles(logDir);

    if (filePath.isEmpty || !File(filePath).existsSync()) {
      return {
        'logDir': logDir,
        'date': dateKey,
        'filePath': filePath,
        'exists': false,
        'totalLines': 0,
        'returnedLines': 0,
        'truncated': false,
        'redacted': true,
        'lines': const <String>[],
        'availableFiles': availableFiles,
      };
    }

    final rawLines = File(filePath).readAsLinesSync().where((l) => l.isNotEmpty).toList();
    final matched = kw.isEmpty
        ? rawLines
        : rawLines.where((l) => l.toLowerCase().contains(kw)).toList();
    final tail = matched.length <= limit ? matched : matched.sublist(matched.length - limit);
    final redactedLines = tail.map(redact).toList();
    final trimmed = _trimToByteBudget(redactedLines);

    return {
      'logDir': logDir,
      'date': dateKey,
      'filePath': filePath,
      'exists': true,
      'totalLines': matched.length,
      'returnedLines': trimmed.lines.length,
      'truncated': trimmed.truncated || matched.length > tail.length,
      'redacted': true,
      'lines': trimmed.lines,
      'availableFiles': availableFiles,
    };
  }

  static ({List<String> lines, bool truncated}) _trimToByteBudget(List<String> lines) {
    final kept = <String>[];
    var bytes = 0;
    var truncated = false;
    for (var i = lines.length - 1; i >= 0; i--) {
      final lineBytes = utf8.encode('${lines[i]}\n').length;
      if (kept.isNotEmpty && bytes + lineBytes > maxOutputBytes) {
        truncated = true;
        break;
      }
      kept.add(lines[i]);
      bytes += lineBytes;
    }
    final ordered = kept.reversed.toList();
    if (!truncated && bytes > maxOutputBytes && ordered.length == 1) {
      truncated = true;
      final encoded = utf8.encode(ordered.first);
      ordered[0] = utf8.decode(encoded.sublist(encoded.length - maxOutputBytes), allowMalformed: true);
    }
    return (lines: ordered, truncated: truncated);
  }

  static String buildTodayMarkdown(ErrorLogService service) {
    final data = readLogs(service: service, tailLines: defaultTailLines);
    final logDir = data['logDir'] as String;
    final filePath = data['filePath'] as String;
    final exists = data['exists'] as bool;
    final lines = data['lines'] as List<String>;
    final buf = StringBuffer()
      ..writeln('# 客户端当日错误日志')
      ..writeln()
      ..writeln('- 日志目录: `${logDir.isEmpty ? "(未初始化)" : logDir}`')
      ..writeln('- 当日文件: `${filePath.isEmpty ? "(未初始化)" : filePath}`')
      ..writeln('- 文件存在: `$exists`')
      ..writeln();
    if (!exists || lines.isEmpty) {
      buf.writeln('> 当前暂无错误日志记录。');
    } else {
      buf
        ..writeln('## 最近 ${lines.length} 行（已脱敏）')
        ..writeln('```log')
        ..writeln(lines.join('\n'))
        ..writeln('```');
    }
    return buf.toString();
  }
}
