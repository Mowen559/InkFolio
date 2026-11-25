import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../../engine/bridge/engine_filesystem_bridge.dart';

/// 文件魔数探测类型
enum HikerFileSignature { zip, sqlite, text }

/// 海阔压缩包安全解压、防 Zip-Slip 校验与 SharedPrefs 解析工具集
class HikerArchiveExtractUtils {
  HikerArchiveExtractUtils._();

  static const int maxArchiveEntries = 10000;
  static const int maxArchiveBytes = 512 * 1024 * 1024; // 512 MB

  /// 探测文件二进制签名（优先按魔数识别，防止 .hiker / .hkzip / .hkpkg 后缀混淆）
  static Future<HikerFileSignature> detectFileSignature(String filePath) async {
    final file = File(filePath);
    if (!await file.exists()) return HikerFileSignature.text;
    final raf = await file.open();
    try {
      final header = await raf.read(16);
      if (header.length >= 4 &&
          header[0] == 0x50 &&
          header[1] == 0x4B &&
          (header[2] == 0x03 || header[2] == 0x05 || header[2] == 0x07)) {
        return HikerFileSignature.zip;
      }
      if (header.length >= 15) {
        final sig = utf8.decode(header.sublist(0, 15), allowMalformed: true);
        if (sig == 'SQLite format 3') {
          return HikerFileSignature.sqlite;
        }
      }
    } finally {
      await raf.close();
    }
    return HikerFileSignature.text;
  }

  /// 校验压缩包条目路径，彻底阻断 Zip-Slip 目录穿透
  static String validateArchiveEntryPath(String rawName) {
    final normalized = rawName.replaceAll('\\', '/').trim();
    if (normalized.isEmpty || normalized.contains('\u0000')) {
      throw FormatException('压缩包包含非法空路径或空字节条目: $rawName');
    }
    if (normalized.startsWith('/') || RegExp(r'^[a-zA-Z]:').hasMatch(normalized)) {
      throw FormatException('压缩包包含不安全的绝对路径条目: $rawName');
    }
    final segments = normalized.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.any((s) => s == '..')) {
      throw FormatException('压缩包包含目录穿透路径 (Zip-Slip): $rawName');
    }
    return segments.join('/');
  }

  /// 安全解压 ZIP 文件到目标目录，返回解压出的普通文件数
  static Future<int> extractZipFileToDir(String zipPath, String targetDir) async {
    final bytes = await File(zipPath).readAsBytes();
    return extractZipBytesToDir(bytes, targetDir);
  }

  /// 安全解压 ZIP 字节流到目标目录，带条目数与解压总大小护栏
  static Future<int> extractZipBytesToDir(List<int> bytes, String targetDir) async {
    final archive = ZipDecoder().decodeBytes(bytes);
    if (archive.length > maxArchiveEntries) {
      throw const FormatException('压缩包文件数量超出安全上限 (10000)');
    }

    int totalBytes = 0;
    for (final entry in archive) {
      if (entry.name.trim().isEmpty) continue;
      validateArchiveEntryPath(entry.name);
      if (entry.isFile) {
        totalBytes += entry.size;
        if (totalBytes > maxArchiveBytes) {
          throw const FormatException('压缩包解压体积超出安全上限 (512 MB)');
        }
      }
    }

    final rootDir = Directory(targetDir);
    await rootDir.create(recursive: true);
    final canonicalRoot = p.normalize(rootDir.absolute.path);
    int fileCount = 0;

    for (final entry in archive) {
      final raw = entry.name.trim();
      if (raw.isEmpty) continue;
      final safeRel = validateArchiveEntryPath(raw);
      if (safeRel.isEmpty) continue;
      final outPath = p.normalize(p.join(canonicalRoot, p.joinAll(safeRel.split('/'))));
      if (!p.isWithin(canonicalRoot, outPath) && outPath != canonicalRoot) {
        throw FormatException('解压目标越界: $raw');
      }

      if (entry.isFile) {
        final outFile = File(outPath);
        await outFile.parent.create(recursive: true);
        final content = entry.content;
        if (content is List<int>) {
          await outFile.writeAsBytes(content, flush: false);
        }
        fileCount++;
      } else {
        await Directory(outPath).create(recursive: true);
      }
    }
    return fileCount;
  }

  /// 解析沙箱文件根目录（与 hiker://files/ 100% 对齐）
  static Future<String> resolveSandboxFilesRoot({String? override}) async {
    final custom = override?.trim();
    if (custom != null && custom.isNotEmpty) {
      await Directory(custom).create(recursive: true);
      return custom;
    }
    final persistent = EngineFileSystemBridge.persistentRootDirectory?.trim();
    if (persistent != null && persistent.isNotEmpty) {
      await Directory(persistent).create(recursive: true);
      return persistent;
    }
    final support = await getApplicationSupportDirectory();
    final root = p.join(support.path, 'deepcloud_hiker_files');
    await Directory(root).create(recursive: true);
    return root;
  }

  /// 递归拷贝目录树（跳过符号链接，返回成功拷贝的文件数）
  static Future<int> copyDirectoryContents(String srcPath, String dstPath) async {
    final srcDir = Directory(srcPath);
    if (!await srcDir.exists()) return 0;
    final dstDir = Directory(dstPath);
    await dstDir.create(recursive: true);
    final canonicalDst = p.normalize(dstDir.absolute.path);
    int copied = 0;

    await for (final entity in srcDir.list(recursive: true, followLinks: false)) {
      if (entity is Link || entity is! File) continue;
      final rel = p.relative(entity.path, from: srcDir.path);
      final targetPath = p.normalize(p.join(canonicalDst, rel));
      if (!p.isWithin(canonicalDst, targetPath)) continue;
      final outFile = File(targetPath);
      await outFile.parent.create(recursive: true);
      await entity.copy(outFile.path);
      copied++;
    }
    return copied;
  }

  /// 递归查找匹配条件的全部文件
  static Future<List<File>> findFilesRecursive(
    String rootPath,
    bool Function(File file, String lowerName) predicate,
  ) async {
    final dir = Directory(rootPath);
    if (!await dir.exists()) return [];
    final results = <File>[];
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is Link || entity is! File) continue;
      final lower = p.basename(entity.path).toLowerCase();
      if (predicate(entity, lower)) {
        results.add(entity);
      }
    }
    results.sort((a, b) => a.path.compareTo(b.path));
    return results;
  }

  /// 解析海阔备份中的 shared_prefs 文件（同时兼容 JSON 与 Android SharedPreferences XML）
  static Future<Map<String, String>> parseSharedPrefsFile(File file) async {
    final out = <String, String>{};
    final lower = p.basename(file.path).toLowerCase();
    final raw = (await file.readAsString()).replaceFirst('\uFEFF', '').trim();
    if (raw.isEmpty) return out;

    if (lower.endsWith('.json')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final key = entry.key.toString().trim();
            if (key.isEmpty || key == 'sysUa') continue;
            final val = entry.value;
            if (val == null) continue;
            out[_normalizePrefKey(key)] =
                (val is String || val is num || val is bool) ? val.toString() : jsonEncode(val);
          }
        }
      } catch (_) {}
      return out;
    }

    if (lower.endsWith('.xml')) {
      final stringTagRe = RegExp(
        r'''<string\s+name="([^"]+)"[^>]*>([\s\S]*?)<\/string>''',
        caseSensitive: false,
      );
      for (final m in stringTagRe.allMatches(raw)) {
        final key = _unescapeXml(m.group(1) ?? '').trim();
        if (key.isEmpty || key == 'sysUa') continue;
        out[_normalizePrefKey(key)] = _unescapeXml(m.group(2) ?? '');
      }
      final primitiveTagRe = RegExp(
        r'''<(?:int|long|float|boolean)\s+name="([^"]+)"\s+value="([^"]*)"\s*\/?>''',
        caseSensitive: false,
      );
      for (final m in primitiveTagRe.allMatches(raw)) {
        final key = _unescapeXml(m.group(1) ?? '').trim();
        if (key.isEmpty || key == 'sysUa') continue;
        out[_normalizePrefKey(key)] = _unescapeXml(m.group(2) ?? '');
      }
    }
    return out;
  }

  static String _normalizePrefKey(String rawKey) {
    if (rawKey.contains('@') && !rawKey.startsWith('my:')) {
      final idx = rawKey.indexOf('@');
      return 'my:${rawKey.substring(0, idx)}:${rawKey.substring(idx + 1)}';
    }
    return rawKey;
  }

  static String _unescapeXml(String value) => value
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&amp;', '&');

  /// 安全清洗规则名作为子目录名
  static String sanitizeFolderName(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .replaceAll('..', '_');
    return cleaned.isEmpty ? 'HikerPackage' : cleaned;
  }
}
