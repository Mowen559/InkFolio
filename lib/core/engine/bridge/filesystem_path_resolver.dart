import 'dart:convert';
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

  /// 净化目标路径文件名中的控制字符（如 `\t`）及 Windows 禁用字符（保留驱动器号与目录分隔符）
  static String sanitizeBasenameForOs(String fullPath) {
    final norm = fullPath.replaceAll('\\', '/');
    final slash = norm.lastIndexOf('/');
    final dir = slash >= 0 ? norm.substring(0, slash + 1) : '';
    final name = slash >= 0 ? norm.substring(slash + 1) : norm;
    if (name.isEmpty) return fullPath;
    final cleanName = name.replaceAll(RegExp(r'[\x00-\x1f<>:"|?*]'), ' ').trim();
    if (cleanName.isEmpty) return fullPath;
    return '$dir$cleanName';
  }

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

  /// 逐段解码合法的 UTF-8 `%XX` 序列，保留孤立字面 `%`（如 `100%test`）不抛异常
  static String decodeValidUtf8PercentRuns(String raw) {
    if (!raw.contains('%')) return raw;
    return raw.replaceAllMapped(RegExp(r'(?:%[0-9A-Fa-f]{2})+'), (m) {
      final token = m.group(0)!;
      try {
        final bytes = <int>[];
        for (int i = 0; i < token.length; i += 3) {
          bytes.add(int.parse(token.substring(i + 1, i + 3), radix: 16));
        }
        return utf8.decode(bytes);
      } catch (_) {
        return token;
      }
    });
  }

  static int _existingAncestorDepth(String path) {
    final norm = path.replaceAll('\\', '/').replaceFirst(RegExp(r'/+$'), '');
    final segments = norm.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.isEmpty) return 0;
    final hasLeadingSlash = norm.startsWith('/');
    final StringBuffer buf = StringBuffer();
    int existingDepth = 0;
    for (int i = 0; i < segments.length; i++) {
      if (i == 0 && hasLeadingSlash) {
        buf.write('/${segments[0]}');
      } else if (i == 0) {
        buf.write(segments[0]);
      } else {
        buf.write('/${segments[i]}');
      }
      final prefix = (i == 0 && RegExp(r'^[a-zA-Z]:$').hasMatch(buf.toString()))
          ? '${buf.toString()}/'
          : buf.toString();
      if (_existsSync(prefix)) existingDepth = i + 1;
    }
    return existingDepth;
  }

  static String _resolvePercentEncodedNonUri(String directMapped, String rawClean) {
    final fullDecoded = mapDesktopVirtualStoragePath(
      _normalizePlatformDrive(decodeValidUtf8PercentRuns(rawClean)),
    );
    if (_existsSync(fullDecoded)) return fullDecoded;

    final norm = directMapped.replaceAll('\\', '/');
    String root = '';
    String rest = norm;
    final winMatch = RegExp(r'^[a-zA-Z]:/').firstMatch(norm);
    if (winMatch != null) {
      root = norm.substring(0, 3);
      rest = norm.substring(3);
    } else if (norm.startsWith('/')) {
      root = '/';
      rest = norm.substring(1);
    }

    final parts = rest.split('/').where((s) => s.isNotEmpty).toList();
    if (parts.isEmpty) return directMapped;

    var acc = root;
    var decodedAncestor = false;
    final outParts = <String>[];
    for (final seg in parts) {
      final sep = (acc.isEmpty || acc.endsWith('/')) ? '' : '/';
      final candRaw = '$acc$sep$seg';
      if (_existsSync(candRaw)) {
        acc = candRaw;
        outParts.add(seg);
        continue;
      }
      if (RegExp(r'%[0-9A-Fa-f]{2}').hasMatch(seg)) {
        final decSeg = decodeValidUtf8PercentRuns(seg);
        if (decSeg != seg) {
          final candDec = '$acc$sep$decSeg';
          if (_existsSync(candDec)) {
            acc = candDec;
            outParts.add(decSeg);
            decodedAncestor = true;
            continue;
          }
          if (decodedAncestor) {
            acc = candDec;
            outParts.add(decSeg);
            continue;
          }
        }
      }
      acc = candRaw;
      outParts.add(seg);
    }

    if (decodedAncestor) {
      final rebuilt = '$root${outParts.join('/')}';
      return Platform.isWindows ? rebuilt.replaceAll('/', Platform.pathSeparator) : rebuilt;
    }
    if (fullDecoded != directMapped &&
        _existingAncestorDepth(fullDecoded) > _existingAncestorDepth(directMapped)) {
      return fullDecoded;
    }
    return directMapped;
  }

  /// 安全清洗路径：仅在 `file://` URI 或对应已存在/解码祖先存在的合法 `%XX` 编码路径时才解码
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
      return _resolvePercentEncodedNonUri(directMapped, rel);
    }

    rel = decodeValidUtf8PercentRuns(rel);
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

    // hiker://files 直挂目录优先：规则文件实际写在 <root>/deepcloud_hiker_files/ 下，
    // 只用 rootPath/<rel> 会漏掉该子目录，表现就是 readFile 返回空串。
    final relJoined = segments.join(Platform.pathSeparator);
    final sep = Platform.pathSeparator;
    final candidates = <String>[
      '$rootPath${sep}deepcloud_hiker_files$sep$relJoined',
      '$rootPath${sep}rules$sep$relJoined',
      '$rootPath${sep}deepcloud_hiker_files${sep}rules$sep$relJoined',
    ];
    // ruleFilesDirectory 与 persistentRoot 可能是两个不同根（实测写进 persistentRoot 下的
    // deepcloud_hiker_files/cache，读却按 ruleFilesDirectory 找），两个根都要试一遍。
    final altRoots = <String>[
      if (_persistentRootDirectory != null) _persistentRootDirectory!,
      legacyTempRootDirectory,
    ];
    final sepChar = Platform.pathSeparator;
    for (final alt in altRoots) {
      if (alt.isEmpty || alt == rootPath) continue;
      for (final sub in <String>['deepcloud_hiker_files', 'rules', 'deepcloud_hiker_files$sepChar rules'.replaceAll('$sepChar ', sepChar)]) {
        final candidate = '$alt$sepChar$sub$sepChar$relJoined';
        if (File(candidate).existsSync()) return File(candidate);
      }
    }
    for (final candidate in candidates) {
      if (File(candidate).existsSync()) return File(candidate);
    }
    return File('$rootPath$sep$relJoined');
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
