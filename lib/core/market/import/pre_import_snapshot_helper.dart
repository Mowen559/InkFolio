import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../database/app_database.dart';

/// 备份与归档导入前自动静默规则快照助手（最多保留 5 份，防误导入覆盖）
class PreImportSnapshotHelper {
  PreImportSnapshotHelper._();

  static Future<String?> captureIfNeeded({
    bool autoSnapshot = true,
    String? sandboxRootOverride,
    int maxKeep = 5,
  }) async {
    if (!autoSnapshot) return null;
    try {
      final rules = await AppDatabase.instance.getAllRules();
      if (rules.isEmpty) return null;

      final Directory baseDir;
      if (sandboxRootOverride != null && sandboxRootOverride.isNotEmpty) {
        baseDir = Directory(sandboxRootOverride);
      } else {
        baseDir = await getApplicationDocumentsDirectory();
      }
      final snapDir = Directory(p.join(baseDir.path, 'pre_import_snapshots'));
      if (!await snapDir.exists()) {
        await snapDir.create(recursive: true);
      }
      final stamp = DateTime.now().toIso8601String().replaceAll(RegExp(r'[:.]'), '-');
      final snapFile = File(p.join(snapDir.path, 'snapshot-$stamp.json'));
      final payload = jsonEncode({
        'createdAt': DateTime.now().millisecondsSinceEpoch,
        'count': rules.length,
        'rules': rules.map((r) => r.toMap()).toList(),
      });
      await snapFile.writeAsString(payload);

      final files = snapDir
          .listSync()
          .whereType<File>()
          .where((f) => p.basename(f.path).startsWith('snapshot-') && f.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
      while (files.length > maxKeep) {
        final oldest = files.removeAt(0);
        try {
          await oldest.delete();
        } catch (_) {}
      }
      return snapFile.path;
    } catch (e) {
      debugPrint('[PreImportSnapshot] 自动快照跳过: $e');
      return null;
    }
  }
}
