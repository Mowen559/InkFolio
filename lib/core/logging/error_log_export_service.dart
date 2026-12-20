import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'error_log_mcp_reader.dart';
import 'error_log_service.dart';

class ErrorLogExportBundle {
  const ErrorLogExportBundle({
    required this.fileCount,
    required this.fileName,
    required this.bytes,
  });

  final int fileCount;
  final String fileName;
  final Uint8List bytes;

  int get byteSize => bytes.length;
}

class ErrorLogExportService {
  ErrorLogExportService._();
  static final instance = ErrorLogExportService._();

  static String buildFileName([DateTime? now]) =>
      'deepcloud-error-logs-${ErrorLogService.formatDateKey(now ?? DateTime.now())}.txt';

  Future<ErrorLogExportBundle?> buildBundle({
    ErrorLogService? service,
    DateTime? now,
  }) async {
    final logs = service ?? ErrorLogService.instance;
    await logs.flush();
    final logDir = logs.logDir;
    if (logDir == null || logDir.isEmpty) return null;

    final directory = Directory(logDir);
    if (!await directory.exists()) return null;
    final files = await directory
        .list(followLinks: false)
        .where((entry) =>
            entry is File &&
            ErrorLogService.dateKeyFromDailyLogFileName(
                    p.basename(entry.path)) !=
                null)
        .cast<File>()
        .toList();
    files.sort((a, b) => _dateKey(a).compareTo(_dateKey(b)));
    if (files.isEmpty) return null;

    final contents = StringBuffer('DeepCloud 客户端错误日志\n');
    for (final file in files) {
      contents.writeln('\n===== ${_dateKey(file)} =====');
      await for (final line in file
          .openRead()
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        contents.writeln(ErrorLogMcpReader.redact(line));
      }
    }
    final bytes = Uint8List.fromList(utf8.encode(contents.toString()));
    return ErrorLogExportBundle(
      fileCount: files.length,
      fileName: buildFileName(now),
      bytes: bytes,
    );
  }

  String _dateKey(File file) =>
      ErrorLogService.dateKeyFromDailyLogFileName(p.basename(file.path))!;
}
