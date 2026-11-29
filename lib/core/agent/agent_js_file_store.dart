import 'dart:io';
import '../engine/bridge/engine_filesystem_bridge.dart';
import '../engine/bridge/filesystem_path_resolver.dart';

/// 沙箱安全 `.js` 插件脚本持久化存储（限定于 `hiker://files/` 目录内）
///
/// 专职负责 `/getAllJsTitles`、`/getJsContent` 与 `/saveJs` 的文件名合法性校验、
/// 路径穿越防御、读取列举与缓存联动失效，不含任何预置业务脚本。
class AgentJsFileStore {
  final String? ruleFilesDirectoryOverride;

  const AgentJsFileStore({this.ruleFilesDirectoryOverride});

  /// 解析当前有效的 `hiker://files/` 根目录
  String get rootDirectory {
    final override = ruleFilesDirectoryOverride?.trim();
    if (override != null && override.isNotEmpty) return override;
    return FilesystemPathResolver.persistentRootDirectory ??
        FilesystemPathResolver.legacyTempRootDirectory;
  }

  /// 校验并规范化 JS 插件文件名，拒绝空名、目录穿透 `..`、驱动器前缀与非 `.js` 后缀
  static String? normalizeSafeJsName(String rawName) {
    var s = FilesystemPathResolver.stripSurroundingQuotes(rawName).trim();
    if (s.isEmpty) return null;
    if (s.startsWith('hiker://files/')) {
      s = s.substring('hiker://files/'.length);
    }
    s = s.replaceAll('\\', '/');
    if (s.startsWith('/') ||
        s.contains('://') ||
        s.contains(':') ||
        RegExp(r'[\x00-\x1f]').hasMatch(s)) {
      return null;
    }

    final segments = s.split('/');
    for (final seg in segments) {
      if (seg.isEmpty || seg == '.' || seg == '..') return null;
    }
    final normalized = segments.join('/');
    final lower = normalized.toLowerCase();
    if (lower.endsWith('.js')) return normalized;
    final lastDot = normalized.lastIndexOf('.');
    final lastSlash = normalized.lastIndexOf('/');
    if (lastDot > lastSlash) {
      // 带其它明确扩展名（如 .exe / .dart）直接拒绝
      return null;
    }
    return '$normalized.js';
  }

  File? _resolveTargetFile(String rawName) {
    final safeName = normalizeSafeJsName(rawName);
    if (safeName == null) return null;
    final sep = Platform.pathSeparator;
    final cleanRoot = rootDirectory.replaceAll(RegExp(r'[/\\]+$'), '');
    if (cleanRoot.isEmpty) return null;
    final parts = safeName.split('/');
    return File('$cleanRoot$sep${parts.join(sep)}');
  }

  /// 列举 `hiker://files/` 根目录及直接 `js/` 子目录下全部 `.js` 文件相对名称
  List<String> listJsTitles() {
    final rootDir = Directory(rootDirectory);
    if (!rootDir.existsSync()) return const <String>[];

    final found = <String>{};
    _scanJsDir(rootDir, prefix: '', out: found);
    final jsSubDir = Directory('$rootDirectory${Platform.pathSeparator}js');
    if (jsSubDir.existsSync()) {
      _scanJsDir(jsSubDir, prefix: 'js/', out: found);
    }
    final sorted = found.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return sorted;
  }

  void _scanJsDir(
    Directory dir, {
    required String prefix,
    required Set<String> out,
  }) {
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is! File) continue;
        final base = entity.uri.pathSegments
            .where((s) => s.isNotEmpty)
            .lastOrNull ??
            '';
        if (base.isEmpty || base.startsWith('.')) continue;
        if (base.toLowerCase().endsWith('.js')) {
          out.add('$prefix$base');
        }
      }
    } catch (_) {}
  }

  /// 读取合法 `.js` 插件脚本内容（不存在时返回空字符串，名称非法抛出 [FormatException]）
  String readJsContent(String rawName) {
    final file = _resolveTargetFile(rawName);
    if (file == null) {
      throw const FormatException('非法的 JS 插件文件名或包含越界路径');
    }
    if (!file.existsSync()) return '';
    return file.readAsStringSync();
  }

  /// 安全写入 `.js` 插件脚本并刷新对应目录缓存
  ({bool success, String? name, String? error}) saveJsContent(
    String rawName,
    String content,
  ) {
    final safeName = normalizeSafeJsName(rawName);
    final file = safeName != null ? _resolveTargetFile(safeName) : null;
    if (safeName == null || file == null) {
      return (
        success: false,
        name: null,
        error: '非法的 JS 文件名：仅允许 hiker://files/ 内安全 .js 文件路径',
      );
    }
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(content);
    EngineFileSystemBridge.invalidateDirCache(
      file.parent.path,
      ruleFilesDirectoryOverride,
    );
    return (success: true, name: safeName, error: null);
  }
}
