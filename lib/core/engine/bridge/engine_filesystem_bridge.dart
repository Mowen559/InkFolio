import 'dart:io';
import 'package:flutter_js/flutter_js.dart';
import 'js_code_sanitizer.dart';

/// 沙箱本地文件系统桥接器
///
/// 专职负责沙箱环境内文件路径安全转换（隔离跨目录穿透）与基础 CRUD 通道注册。
class EngineFileSystemBridge {
  EngineFileSystemBridge._();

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

    final rootDir = Directory(
      ruleFilesDirectory ??
          '${Directory.systemTemp.path}${Platform.pathSeparator}deepcloud_hiker_files',
    );
    return File('${rootDir.path}${Platform.pathSeparator}${segments.join(Platform.pathSeparator)}');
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
      final target = resolveHikerFile(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
      return (target != null && target.existsSync()) ? target.readAsStringSync() : '';
    });

    jsRuntime.onMessage('__native_fileExist', (dynamic args) {
      if (isDisposed()) return false;
      final target = resolveHikerFile(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
      return target != null && target.existsSync();
    });

    jsRuntime.onMessage('__native_deleteFile', (dynamic args) {
      if (isDisposed()) return false;
      final target = resolveHikerFile(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
      if (target != null && target.existsSync()) target.deleteSync();
      return true;
    });
  }
}
