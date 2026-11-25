import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import 'package:path/path.dart' as p;
import '../../player/hiker_web_proxy_service.dart';
import 'js_code_sanitizer.dart';

/// 沙箱本地文件系统桥接器
///
/// 专职负责沙箱环境内文件路径安全转换（隔离跨目录穿透）、桌面端 Android 虚拟存储映射与基础 CRUD 通道注册。
class EngineFileSystemBridge {
  EngineFileSystemBridge._();

  static String? _persistentRootDirectory;

  /// 仅供单元测试覆盖桌面端用户主目录路径
  @visibleForTesting
  static String? debugDesktopHomeOverride;

  /// 配置持久化沙箱根目录（移动端由 `getApplicationSupportDirectory()` 初始化，杜绝被手机管家清理）
  static void setPersistentRootDirectory(String? path) {
    final trimmed = path?.trim();
    _persistentRootDirectory = (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  /// 当前持久化根目录（未初始化时为 null）
  static String? get persistentRootDirectory => _persistentRootDirectory;

  static String get _legacyTempRootDirectory =>
      '${Directory.systemTemp.path}${Platform.pathSeparator}deepcloud_hiker_files';

  static String _normalizeForwardSlashes(String path) =>
      Platform.isWindows ? path.replaceAll('\\', '/') : path;

  static bool get _isDesktop =>
      Platform.isWindows || Platform.isMacOS || Platform.isLinux;

  static String _resolveDesktopHome() {
    final override = debugDesktopHomeOverride?.trim();
    if (override != null && override.isNotEmpty) return override;
    return (Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '').trim();
  }

  /// 桌面仿真器环境自愈：将 Android 常见外置存储路径统一映射至宿主用户主目录，并兼容标准目录命名差异
  static String _mapDesktopVirtualStoragePath(String rawPath) {
    if (!_isDesktop && debugDesktopHomeOverride == null) return rawPath;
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

    final home = _resolveDesktopHome().replaceAll(RegExp(r'[/\\]+$'), '');
    if (home.isEmpty) return rawPath;

    final suffix = normalized.substring(matchedPrefix.length);
    final sep = Platform.pathSeparator;
    final cleanHome = home.replaceAll('/', sep).replaceAll('\\', sep);
    final relParts = suffix.split('/').where((s) => s.isNotEmpty).toList();
    final directPath = relParts.isEmpty ? cleanHome : '$cleanHome$sep${relParts.join(sep)}';

    if (relParts.isEmpty || Directory(directPath).existsSync() || File(directPath).existsSync()) {
      return directPath;
    }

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
      if (Directory(candidate).existsSync() || File(candidate).existsSync()) {
        return candidate;
      }
    }
    return directPath;
  }

  static String _sanitizeInputPath(String rawPath) {
    var rel = rawPath.trim();
    if (rel.isEmpty) return '';
    try {
      rel = Uri.decodeFull(rel);
    } catch (_) {}
    if (rel.startsWith('file://')) {
      rel = rel.substring('file://'.length);
    }
    if (Platform.isWindows && RegExp(r'^/[a-zA-Z]:').hasMatch(rel)) {
      rel = rel.substring(1);
    }
    return _mapDesktopVirtualStoragePath(rel);
  }

  /// 安全解析沙箱文件路径（防止目录穿透）
  static File? resolveHikerFile(String rawPath, {String? ruleFilesDirectory}) {
    var rel = _sanitizeInputPath(rawPath);
    if (rel.isEmpty) return null;
    try {
      final direct = File(rel);
      if (direct.existsSync() || Directory(rel).existsSync()) return direct;
    } catch (_) {}
    if (rel.startsWith('hiker://files/')) {
      rel = rel.substring('hiker://files/'.length);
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

    final rootPath = (ruleFilesDirectory != null && ruleFilesDirectory.trim().isNotEmpty)
        ? ruleFilesDirectory.trim()
        : (_persistentRootDirectory ?? _legacyTempRootDirectory);
    return File('$rootPath${Platform.pathSeparator}${segments.join(Platform.pathSeparator)}');
  }

  /// 带旧临时目录兼容回读的文件解析（仅用于只读查询，确保老版本升级零丢文件）
  static File? resolveReadableHikerFile(String rawPath, {String? ruleFilesDirectory}) {
    var sanitized = rawPath.trim();
    final qIdx = sanitized.indexOf('?');
    if (qIdx != -1) sanitized = sanitized.substring(0, qIdx);
    final hashIdx = sanitized.indexOf('#');
    if (hashIdx != -1) sanitized = sanitized.substring(0, hashIdx);
    sanitized = _sanitizeInputPath(sanitized);
    if (sanitized.isEmpty) return null;
    try {
      final direct = File(sanitized);
      if (direct.existsSync() || Directory(sanitized).existsSync()) return direct;
    } catch (_) {}
    final primary = resolveHikerFile(sanitized, ruleFilesDirectory: ruleFilesDirectory);
    if (primary != null) {
      try {
        if (primary.existsSync() || Directory(primary.path).existsSync()) return primary;
      } catch (_) {}
    }
    if (ruleFilesDirectory == null && _persistentRootDirectory != null) {
      final legacy = resolveHikerFile(rawPath, ruleFilesDirectory: _legacyTempRootDirectory);
      if (legacy != null) {
        try {
          if (legacy.existsSync() || Directory(legacy.path).existsSync()) return legacy;
        } catch (_) {}
      }
    }
    return primary;
  }

  /// 将虚拟路径 (hiker://files/... 或 file://...) 解析为操作系统物理绝对路径
  static String resolveAbsolutePath(String rawPath, {String? ruleFilesDirectory}) {
    final file = resolveReadableHikerFile(rawPath, ruleFilesDirectory: ruleFilesDirectory);
    return file?.path ?? rawPath;
  }

  /// 查询可读文件/目录的精确状态（供 JS java.io.File 垫片与测试用例复用）
  static Map<String, dynamic> inspectPathStat(String rawPath, {String? ruleFilesDirectory}) {
    const empty = <String, dynamic>{
      'exists': false,
      'isDirectory': false,
      'isFile': false,
      'size': 0,
      'mtime': 0,
    };
    try {
      final target = resolveReadableHikerFile(rawPath, ruleFilesDirectory: ruleFilesDirectory);
      if (target == null) return empty;
      final isDir = Directory(target.path).existsSync();
      final isFile = !isDir && File(target.path).existsSync();
      if (!isDir && !isFile) return empty;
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

  /// 列举目录项（跳过 Windows Junction/符号链接并隔离单项权限异常，输出 `/` 规范路径）
  static List<Map<String, dynamic>> listDirectoryEntries(
    String rawPath, {
    String? ruleFilesDirectory,
  }) {
    try {
      final cleanPath = _sanitizeInputPath(rawPath);
      if (cleanPath.isEmpty) return <Map<String, dynamic>>[];
      Directory? dir;
      final directDir = Directory(cleanPath);
      if (directDir.existsSync()) {
        dir = directDir;
      } else {
        final resolved = resolveReadableHikerFile(cleanPath, ruleFilesDirectory: ruleFilesDirectory);
        if (resolved != null && Directory(resolved.path).existsSync()) {
          dir = Directory(resolved.path);
        }
      }
      if (dir == null || !dir.existsSync()) return <Map<String, dynamic>>[];

      final entities = dir.listSync(followLinks: false);
      final list = <Map<String, dynamic>>[];
      for (final entity in entities) {
        if (entity is Link) continue;
        final isD = entity is Directory;
        final isF = entity is File;
        if (!isD && !isF) continue;
        final name = p.basename(entity.path);
        int size = 0;
        int mtime = 0;
        if (isF) {
          try {
            final stat = entity.statSync();
            size = stat.size;
            mtime = stat.modified.millisecondsSinceEpoch;
          } catch (_) {}
        }
        list.add(<String, dynamic>{
          'name': name,
          'path': _normalizeForwardSlashes(entity.path),
          'isDirectory': isD,
          'isFile': isF,
          'size': size,
          'mtime': mtime,
        });
      }
      return list;
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  /// 注册文件系统 Native 通道
  static void registerChannels(
    JavascriptRuntime jsRuntime, {
    required String? ruleFilesDirectory,
    required bool Function() isDisposed,
    List<Map<String, dynamic>> Function(String uri)? mediaStoreAudioHandler,
  }) {
    jsRuntime.onMessage('__native_getPath', (dynamic args) {
      if (isDisposed()) return '';
      final target = resolveHikerFile(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
      return target != null ? Uri.file(target.path).toString() : '';
    });

    jsRuntime.onMessage('__native_writeFile', (dynamic args) {
      if (isDisposed()) return false;
      try {
        final map = JsCodeSanitizer.safeMap(args);
        if (map == null) return false;
        final target = resolveHikerFile(
          map['path']?.toString() ?? '',
          ruleFilesDirectory: ruleFilesDirectory,
        );
        if (target == null) return false;
        target.parent.createSync(recursive: true);
        target.writeAsStringSync(map['content']?.toString() ?? '');
        return true;
      } catch (_) {
        return false;
      }
    });

    jsRuntime.onMessage('__native_readFile', (dynamic args) {
      if (isDisposed()) return '';
      final target = resolveReadableHikerFile(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
      return (target != null && target.existsSync()) ? target.readAsStringSync() : '';
    });

    jsRuntime.onMessage('__native_fileExist', (dynamic args) {
      if (isDisposed()) return false;
      return inspectPathStat(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory)['exists'] == true;
    });

    jsRuntime.onMessage('__native_fileStat', (dynamic args) {
      if (isDisposed()) {
        return const <String, dynamic>{
          'exists': false,
          'isDirectory': false,
          'isFile': false,
          'size': 0,
          'mtime': 0,
        };
      }
      return inspectPathStat(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
    });

    jsRuntime.onMessage('__native_deleteFile', (dynamic args) {
      if (isDisposed()) return false;
      final target = resolveHikerFile(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
      if (target != null && target.existsSync()) target.deleteSync();
      return true;
    });

    jsRuntime.onMessage('__native_writeHexFile', (dynamic args) {
      if (isDisposed()) return false;
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final filePath = map?['path']?.toString() ?? '';
        final hex = map?['hex']?.toString() ?? '';
        final target = resolveHikerFile(filePath, ruleFilesDirectory: ruleFilesDirectory);
        if (target == null || hex.isEmpty) return false;
        final bytes = HikerWebProxyService.hexToBytes(hex);
        if (bytes.isEmpty) return false;
        target.parent.createSync(recursive: true);
        target.writeAsBytesSync(bytes);
        return true;
      } catch (_) {
        return false;
      }
    });

    jsRuntime.onMessage('__native_copyFiles', (dynamic args) {
      if (isDisposed()) return false;
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final src = resolveHikerFile(map?['src']?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
        final dst = resolveHikerFile(map?['dst']?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
        if (src == null || dst == null) return false;
        return HikerWebProxyService.copyFilesSafe(src.path, dst.path);
      } catch (_) {
        return false;
      }
    });

    jsRuntime.onMessage('__native_listDir', (dynamic args) {
      if (isDisposed()) return <dynamic>[];
      return listDirectoryEntries(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
    });

    jsRuntime.onMessage('__native_queryMediaStoreAudio', (dynamic args) {
      if (isDisposed() || mediaStoreAudioHandler == null) return <dynamic>[];
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final uri = map?['uri']?.toString() ?? args?.toString() ?? '';
        return mediaStoreAudioHandler(uri);
      } catch (_) {
        return <dynamic>[];
      }
    });

    jsRuntime.onMessage('__native_downloadFile', (dynamic args) {
      if (isDisposed()) return '';
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final url = map?['url']?.toString().trim() ?? '';
        final rawPath = map?['path']?.toString().trim() ?? '';
        if (url.isEmpty || rawPath.isEmpty) return '';
        final target = resolveHikerFile(rawPath, ruleFilesDirectory: ruleFilesDirectory);
        if (target == null) return '';
        if (url.startsWith('hiker://files/') || url.startsWith('file://')) {
          final src = resolveReadableHikerFile(url, ruleFilesDirectory: ruleFilesDirectory);
          if (src != null && src.existsSync()) {
            target.parent.createSync(recursive: true);
            src.copySync(target.path);
            return rawPath;
          }
          return '';
        }
        if (url.startsWith('http://') || url.startsWith('https://')) {
          final headers = <String, String>{};
          final rawHeaders = map?['headers'];
          if (rawHeaders is Map) {
            rawHeaders.forEach((k, v) {
              if (k != null && v != null) headers[k.toString()] = v.toString();
            });
          }
          _downloadHttpToFile(url, target, headers);
          return rawPath;
        }
      } catch (_) {}
      return '';
    });
  }

  static void _downloadHttpToFile(String url, File target, Map<String, String> headers) {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    client.getUrl(Uri.parse(url)).then((req) {
      headers.forEach((k, v) => req.headers.set(k, v));
      return req.close();
    }).then((res) async {
      if (res.statusCode >= 200 && res.statusCode < 400) {
        await target.parent.create(recursive: true);
        final sink = target.openWrite();
        await res.pipe(sink);
      }
    }).catchError((_) {}).whenComplete(() => client.close());
  }
}
