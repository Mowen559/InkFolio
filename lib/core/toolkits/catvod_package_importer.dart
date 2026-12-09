import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import '../engine/bridge/engine_filesystem_bridge.dart';
import 'toolkit_models.dart';
import 'tvbox_live_parser.dart';

/// CatVod / 猫源本地目录及 ZIP 包识别与沙箱导入器
class CatVodPackageImporter {
  CatVodPackageImporter._();

  static bool looksLikeCatVodIndex(String jsText) =>
      jsText.contains('catServerFactory') ||
      RegExp(r'\bexport\b.*\bfunction\s+start\b|exports\.start\s*=|start\s*\(').hasMatch(jsText);

  /// 探测 ZIP 归档是否为 CatVod 包（根级或单子目录内含 index.js），命中则整体解包注册
  static Future<ToolkitResourceEntry?> tryImportZip(
    String zipPath,
    Archive archive, {
    String? sandboxBaseOverride,
  }) async {
    final indexEntries = archive.files
        .where((f) => f.isFile && p.basename(f.name).toLowerCase() == 'index.js')
        .toList();
    if (indexEntries.isEmpty) return null;

    ArchiveFile? matchedIndex;
    for (final f in indexEntries) {
      final text = utf8.decode(f.content as List<int>, allowMalformed: true);
      if (looksLikeCatVodIndex(text)) {
        matchedIndex = f;
        break;
      }
    }
    if (matchedIndex == null) return null;

    final slug = _safeSlug(p.basenameWithoutExtension(zipPath));
    final rootDir = await _resolveTargetDir(slug, sandboxBaseOverride: sandboxBaseOverride);
    final prefix = p.dirname(matchedIndex.name.replaceAll('\\', '/'));
    final cleanPrefix = (prefix == '.' || prefix.isEmpty) ? '' : '$prefix/';

    for (final f in archive.files) {
      if (!f.isFile) continue;
      final norm = f.name.replaceAll('\\', '/');
      if (norm.contains('..')) continue;
      final rel = cleanPrefix.isNotEmpty && norm.startsWith(cleanPrefix) ? norm.substring(cleanPrefix.length) : norm;
      final outFile = File(p.join(rootDir.path, rel.replaceAll('/', Platform.pathSeparator)));
      await outFile.parent.create(recursive: true);
      await outFile.writeAsBytes(f.content as List<int>, flush: true);
    }

    return ToolkitResourceEntry(
      id: TvBoxLiveParser.stableId('tvbox_cat', rootDir.path),
      kind: 'tvbox_cat',
      title: p.basenameWithoutExtension(zipPath),
      baseUrl: rootDir.path,
      group: 'CatVod 猫源',
    );
  }

  /// 检测目录本身是否为 CatVod 猫源目录，并镜像至持久化沙箱
  static Future<ToolkitResourceEntry?> tryImportDirectory(
    String sourceDirPath, {
    String? sandboxBaseOverride,
  }) async {
    final idxFile = File(p.join(sourceDirPath, 'index.js'));
    if (!await idxFile.exists()) return null;
    final text = await idxFile.readAsString();
    if (!looksLikeCatVodIndex(text)) return null;

    final name = p.basename(sourceDirPath);
    final targetDir = await _resolveTargetDir(_safeSlug(name), sandboxBaseOverride: sandboxBaseOverride);
    await _copyDirRecursive(Directory(sourceDirPath), targetDir);

    return ToolkitResourceEntry(
      id: TvBoxLiveParser.stableId('tvbox_cat', targetDir.path),
      kind: 'tvbox_cat',
      title: name,
      baseUrl: targetDir.path,
      group: 'CatVod 猫源',
    );
  }

  static Future<Directory> _resolveTargetDir(String slug, {String? sandboxBaseOverride}) async {
    final base = sandboxBaseOverride?.trim().isNotEmpty == true
        ? sandboxBaseOverride!.trim()
        : (EngineFileSystemBridge.persistentRootDirectory ?? Directory.systemTemp.path);
    final dir = Directory(p.join(base, 'rules', 'CatVodHub', slug));
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  static Future<void> _copyDirRecursive(Directory src, Directory dst) async {
    await for (final entity in src.list(followLinks: false)) {
      final base = p.basename(entity.path);
      if (entity is Directory) {
        if (base == '.git' || base == 'data') continue;
        final sub = Directory(p.join(dst.path, base));
        if (!await sub.exists()) await sub.create(recursive: true);
        await _copyDirRecursive(entity, sub);
      } else if (entity is File) {
        await entity.copy(p.join(dst.path, base));
      }
    }
  }

  static String _safeSlug(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^a-zA-Z0-9_\u4e00-\u9fff-]+'), '_').trim();
    return cleaned.isEmpty ? 'cat_src' : cleaned;
  }
}
