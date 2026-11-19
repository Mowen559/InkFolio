import 'dart:io';
import 'package:flutter_js/flutter_js.dart';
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
    final primary = resolveHikerFile(rawPath, ruleFilesDirectory: ruleFilesDirectory);
    if (primary != null && primary.existsSync()) return primary;
    if (ruleFilesDirectory == null && _persistentRootDirectory != null) {
      final legacy = resolveHikerFile(rawPath, ruleFilesDirectory: _legacyTempRootDirectory);
      if (legacy != null && legacy.existsSync()) return legacy;
    }
    return primary;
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
      final target = resolveReadableHikerFile(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
      return target != null && target.existsSync();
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
  }
}
