import 'dart:io';
import 'package:path/path.dart' as p;
import 'filesystem_path_resolver.dart';

/// 宿主侧发现的本地脚本条目元信息（严格中立白盒，不预设任何业务内容）
class DiscoveredLocalScript {
  final String name;
  final String relativePath;
  final String fullPath;
  final String ext;
  final int size;
  final int mtimeMs;

  const DiscoveredLocalScript({
    required this.name,
    required this.relativePath,
    required this.fullPath,
    required this.ext,
    required this.size,
    required this.mtimeMs,
  });

  bool get isImportableRuleFile => ext == 'hiker' || ext == 'json' || ext == 'hkzip' || ext == 'hkpkg';
  bool get isSupportedImportFile => isImportableRuleFile || ext == 'py';
}

/// 可控深度递归脚本扫描结果
class LocalScriptDiscoveryResult {
  final String rootPath;
  final List<DiscoveredLocalScript> items;
  final bool truncated;
  final String? truncatedReason;
  final String? accessError;
  final int elapsedMs;

  const LocalScriptDiscoveryResult({
    required this.rootPath,
    required this.items,
    required this.truncated,
    required this.truncatedReason,
    this.accessError,
    required this.elapsedMs,
  });
}

/// 双端统一的宿主侧可控深度递归本地脚本发现辅助器
///
/// 自动剪枝高噪声开发目录（`.git`/`node_modules`/`__pycache__` 等），
/// 通过真实路径环路守卫防止符号链接无限递归，并强制限制深度与最大返回数量。
class LocalScriptDiscoveryHelper {
  LocalScriptDiscoveryHelper._();

  static const int defaultMaxDepth = 4;
  static const int hardMaxDepth = 8;
  static const int defaultMaxEntries = 2000;

  static const Set<String> defaultExtensions = {
    'py',
    'js',
    'json',
    'hiker',
    'hkzip',
    'hkpkg',
  };

  static const Set<String> ignoredDirNames = {
    '.git',
    '.svn',
    '.hg',
    'node_modules',
    '__pycache__',
    '.dart_tool',
    '.venv',
    'venv',
    'build',
    'dist',
    '.idea',
    '.gradle',
  };

  /// 在指定根目录下执行可控深度与环路防呆的脚本枚举
  static LocalScriptDiscoveryResult discover(
    String rawRootDir, {
    int maxDepth = defaultMaxDepth,
    Set<String>? extensions,
    int maxEntries = defaultMaxEntries,
  }) {
    final sw = Stopwatch()..start();
    final cleanRoot = FilesystemPathResolver.sanitizeInputPath(rawRootDir);
    if (cleanRoot.isEmpty) {
      return LocalScriptDiscoveryResult(
        rootPath: '',
        items: const [],
        truncated: false,
        truncatedReason: null,
        elapsedMs: sw.elapsedMilliseconds,
      );
    }

    final rootDir = Directory(cleanRoot);
    if (!rootDir.existsSync()) {
      return LocalScriptDiscoveryResult(
        rootPath: FilesystemPathResolver.normalizeForwardSlashes(cleanRoot),
        items: const [],
        truncated: false,
        truncatedReason: null,
        accessError: '目录不存在或当前应用无访问权限，请重新授权目录或改用「改选文件」直接多选导入',
        elapsedMs: sw.elapsedMilliseconds,
      );
    }

    final depthLimit = maxDepth.clamp(1, hardMaxDepth);
    final entryCap = maxEntries.clamp(1, 10000);
    final extSet = (extensions ?? defaultExtensions)
        .map((e) => e.trim().toLowerCase().replaceFirst(RegExp(r'^\.'), ''))
        .where((e) => e.isNotEmpty)
        .toSet();

    final visitedRealDirs = <String>{};
    try {
      visitedRealDirs.add(_canonReal(rootDir.resolveSymbolicLinksSync()));
    } catch (_) {
      visitedRealDirs.add(_canonReal(rootDir.path));
    }

    final results = <DiscoveredLocalScript>[];
    var truncated = false;
    String? truncatedReason;
    String? accessError;

    void walk(Directory dir, String relPrefix, int depth) {
      if (results.length >= entryCap) {
        truncated = true;
        truncatedReason = '已达到单次最大条目保护上限 ($entryCap)';
        return;
      }
      List<FileSystemEntity> entities;
      try {
        entities = dir.listSync(followLinks: false);
      } on FileSystemException catch (e) {
        if (depth == 1) {
          final detail = (e.osError?.message ?? e.message).trim();
          accessError = detail.isEmpty
              ? '无法读取所选目录，请确认访问权限或改用「改选文件」导入'
              : '无法读取所选目录（$detail），请确认访问权限或改用「改选文件」导入';
        }
        return;
      } catch (_) {
        if (depth == 1) {
          accessError = '无法读取所选目录，请确认访问权限或改用「改选文件」导入';
        }
        return;
      }
      for (final entity in entities) {
        if (results.length >= entryCap) {
          truncated = true;
          truncatedReason = '已达到单次最大条目保护上限 ($entryCap)';
          return;
        }
        try {
          final name = p.basename(entity.path);
          if (name.isEmpty) continue;
          final entityType = entity is Link
              ? FileSystemEntity.typeSync(entity.path, followLinks: true)
              : (entity is Directory
                  ? FileSystemEntityType.directory
                  : (entity is File ? FileSystemEntityType.file : FileSystemEntityType.notFound));
          if (entityType == FileSystemEntityType.notFound) continue;

          final relPath = relPrefix.isEmpty ? name : '$relPrefix/$name';
          if (entityType == FileSystemEntityType.directory) {
            if (ignoredDirNames.contains(name.toLowerCase())) continue;
            if (depth >= depthLimit) {
              truncated = true;
              truncatedReason ??= '部分深层子目录超过最大递归深度 ($depthLimit 层) 已剪枝';
              continue;
            }
            final subDir = Directory(entity.path);
            String canon;
            try {
              canon = _canonReal(subDir.resolveSymbolicLinksSync());
            } catch (_) {
              continue;
            }
            if (!visitedRealDirs.add(canon)) continue;
            walk(subDir, relPath, depth + 1);
            continue;
          }

          if (entityType == FileSystemEntityType.file) {
            final dotIdx = name.lastIndexOf('.');
            final ext = (dotIdx > 0 && dotIdx < name.length - 1)
                ? name.substring(dotIdx + 1).toLowerCase()
                : '';
            if (extSet.isNotEmpty && !extSet.contains(ext)) continue;
            final st = File(entity.path).statSync();
            results.add(
              DiscoveredLocalScript(
                name: name,
                relativePath: relPath,
                fullPath: FilesystemPathResolver.normalizeForwardSlashes(entity.path),
                ext: ext,
                size: st.size,
                mtimeMs: st.modified.millisecondsSinceEpoch,
              ),
            );
          }
        } catch (_) {}
      }
    }

    walk(rootDir, '', 1);
    results.sort((a, b) => a.relativePath.compareTo(b.relativePath));
    sw.stop();
    return LocalScriptDiscoveryResult(
      rootPath: FilesystemPathResolver.normalizeForwardSlashes(cleanRoot),
      items: results,
      truncated: truncated,
      truncatedReason: truncatedReason,
      accessError: accessError,
      elapsedMs: sw.elapsedMilliseconds,
    );
  }

  static String _canonReal(String raw) {
    final norm = raw.replaceAll('\\', '/');
    return Platform.isWindows ? norm.toLowerCase() : norm;
  }
}
