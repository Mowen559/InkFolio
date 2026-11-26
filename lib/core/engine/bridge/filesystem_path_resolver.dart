import 'dart:io';

/// 沙箱本地路径安全解析器
///
/// 专职负责输入路径清洗（引号剥离与 `%` 字面量保护）、桌面端虚实存储映射及防目录穿透解析。
class FilesystemPathResolver {
  FilesystemPathResolver._();

  static String? _persistentRootDirectory;

  /// 测试/仿真环境桌面端主目录覆写字段（由门面 `@visibleForTesting` 暴露）
  static String? debugDesktopHomeOverride;

  static void setPersistentRootDirectory(String? path) {
    final trimmed = path?.trim();
    _persistentRootDirectory = (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  static String? get persistentRootDirectory => _persistentRootDirectory;

  static String get legacyTempRootDirectory =>
      '${Directory.systemTemp.path}${Platform.pathSeparator}deepcloud_hiker_files';

  static String normalizeForwardSlashes(String path) =>
      Platform.isWindows ? path.replaceAll('\\', '/') : path;

  static bool get isDesktop =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  static String resolveDesktopHome() {
    final override = debugDesktopHomeOverride?.trim();
    if (override != null && override.isNotEmpty) return override;
    return (Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '').trim();
  }

  /// 剥离外部复制路径常带的首尾成对单双引号
  static String stripSurroundingQuotes(String input) {
    var s = input.trim();
    while (s.length >= 2 &&
        ((s.startsWith('"') && s.endsWith('"')) || (s.startsWith("'") && s.endsWith("'")))) {
      s = s.substring(1, s.length - 1).trim();
    }
    return s;
  }

  /// 将桌面端 Android 常见虚拟存储路径双向映射至宿主用户主目录
  static String mapDesktopVirtualStoragePath(String rawPath) {
    if (!isDesktop && debugDesktopHomeOverride == null) return rawPath;
    final normalized = rawPath.replaceAll('\\', '/');
    const prefixes = ['/storage/emulated/0', '/sdcard', '/mnt/sdcard'];
    String? matchedPrefix;
    for (final prefix in prefixes) {
      if (normalized == prefix || normalized.startsWith('$prefix/')) {
        matchedPrefix = prefix;
        break;
      }
    }
    if (matchedPrefix == null) return rawPath;

    final home = resolveDesktopHome().replaceAll(RegExp(r'[/\\]+$'), '');
    if (home.isEmpty) return rawPath;

    final suffix = normalized.substring(matchedPrefix.length);
    final sep = Platform.pathSeparator;
    final cleanHome = home.replaceAll('/', sep).replaceAll('\\', sep);
    final relParts = suffix.split('/').where((s) => s.isNotEmpty).toList();
    final directPath = relParts.isEmpty ? cleanHome : '$cleanHome$sep${relParts.join(sep)}';

    if (relParts.isEmpty || _existsSync(directPath)) return directPath;

    const folderFallbacks = <String, String>{
      'download': 'Downloads',
      '下载': 'Downloads',
      '音乐': 'Music',
      '文档': 'Documents',
    };
    final fallbackHead = folderFallbacks[relParts.first.toLowerCase()];
    if (fallbackHead != null) {
      final tail = relParts.skip(1).toList();
      final candidate = tail.isEmpty
          ? '$cleanHome$sep$fallbackHead'
          : '$cleanHome$sep$fallbackHead$sep${tail.join(sep)}';
      if (_existsSync(candidate)) return candidate;
    }
    return directPath;
  }

  static bool _existsSync(String path) {
    try {
      return FileSystemEntity.typeSync(path, followLinks: true) != FileSystemEntityType.notFound;
    } catch (_) {
      return false;
    }
  }

  static String _normalizePlatformDrive(String pStr) {
    var out = pStr;
    if (Platform.isWindows) {
      if (RegExp(r'^/[a-zA-Z]:').hasMatch(out)) out = out.substring(1);
      if (RegExp(r'^[a-zA-Z]:$').hasMatch(out)) out = '$out/';
    }
    return out;
  }

  /// 安全清洗路径：仅在 `file://` URI 或原路径不存在且合法 `%XX` 解码路径存在时才解码
  static String sanitizeInputPath(String rawPath) {
    var rel = stripSurroundingQuotes(rawPath);
    if (rel.isEmpty) return '';

    final isFileUri = rel.startsWith('file://');
    if (isFileUri) {
      rel = rel.substring('file://'.length);
    }
    final directMapped = mapDesktopVirtualStoragePath(_normalizePlatformDrive(rel));
    if (!isFileUri) {
      if (_existsSync(directMapped) || !RegExp(r'%[0-9A-Fa-f]{2}').hasMatch(rel)) {
        return directMapped;
      }
      try {
        final decoded = Uri.decodeFull(rel);
        final decodedMapped = mapDesktopVirtualStoragePath(_normalizePlatformDrive(decoded));
        if (_existsSync(decodedMapped)) return decodedMapped;
      } catch (_) {}
      return directMapped;
    }

    try {
      rel = Uri.decodeFull(rel);
    } catch (_) {}
    return mapDesktopVirtualStoragePath(_normalizePlatformDrive(rel));
  }

  static bool _isDirectAbsoluteWriteTarget(String rawTrimmed, String normalizedRel, String rootPath) {
    if (rawTrimmed.startsWith('file://')) return true;
    if (Platform.isWindows && RegExp(r'^[a-zA-Z]:[/\\]').hasMatch(normalizedRel)) {
      return true;
    }
    final normRel = normalizedRel.replaceAll('\\', '/');
    final normRoot = rootPath.replaceAll('\\', '/').replaceFirst(RegExp(r'/+$'), '');
    return normRoot.isNotEmpty && (normRel == normRoot || normRel.startsWith('$normRoot/'));
  }

  /// 安全解析沙箱文件路径（防止目录穿透；兼容已存在物理路径、`file://` 绝对路径与 `hiker://files/` 虚拟路径）
  static File? resolveHikerFile(String rawPath, {String? ruleFilesDirectory}) {
    final trimmedRaw = stripSurroundingQuotes(rawPath);
    var rel = sanitizeInputPath(rawPath);
    if (rel.isEmpty) return null;
    if (_existsSync(rel)) return File(rel);
    final rootPath = (ruleFilesDirectory != null && ruleFilesDirectory.trim().isNotEmpty)
        ? ruleFilesDirectory.trim()
        : (_persistentRootDirectory ?? legacyTempRootDirectory);
    if (rel.startsWith('hiker://files/')) {
      rel = rel.substring('hiker://files/'.length);
    } else if (_isDirectAbsoluteWriteTarget(trimmedRaw, rel, rootPath)) {
      return File(Platform.isWindows ? rel.replaceAll('/', Platform.pathSeparator) : rel);
    } else if (rel.startsWith('file://')) {
      try {
        final uri = Uri.parse(rel);
        if (uri.scheme == 'file') {
          return File(uri.toFilePath(windows: Platform.isWindows));
        }
      } catch (_) {}
      rel = rel.replaceFirst(RegExp(r'^file://+'), '');
    }
    rel = rel.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
    final segments = rel.split('/').where((s) => s.isNotEmpty && s != '.' && s != '..').toList();
    if (segments.isEmpty) return null;

    return File('$rootPath${Platform.pathSeparator}${segments.join(Platform.pathSeparator)}');
  }

  /// 带旧临时目录兼容回读的文件解析（仅用于只读查询）
  static File? resolveReadableHikerFile(String rawPath, {String? ruleFilesDirectory}) {
    var sanitized = stripSurroundingQuotes(rawPath);
    final qIdx = sanitized.indexOf('?');
    if (qIdx != -1) sanitized = sanitized.substring(0, qIdx);
    final hashIdx = sanitized.indexOf('#');
    if (hashIdx != -1) sanitized = sanitized.substring(0, hashIdx);
    sanitized = sanitizeInputPath(sanitized);
    if (sanitized.isEmpty) return null;
    if (_existsSync(sanitized)) return File(sanitized);

    final primary = resolveHikerFile(sanitized, ruleFilesDirectory: ruleFilesDirectory);
    if (primary != null && _existsSync(primary.path)) return primary;
    if (ruleFilesDirectory == null && _persistentRootDirectory != null) {
      final legacy = resolveHikerFile(rawPath, ruleFilesDirectory: legacyTempRootDirectory);
      if (legacy != null && _existsSync(legacy.path)) return legacy;
    }
    return primary;
  }

  static String resolveAbsolutePath(String rawPath, {String? ruleFilesDirectory}) {
    final file = resolveReadableHikerFile(rawPath, ruleFilesDirectory: ruleFilesDirectory);
    return file?.path ?? rawPath;
  }
}
