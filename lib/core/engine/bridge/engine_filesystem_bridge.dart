import 'dart:io';
import 'package:flutter_js/flutter_js.dart';
import 'package:path/path.dart' as p;
import '../../player/hiker_web_proxy_service.dart';
import 'js_code_sanitizer.dart';

/// 沙箱本地文件系统桥接器
///
/// 专职负责沙箱环境内文件路径安全转换（隔离跨目录穿透）与基础 CRUD 通道注册。
class EngineFileSystemBridge {
  EngineFileSystemBridge._();

  static String? _persistentRootDirectory;

  /// 配置持久化沙箱根目录（移动端由 `getApplicationSupportDirectory()` 初始化，杜绝被手机管家清理）
  static void setPersistentRootDirectory(String? path) {
    final trimmed = path?.trim();
    _persistentRootDirectory = (trimmed != null && trimmed.isNotEmpty) ? trimmed : null;
  }

  /// 当前持久化根目录（未初始化时为 null）
  static String? get persistentRootDirectory => _persistentRootDirectory;

  static String get _legacyTempRootDirectory =>
      '${Directory.systemTemp.path}${Platform.pathSeparator}deepcloud_hiker_files';

  /// 安全解析沙箱文件路径（防止目录穿透）
  static File? resolveHikerFile(String rawPath, {String? ruleFilesDirectory}) {
    var rel = rawPath.trim();
    if (rel.isEmpty) return null;
    try {
      rel = Uri.decodeFull(rel);
    } catch (_) {}
    if (Platform.isWindows && RegExp(r'^/[a-zA-Z]:').hasMatch(rel)) {
      rel = rel.substring(1);
    }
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
    try {
      sanitized = Uri.decodeFull(sanitized);
    } catch (_) {}
    if (Platform.isWindows && RegExp(r'^/[a-zA-Z]:').hasMatch(sanitized)) {
      sanitized = sanitized.substring(1);
    }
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

  /// 注册文件系统 Native 通道
  static void registerChannels(
    JavascriptRuntime jsRuntime, {
    required String? ruleFilesDirectory,
    required bool Function() isDisposed,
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
      try {
        final target = resolveReadableHikerFile(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
        if (target == null) return false;
        return target.existsSync() || Directory(target.path).existsSync();
      } catch (_) {
        return false;
      }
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
      try {
        var rawPath = args?.toString().trim() ?? '';
        if (rawPath.isEmpty) return <dynamic>[];
        try {
          rawPath = Uri.decodeFull(rawPath);
        } catch (_) {}
        if (Platform.isWindows && RegExp(r'^/[a-zA-Z]:').hasMatch(rawPath)) {
          rawPath = rawPath.substring(1);
        }

        // 桌面仿真器环境自愈：如果传入了 Android 虚拟存储路径 /storage/emulated/0
        if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
          if (rawPath.startsWith('/storage/emulated/0')) {
            final home = Platform.environment['USERPROFILE'] ?? Platform.environment['HOME'] ?? '';
            rawPath = rawPath.replaceFirst('/storage/emulated/0', home);
          }
        }

        Directory? dir;
        final directDir = Directory(rawPath);
        if (directDir.existsSync()) {
          dir = directDir;
        } else {
          final resolved = resolveReadableHikerFile(rawPath, ruleFilesDirectory: ruleFilesDirectory);
          if (resolved != null && Directory(resolved.path).existsSync()) {
            dir = Directory(resolved.path);
          }
        }

        if (dir == null || !dir.existsSync()) {
          return <dynamic>[];
        }

        final list = <Map<String, dynamic>>[];
        final entities = dir.listSync(followLinks: false);
        for (final entity in entities) {
          final isD = entity is Directory;
          final isF = entity is File;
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
          list.add({
            'name': name,
            'path': entity.path,
            'isDirectory': isD,
            'isFile': isF,
            'size': size,
            'mtime': mtime,
          });
        }
        return list;
      } catch (_) {
        return <dynamic>[];
      }
    });
  }
}
