import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../config/app_directory_resolver.dart';
import '../database/app_database.dart';
import '../device/device_style_profile.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';

class OsFileWorkspaceException implements Exception {
  final String code;
  final String message;
  const OsFileWorkspaceException(this.code, this.message);

  @override
  String toString() => '[$code] $message';
}

@immutable
class OsFileRoot {
  final String id;
  final String label;
  final String path;
  final bool userGranted;

  const OsFileRoot({
    required this.id,
    required this.label,
    required this.path,
    this.userGranted = false,
  });
}

@immutable
class OsFileEntry {
  final String name;
  final String path;
  final bool isDirectory;
  final int sizeBytes;
  final DateTime modifiedAt;

  const OsFileEntry({
    required this.name,
    required this.path,
    required this.isDirectory,
    required this.sizeBytes,
    required this.modifiedAt,
  });
}

/// 跨端安全异步文件工作区服务（严格隔离桌面授权目录与移动端/TV 沙盒边界，防御路径与符号链接逃逸）。
class OsFileWorkspaceService extends ChangeNotifier {
  OsFileWorkspaceService._();
  static final OsFileWorkspaceService instance = OsFileWorkspaceService._();

  static const String _storageKey = 'sys_os_granted_dirs_v1';

  @visibleForTesting
  Future<String?> Function(String key)? debugVarReaderOverride;
  @visibleForTesting
  Future<void> Function(String key, String value)? debugVarWriterOverride;
  @visibleForTesting
  List<OsFileRoot>? debugSandboxRootsOverride;

  final List<OsFileRoot> _roots = [];
  bool _initialized = false;

  List<OsFileRoot> get roots => List.unmodifiable(_roots);

  Future<void> init({required DeviceStyleProfile profile, bool force = false}) async {
    if (_initialized && !force) return;
    _initialized = true;
    _roots.clear();

    if (debugSandboxRootsOverride != null) {
      _roots.addAll(debugSandboxRootsOverride!);
    } else {
      await _addDefaultSandboxRoots();
    }

    if (profile.isDesktop) {
      try {
        final raw = await _readVar(_storageKey);
        if (raw != null && raw.trim().isNotEmpty) {
          final list = jsonDecode(raw);
          if (list is List) {
            for (final item in list) {
              final dirPath = item?.toString().trim() ?? '';
              if (dirPath.isNotEmpty && await Directory(dirPath).exists()) {
                _appendRootIfAbsent(OsFileRoot(
                  id: 'grant_${dirPath.hashCode}',
                  label: p.basename(dirPath).isEmpty ? dirPath : p.basename(dirPath),
                  path: p.canonicalize(dirPath),
                  userGranted: true,
                ));
              }
            }
          }
        }
      } catch (_) {}
    }
    notifyListeners();
  }

  Future<void> _addDefaultSandboxRoots() async {
    try {
      final supportDir = await AppDirectoryResolver.resolveSupportDirectory();
      _appendRootIfAbsent(OsFileRoot(id: 'sandbox_data', label: '应用数据', path: p.canonicalize(supportDir.path)));
    } catch (_) {}
    final hikerRoot = EngineFileSystemBridge.persistentRootDirectory;
    if (hikerRoot != null && hikerRoot.trim().isNotEmpty) {
      _appendRootIfAbsent(OsFileRoot(id: 'sandbox_files', label: '规则文件', path: p.canonicalize(hikerRoot)));
    }
  }

  void _appendRootIfAbsent(OsFileRoot candidate) {
    final lower = candidate.path.toLowerCase();
    if (_roots.any((r) => r.path.toLowerCase() == lower)) return;
    _roots.add(candidate);
  }

  /// 桌面端显式添加用户授权目录；移动端/TV 拒绝全盘授权。
  Future<OsFileRoot?> grantDirectory(String rawPath, {required DeviceStyleProfile profile}) async {
    if (!profile.isDesktop) {
      throw const OsFileWorkspaceException('MOBILE_SANDBOX_ONLY', '移动端仅限在应用沙盒内管理文件');
    }
    final clean = p.canonicalize(rawPath.trim());
    final dir = Directory(clean);
    if (!await dir.exists()) {
      throw const OsFileWorkspaceException('FILE_NOT_FOUND', '所选目录不存在');
    }
    final root = OsFileRoot(
      id: 'grant_${clean.hashCode}',
      label: p.basename(clean).isEmpty ? clean : p.basename(clean),
      path: clean,
      userGranted: true,
    );
    _appendRootIfAbsent(root);
    await _persistGrantedRoots();
    notifyListeners();
    return root;
  }

  Future<void> revokeDirectory(String rootPath) async {
    final target = p.canonicalize(rootPath);
    _roots.removeWhere((r) => r.userGranted && p.equals(r.path, target));
    await _persistGrantedRoots();
    notifyListeners();
  }

  /// 解析并强制校验路径归属已授权/沙盒根目录，防 `..` 与符号链接逃逸。
  Future<String> validateSafePath(String rawPath, {bool mustExist = true}) async {
    final clean = rawPath.trim();
    if (clean.isEmpty) {
      throw const OsFileWorkspaceException('FILE_PATH_NOT_GRANTED', '路径为空');
    }
    final canonicalTarget = p.canonicalize(clean);
    OsFileRoot? matchedRoot;
    for (final root in _roots) {
      final canonicalRoot = p.canonicalize(root.path);
      if (p.equals(canonicalTarget, canonicalRoot) || p.isWithin(canonicalRoot, canonicalTarget)) {
        matchedRoot = root;
        break;
      }
    }
    if (matchedRoot == null) {
      throw const OsFileWorkspaceException('FILE_PATH_NOT_GRANTED', '禁止访问未授权或越界目录');
    }
    final rootReal = await Directory(matchedRoot.path).resolveSymbolicLinks();
    final entityType = FileSystemEntity.typeSync(canonicalTarget, followLinks: false);
    if (entityType == FileSystemEntityType.notFound) {
      if (mustExist) throw const OsFileWorkspaceException('FILE_NOT_FOUND', '目标路径不存在');
      final parentReal = await Directory(p.dirname(canonicalTarget)).resolveSymbolicLinks();
      if (!p.equals(parentReal, rootReal) && !p.isWithin(rootReal, parentReal)) {
        throw const OsFileWorkspaceException('FILE_SYMLINK_ESCAPE', '检测到符号链接越界');
      }
      return canonicalTarget;
    }
    final targetReal = entityType == FileSystemEntityType.directory
        ? await Directory(canonicalTarget).resolveSymbolicLinks()
        : await File(canonicalTarget).resolveSymbolicLinks();
    if (!p.equals(targetReal, rootReal) && !p.isWithin(rootReal, targetReal)) {
      throw const OsFileWorkspaceException('FILE_SYMLINK_ESCAPE', '检测到符号链接越界');
    }
    return canonicalTarget;
  }

  Future<List<OsFileEntry>> listDirectory(String rawDirPath) async {
    final safeDir = await validateSafePath(rawDirPath);
    final entries = <OsFileEntry>[];
    await for (final entity in Directory(safeDir).list(followLinks: false)) {
      final stat = await entity.stat();
      entries.add(OsFileEntry(
        name: p.basename(entity.path),
        path: p.canonicalize(entity.path),
        isDirectory: stat.type == FileSystemEntityType.directory,
        sizeBytes: stat.type == FileSystemEntityType.file ? stat.size : 0,
        modifiedAt: stat.modified,
      ));
    }
    entries.sort((a, b) {
      if (a.isDirectory != b.isDirectory) return a.isDirectory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return entries;
  }

  Future<String> renameEntry(String rawPath, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty || trimmed.contains('/') || trimmed.contains('\\') || trimmed == '.' || trimmed == '..') {
      throw const OsFileWorkspaceException('INVALID_FILE_NAME', '文件名不合法');
    }
    final safePath = await validateSafePath(rawPath);
    if (_roots.any((r) => p.equals(p.canonicalize(r.path), safePath))) {
      throw const OsFileWorkspaceException('FILE_ROOT_RENAME_FORBIDDEN', '不可重命名根目录');
    }
    final nextPath = p.canonicalize(p.join(p.dirname(safePath), trimmed));
    await validateSafePath(nextPath, mustExist: false);
    final stat = await FileStat.stat(safePath);
    if (stat.type == FileSystemEntityType.directory) {
      await Directory(safePath).rename(nextPath);
    } else {
      await File(safePath).rename(nextPath);
    }
    return nextPath;
  }

  Future<void> deleteEntry(String rawPath) async {
    final safePath = await validateSafePath(rawPath);
    if (_roots.any((r) => p.equals(p.canonicalize(r.path), safePath))) {
      throw const OsFileWorkspaceException('FILE_ROOT_DELETE_FORBIDDEN', '禁止直接删除工作区根目录');
    }
    final stat = await FileStat.stat(safePath);
    if (stat.type == FileSystemEntityType.directory) {
      await Directory(safePath).delete(recursive: true);
    } else if (stat.type == FileSystemEntityType.file) {
      await File(safePath).delete();
    }
  }

  Future<void> _persistGrantedRoots() async {
    final list = _roots.where((r) => r.userGranted).map((r) => r.path).toList();
    try {
      await _writeVar(_storageKey, jsonEncode(list));
    } catch (_) {}
  }

  Future<String?> _readVar(String key) =>
      debugVarReaderOverride != null ? debugVarReaderOverride!(key) : AppDatabase.instance.getVar(key);

  Future<void> _writeVar(String key, String value) =>
      debugVarWriterOverride != null ? debugVarWriterOverride!(key, value) : AppDatabase.instance.putVar(key, value);

  @visibleForTesting
  void resetForTesting() {
    _roots.clear();
    _initialized = false;
    debugVarReaderOverride = null;
    debugVarWriterOverride = null;
    debugSandboxRootsOverride = null;
  }
}
