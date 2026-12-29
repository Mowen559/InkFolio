import 'dart:convert';
import 'dart:io';
import 'dart:io' as io;
import 'package:archive/archive_io.dart' hide ZLibDecoder;
import 'package:flutter/foundation.dart';
import 'package:flutter_js/flutter_js.dart';
import '../../network/http_file_downloader.dart';
import '../../network/response_charset_decoder.dart';
import '../../player/hiker_web_proxy_service.dart';
import 'filesystem_dir_scanner.dart';
import 'filesystem_path_resolver.dart';
import 'js_code_sanitizer.dart';
import 'quickjs_direct_ffi_binder.dart';
import '../neutral_source_injection_bridge.dart';
import 'random_access_file_bridge.dart';

/// 沙箱本地文件系统桥接门面 (Facade)
///
/// 职责已拆解至 `FilesystemPathResolver` 与 `FilesystemDirScanner`，本类维持既有静态 API 与 Native 通道注册契约。
class EngineFileSystemBridge {
  EngineFileSystemBridge._();
  static final _randomFiles = Expando<RandomAccessFileBridge>();

  static void closeRandomFiles(JavascriptRuntime runtime) {
    _randomFiles[runtime]?.close();
    _randomFiles[runtime] = null;
  }

  /// 仅供单元测试覆盖桌面端用户主目录路径
  @visibleForTesting
  static String? get debugDesktopHomeOverride => FilesystemPathResolver.debugDesktopHomeOverride;

  @visibleForTesting
  static set debugDesktopHomeOverride(String? value) {
    FilesystemPathResolver.debugDesktopHomeOverride = value;
  }

  /// 配置持久化沙箱根目录（移动端由 `getApplicationSupportDirectory()` 初始化，杜绝被手机管家清理）
  static void setPersistentRootDirectory(String? path) =>
      FilesystemPathResolver.setPersistentRootDirectory(path);

  /// 当前持久化根目录（未初始化时为 null）
  static String? get persistentRootDirectory => FilesystemPathResolver.persistentRootDirectory;

  /// 安全解析沙箱文件路径（防止目录穿透）
  static File? resolveHikerFile(String rawPath, {String? ruleFilesDirectory}) =>
      FilesystemPathResolver.resolveHikerFile(rawPath, ruleFilesDirectory: ruleFilesDirectory);

  /// 带旧临时目录兼容回读的文件解析（仅用于只读查询，确保老版本升级零丢文件）
  static File? resolveReadableHikerFile(String rawPath, {String? ruleFilesDirectory}) =>
      FilesystemPathResolver.resolveReadableHikerFile(rawPath, ruleFilesDirectory: ruleFilesDirectory);

  /// 将虚拟路径 (hiker://files/... 或 file://...) 解析为操作系统物理绝对路径
  static String resolveAbsolutePath(String rawPath, {String? ruleFilesDirectory}) =>
      FilesystemPathResolver.resolveAbsolutePath(rawPath, ruleFilesDirectory: ruleFilesDirectory);

  /// 净化文件名中的控制字符（如 `\t`）及 Windows 非法字符
  static String sanitizeBasenameForOs(String fullPath) =>
      FilesystemPathResolver.sanitizeBasenameForOs(fullPath);

  /// 查询可读文件/目录的精确状态（供 JS java.io.File 垫片与测试用例复用）
  static Map<String, dynamic> inspectPathStat(String rawPath, {String? ruleFilesDirectory}) =>
      FilesystemDirScanner.inspectPathStat(rawPath, ruleFilesDirectory: ruleFilesDirectory);

  /// 批处理列举目录条目（支持 Junction/符号链接、Windows `/` 盘符、扩展名过滤与 mtime 短缓存）
  static List<Map<String, dynamic>> listDirectoryDetailed(
    String rawPath, {
    String? ruleFilesDirectory,
    List<String>? extFilter,
    bool forceRefresh = false,
  }) =>
      FilesystemDirScanner.listDirectoryDetailed(
        rawPath,
        ruleFilesDirectory: ruleFilesDirectory,
        extFilter: extFilter,
        forceRefresh: forceRefresh,
      );

  /// 列举目录项（向后兼容入口，内部统一委派给 `FilesystemDirScanner`）
  static List<Map<String, dynamic>> listDirectoryEntries(
    String rawPath, {
    String? ruleFilesDirectory,
  }) =>
      FilesystemDirScanner.listDirectoryDetailed(
        rawPath,
        ruleFilesDirectory: ruleFilesDirectory,
      );

  static final Map<String, ({int mtimeMs, int length, String content})> _textReadCache = {};

  static void _invalidateReadCache(String? filePath) {
    if (filePath == null || filePath.isEmpty) {
      _textReadCache.clear();
    } else {
      _textReadCache.remove(filePath);
    }
  }

  static String _readTextCached(File target) {
    final key = target.path;
    final stat = target.statSync();
    if (stat.type != FileSystemEntityType.file) return '';
    final mtimeMs = stat.modified.millisecondsSinceEpoch;
    final cached = _textReadCache[key];
    if (cached != null && cached.mtimeMs == mtimeMs && cached.length == stat.size) {
      return cached.content;
    }
    final content = target.readAsStringSync();
    if (stat.size <= 512 * 1024) {
      if (_textReadCache.length >= 256) {
        _textReadCache.remove(_textReadCache.keys.first);
      }
      _textReadCache[key] = (mtimeMs: mtimeMs, length: stat.size, content: content);
    }
    return content;
  }

  /// 主动使目录扫描短缓存失效
  static void invalidateDirCache([String? rawPath, String? ruleFilesDirectory]) {
    _textReadCache.clear();
    FilesystemDirScanner.invalidateCache(rawPath, ruleFilesDirectory);
  }

  /// 注册文件系统 Native 通道
  static void registerChannels(
    JavascriptRuntime jsRuntime, {
    required String? ruleFilesDirectory,
    required bool Function() isDisposed,
    List<Map<String, dynamic>> Function(String uri)? mediaStoreAudioHandler,
    bool Function(String url, String targetPath, Map<String, String> headers)? downloadFileHandler,
  }) {
    NeutralSourceInjectionBridge.register(jsRuntime, isDisposed: isDisposed);
    final randomFiles = _randomFiles[jsRuntime] ??= RandomAccessFileBridge(ruleFilesDirectory);
    jsRuntime.onMessage('__native_randomAccessFile', (dynamic args) {
      if (isDisposed()) return jsonEncode({'ok': false, 'error': 'Rule engine disposed'});
      return randomFiles.invoke(args);
    });
    jsRuntime.onMessage('__native_getPath', (dynamic args) {
      if (isDisposed()) return '';
      final raw = args?.toString() ?? '';
      final target = resolveHikerFile(raw, ruleFilesDirectory: ruleFilesDirectory);
      if (target == null) return '';
      var uriStr = Uri.file(target.path).toString();
      if ((raw.endsWith('/') || raw.endsWith('\\')) && !uriStr.endsWith('/')) {
        uriStr = '$uriStr/';
      }
      return uriStr;
    });

    jsRuntime.onMessage('__native_writeFile', (dynamic args) {
      if (isDisposed()) return false;
      try {
        final map = JsCodeSanitizer.safeMap(args);
        if (map == null) return false;
        final raw = map['path']?.toString() ?? '';
        final target = resolveHikerFile(raw, ruleFilesDirectory: ruleFilesDirectory);
        if (target == null) return false;
        target.parent.createSync(recursive: true);
        final append = map['append'] == true || map['append'] == 'true';
        target.writeAsStringSync(
          map['content']?.toString() ?? '',
          mode: append ? FileMode.append : FileMode.write,
        );
        invalidateDirCache(target.parent.path, ruleFilesDirectory);
        return true;
      } catch (_) {
        return false;
      }
    });

    jsRuntime.onMessage('__native_readFile', (dynamic args) {
      if (isDisposed()) return '';
      final target = resolveReadableHikerFile(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
      if (target == null) return '';
      try {
        return _readTextCached(target);
      } catch (_) {
        return '';
      }
    });

    jsRuntime.onMessage('__native_readFileBytes', (dynamic args) {
      if (isDisposed()) return '';
      final target = resolveReadableHikerFile(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
      if (target == null) return '';
      try {
        return base64Encode(target.readAsBytesSync());
      } catch (_) {
        return '';
      }
    });

    jsRuntime.onMessage('__native_zipList', (dynamic args) {
      if (isDisposed()) return '[]';
      final target = resolveReadableHikerFile(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
      if (target == null) return '[]';
      try {
        final archive = ZipDecoder().decodeBytes(target.readAsBytesSync());
        return jsonEncode(archive.files.map((f) => {'name': f.name, 'size': f.size, 'isDir': !f.isFile}).toList());
      } catch (_) {
        return '[]';
      }
    });

    jsRuntime.onMessage('__native_zipReadEntry', (dynamic args) {
      if (isDisposed()) return '';
      try {
        final map = JsCodeSanitizer.safeMap(args);
        if (map == null) return '';
        final target = resolveReadableHikerFile(map['path']?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
        final entryName = map['entry']?.toString() ?? '';
        if (target == null || entryName.isEmpty) return '';
        final archive = ZipDecoder().decodeBytes(target.readAsBytesSync());
        final file = archive.findFile(entryName);
        if (file == null) return '';
        return base64Encode(file.content as List<int>);
      } catch (_) {
        return '';
      }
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

    jsRuntime.onMessage('__native_getFileMtime', (dynamic args) {
      if (isDisposed()) return 0;
      final stat = inspectPathStat(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
      return stat['exists'] == true ? (stat['mtime'] ?? 0) : 0;
    });

    jsRuntime.onMessage('__native_deleteFile', (dynamic args) {
      if (isDisposed()) return false;
      final target = resolveHikerFile(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
      if (target != null && target.existsSync()) {
        _invalidateReadCache(target.path);
        target.deleteSync();
        invalidateDirCache(target.parent.path, ruleFilesDirectory);
      }
      return true;
    });

    jsRuntime.onMessage('__native_renameFile', (dynamic args) {
      if (isDisposed()) return false;
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final src = map?['src']?.toString() ?? '';
        final dst = map?['dst']?.toString() ?? '';
        final srcFile = resolveHikerFile(src, ruleFilesDirectory: ruleFilesDirectory);
        final sanitizedDst = FilesystemPathResolver.sanitizeBasenameForOs(dst);
        final dstFile = resolveHikerFile(sanitizedDst, ruleFilesDirectory: ruleFilesDirectory);
        if (srcFile == null || dstFile == null || !srcFile.existsSync()) return false;
        dstFile.parent.createSync(recursive: true);
        if (dstFile.existsSync()) {
          try { dstFile.deleteSync(); } catch (_) {}
        }
        srcFile.renameSync(dstFile.path);
        _invalidateReadCache(srcFile.path);
        _invalidateReadCache(dstFile.path);
        invalidateDirCache(srcFile.parent.path, ruleFilesDirectory);
        invalidateDirCache(dstFile.parent.path, ruleFilesDirectory);
        return true;
      } catch (_) {
        return false;
      }
    });

    jsRuntime.onMessage('__native_mkdirs', (dynamic args) {
      if (isDisposed()) return false;
      try {
        final raw = args?.toString() ?? '';
        final target = resolveHikerFile(raw, ruleFilesDirectory: ruleFilesDirectory);
        if (target == null) return false;
        Directory(target.path).createSync(recursive: true);
        invalidateDirCache(target.path, ruleFilesDirectory);
        return true;
      } catch (_) {
        return false;
      }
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
        invalidateDirCache(target.parent.path, ruleFilesDirectory);
        return true;
      } catch (_) {
        return false;
      }
    });

    jsRuntime.onMessage('__native_writeBase64File', (dynamic args) {
      if (isDisposed()) return false;
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final filePath = map?['path']?.toString() ?? '';
        final b64 = map?['base64']?.toString() ?? '';
        final target = resolveHikerFile(filePath, ruleFilesDirectory: ruleFilesDirectory);
        if (target == null) return false;
        final bytes = b64.isEmpty ? const <int>[] : base64Decode(b64);
        target.parent.createSync(recursive: true);
        target.writeAsBytesSync(bytes);
        invalidateDirCache(target.parent.path, ruleFilesDirectory);
        return true;
      } catch (_) {
        return false;
      }
    });

    QuickJsDirectFfiBinder.bindGlobalFunction(
      jsRuntime,
      '__native_writeBinaryFile',
      (dynamic filePathRaw, dynamic bytesRaw) {
        if (isDisposed()) return false;
        try {
          final filePath = filePathRaw?.toString() ?? '';
          final target = resolveHikerFile(filePath, ruleFilesDirectory: ruleFilesDirectory);
          if (target == null) return false;
          final bytes = bytesRaw is Uint8List ? bytesRaw : const <int>[];
          target.parent.createSync(recursive: true);
          target.writeAsBytesSync(bytes);
          invalidateDirCache(target.parent.path, ruleFilesDirectory);
          return true;
        } catch (_) {
          return false;
        }
      },
    );

    jsRuntime.onMessage('__native_unzip', (dynamic args) {
      if (isDisposed()) return false;
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final zipFile = resolveHikerFile(map?['zipPath']?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
        final targetDir = resolveHikerFile(map?['targetDir']?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
        if (zipFile == null || targetDir == null || !zipFile.existsSync()) return false;
        final archive = ZipDecoder().decodeBytes(zipFile.readAsBytesSync());
        final basePath = targetDir.absolute.path;
        for (final entry in archive) {
          final cleanName = entry.name.replaceAll('\\', '/');
          if (cleanName.contains('..') || cleanName.startsWith('/')) continue;
          final outPath = '$basePath${Platform.pathSeparator}${cleanName.replaceAll('/', Platform.pathSeparator)}';
          if (entry.isFile) {
            final outFile = File(outPath);
            outFile.parent.createSync(recursive: true);
            outFile.writeAsBytesSync(entry.content as List<int>);
          } else {
            Directory(outPath).createSync(recursive: true);
          }
        }
        invalidateDirCache(targetDir.path, ruleFilesDirectory);
        return true;
      } catch (_) {
        return false;
      }
    });

    jsRuntime.onMessage('__native_zlibInflate', (dynamic args) {
      if (isDisposed()) return '';
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final rawB64 = map?['data']?.toString().trim() ?? '';
        if (rawB64.isEmpty) return '';
        final mode = map?['mode']?.toString().toLowerCase() ?? 'auto';
        final rawBytes = base64Decode(rawB64);
        List<int> decoded;
        if (mode == 'gzip' || (mode == 'auto' && rawBytes.length >= 2 && rawBytes[0] == 0x1F && rawBytes[1] == 0x8B)) {
          decoded = gzip.decode(rawBytes);
        } else if (mode == 'nowrap') {
          decoded = ZLibDecoder(raw: true).convert(rawBytes);
        } else {
          try {
            decoded = zlib.decode(rawBytes);
          } catch (_) {
            decoded = ZLibDecoder(raw: true).convert(rawBytes);
          }
        }
        return base64Encode(decoded);
      } catch (_) {
        return '';
      }
    });

    jsRuntime.onMessage('__native_zlibDeflate', (dynamic args) {
      if (isDisposed()) return '';
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final rawB64 = map?['data']?.toString().trim() ?? '';
        final rawBytes = rawB64.isEmpty ? const <int>[] : base64Decode(rawB64);
        final mode = map?['mode']?.toString().toLowerCase() ?? 'gzip';
        final List<int> encoded;
        if (mode == 'gzip') {
          encoded = gzip.encode(rawBytes);
        } else if (mode == 'nowrap') {
          encoded = io.ZLibEncoder(raw: true).convert(rawBytes);
        } else {
          encoded = zlib.encode(rawBytes);
        }
        return base64Encode(encoded);
      } catch (_) {
        return '';
      }
    });

    // java.lang.String(byte[], charset) 的原生字符集解码通道（GBK/GB2312/GB18030 等）
    jsRuntime.onMessage('__native_decode_charset', (dynamic args) {
      if (isDisposed()) return '';
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final rawB64 = map?['data']?.toString().trim() ?? '';
        if (rawB64.isEmpty) return '';
        final charset = map?['charset']?.toString().trim();
        final bytes = base64Decode(rawB64);
        return ResponseCharsetDecoder.decodeBytes(bytes, explicitCharset: charset);
      } catch (_) {
        return '';
      }
    });

    jsRuntime.onMessage('__native_copyFiles', (dynamic args) {
      if (isDisposed()) return false;
      try {
        final map = JsCodeSanitizer.safeMap(args);
        final src = resolveHikerFile(map?['src']?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
        final dst = resolveHikerFile(map?['dst']?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
        if (src == null || dst == null) return false;
        final ok = HikerWebProxyService.copyFilesSafe(src.path, dst.path);
        if (ok) invalidateDirCache(dst.parent.path, ruleFilesDirectory);
        return ok;
      } catch (_) {
        return false;
      }
    });

    jsRuntime.onMessage('__native_listDir', (dynamic args) {
      if (isDisposed()) return <dynamic>[];
      return listDirectoryDetailed(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
    });

    jsRuntime.onMessage('__native_listDirDetailed', (dynamic args) {
      if (isDisposed()) return <dynamic>[];
      final map = JsCodeSanitizer.safeMap(args);
      if (map != null) {
        final extRaw = map['extFilter'];
        final extFilter = extRaw is List ? extRaw.map((e) => e.toString()).toList() : null;
        return listDirectoryDetailed(
          map['path']?.toString() ?? '',
          ruleFilesDirectory: ruleFilesDirectory,
          extFilter: extFilter,
          forceRefresh: map['forceRefresh'] == true,
        );
      }
      return listDirectoryDetailed(args?.toString() ?? '', ruleFilesDirectory: ruleFilesDirectory);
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
            invalidateDirCache(target.parent.path, ruleFilesDirectory);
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
          final ok = downloadFileHandler != null
              ? downloadFileHandler(url, target.path, headers)
              : HttpFileDownloader.downloadSyncViaCurl(url: url, target: target, headers: headers);
          if (ok && target.existsSync()) {
            invalidateDirCache(target.parent.path, ruleFilesDirectory);
            return rawPath;
          }
          return '';
        }
      } catch (_) {}
      return '';
    });
  }
}
