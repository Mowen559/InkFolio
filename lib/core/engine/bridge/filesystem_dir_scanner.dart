import 'dart:io';
import 'package:path/path.dart' as p;
import 'filesystem_path_resolver.dart';

class _DirCacheEntry {
  final int dirMtimeMs;
  final int cachedAtMs;
  final List<Map<String, dynamic>> items;
  _DirCacheEntry(this.dirMtimeMs, this.cachedAtMs, this.items);
}

/// 沙箱本地目录容错枚举与批处理扫描器
///
/// 支持符号链接/Windows Junction 安全解析、环路防死循环、Windows `/` 盘符枚举、单条目故障隔离与目录 mtime 短缓存。
class FilesystemDirScanner {
  FilesystemDirScanner._();

  static const int _cacheTtlMs = 2000;
  static const int _maxCacheBuckets = 32;
  static final Map<String, _DirCacheEntry> _dirCache = <String, _DirCacheEntry>{};

  static void invalidateCache([String? rawPath, String? ruleFilesDirectory]) {
    if (rawPath == null || rawPath.trim().isEmpty) {
      _dirCache.clear();
      return;
    }
    final resolved = FilesystemPathResolver.resolveReadableHikerFile(
      rawPath,
      ruleFilesDirectory: ruleFilesDirectory,
    );
    final dirPath = resolved?.parent.path ?? FilesystemPathResolver.sanitizeInputPath(rawPath);
    final norm = (Platform.isWindows ? dirPath.toLowerCase() : dirPath).replaceAll('\\', '/');
    _dirCache.removeWhere((key, _) => key.startsWith(norm) || norm.startsWith(key.split('|').first));
  }

  /// 查询可读文件/目录的精确状态（遵循链接目标真实类型）
  static Map<String, dynamic> inspectPathStat(String rawPath, {String? ruleFilesDirectory}) {
    const empty = <String, dynamic>{
      'exists': false,
      'isDirectory': false,
      'isFile': false,
      'size': 0,
      'mtime': 0,
    };
    try {
      final clean = FilesystemPathResolver.sanitizeInputPath(rawPath);
      if (Platform.isWindows && clean == '/') {
        return const <String, dynamic>{
          'exists': true,
          'isDirectory': true,
          'isFile': false,
          'size': 0,
          'mtime': 0,
        };
      }
      final target = FilesystemPathResolver.resolveReadableHikerFile(
        rawPath,
        ruleFilesDirectory: ruleFilesDirectory,
      );
      if (target == null) return empty;
      final type = FileSystemEntity.typeSync(target.path, followLinks: true);
      if (type == FileSystemEntityType.notFound) return empty;
      final isDir = type == FileSystemEntityType.directory;
      final isFile = type == FileSystemEntityType.file;
      int size = 0;
      int mtime = 0;
      try {
        final stat = isDir ? Directory(target.path).statSync() : File(target.path).statSync();
        size = isFile ? stat.size : 0;
        mtime = stat.modified.millisecondsSinceEpoch;
      } catch (_) {}
      return <String, dynamic>{
        'exists': true,
        'isDirectory': isDir,
        'isFile': isFile,
        'size': size,
        'mtime': mtime,
      };
    } catch (_) {
      return empty;
    }
  }

  /// 批处理列举目录条目：单次返回全部元信息并支持可选扩展名过滤与 mtime 短缓存
  static List<Map<String, dynamic>> listDirectoryDetailed(
    String rawPath, {
    String? ruleFilesDirectory,
    List<String>? extFilter,
    bool forceRefresh = false,
  }) {
    try {
      final cleanPath = FilesystemPathResolver.sanitizeInputPath(rawPath);
      if (cleanPath.isEmpty) return <Map<String, dynamic>>[];

      if (Platform.isWindows && (cleanPath == '/' || cleanPath == '\\')) {
        return _listWindowsDriveRoots();
      }

      final dir = _resolveTargetDirectory(cleanPath, ruleFilesDirectory: ruleFilesDirectory);
      if (dir == null) return <Map<String, dynamic>>[];

      final normalizedExts = (extFilter ?? const <String>[])
          .map((e) => e.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), ''))
          .where((e) => e.isNotEmpty)
          .toList()
        ..sort();
      final normKeyPath = FilesystemPathResolver.normalizeForwardSlashes(
        Platform.isWindows ? dir.path.toLowerCase() : dir.path,
      );
      final cacheKey = '$normKeyPath|${normalizedExts.join(',')}';

      int currentMtimeMs = 0;
      try {
        currentMtimeMs = dir.statSync().modified.millisecondsSinceEpoch;
      } catch (_) {}

      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (!forceRefresh && currentMtimeMs > 0) {
        final cached = _dirCache[cacheKey];
        if (cached != null &&
            cached.dirMtimeMs == currentMtimeMs &&
            (nowMs - cached.cachedAtMs) <= _cacheTtlMs) {
          return cached.items.map((m) => Map<String, dynamic>.from(m)).toList();
        }
      }

      final entities = dir.listSync(followLinks: false);
      final extSet = normalizedExts.toSet();
      final result = <Map<String, dynamic>>[];
      for (final entity in entities) {
        final entry = _inspectEntitySafely(entity, extSet: extSet);
        if (entry != null) result.add(entry);
      }

      if (currentMtimeMs > 0) {
        if (_dirCache.length >= _maxCacheBuckets) _dirCache.clear();
        _dirCache[cacheKey] = _DirCacheEntry(currentMtimeMs, nowMs, result);
      }
      return result.map((m) => Map<String, dynamic>.from(m)).toList();
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  static Directory? _resolveTargetDirectory(String cleanPath, {String? ruleFilesDirectory}) {
    final directDir = Directory(cleanPath);
    try {
      if (FileSystemEntity.typeSync(cleanPath, followLinks: true) == FileSystemEntityType.directory &&
          directDir.existsSync()) {
        return directDir;
      }
    } catch (_) {}
    final resolved = FilesystemPathResolver.resolveReadableHikerFile(
      cleanPath,
      ruleFilesDirectory: ruleFilesDirectory,
    );
    if (resolved != null) {
      try {
        if (FileSystemEntity.typeSync(resolved.path, followLinks: true) ==
            FileSystemEntityType.directory) {
          return Directory(resolved.path);
        }
      } catch (_) {}
    }
    return null;
  }

  static List<Map<String, dynamic>> _listWindowsDriveRoots() {
    final drives = <Map<String, dynamic>>[];
    for (int code = 65; code <= 90; code++) {
      final letter = String.fromCharCode(code);
      final probe = '$letter:\\';
      try {
        if (Directory(probe).existsSync()) {
          drives.add(<String, dynamic>{
            'name': '$letter:',
            'path': '$letter:/',
            'isDirectory': true,
            'isFile': false,
            'size': 0,
            'mtime': 0,
            'ext': '',
            'isSymlink': false,
          });
        }
      } catch (_) {}
    }
    return drives;
  }

  static Map<String, dynamic>? _inspectEntitySafely(
    FileSystemEntity entity, {
    required Set<String> extSet,
  }) {
    try {
      final isLink = entity is Link;
      bool isD = entity is Directory;
      bool isF = entity is File;
      if (isLink) {
        final targetType = FileSystemEntity.typeSync(entity.path, followLinks: true);
        if (targetType == FileSystemEntityType.notFound) return null;
        isD = targetType == FileSystemEntityType.directory;
        isF = targetType == FileSystemEntityType.file;
      }
      if (!isD && !isF) return null;

      final name = p.basename(entity.path);
      final dotIdx = name.lastIndexOf('.');
      final ext = (isF && dotIdx > 0 && dotIdx < name.length - 1)
          ? name.substring(dotIdx + 1).toLowerCase()
          : '';
      if (isF && extSet.isNotEmpty && !extSet.contains(ext)) return null;

      int size = 0;
      int mtime = 0;
      try {
        final stat = isD
            ? Directory(entity.path).statSync()
            : File(entity.path).statSync();
        size = isF ? stat.size : 0;
        mtime = stat.modified.millisecondsSinceEpoch;
      } catch (_) {
        if (isLink) return null;
      }

      return <String, dynamic>{
        'name': name,
        'path': FilesystemPathResolver.normalizeForwardSlashes(entity.path),
        'isDirectory': isD,
        'isFile': isF,
        'size': size,
        'mtime': mtime,
        'ext': ext,
        'isSymlink': isLink,
      };
    } catch (_) {
      return null;
    }
  }
}
