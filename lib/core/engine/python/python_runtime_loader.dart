import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import '../../config/app_directory_resolver.dart';
import 'pyspider_daemon_source.dart';
import 'pyspider_embedded_script.dart';

/// 跨平台 Python 运行时双源资源加载器
///
/// 遵循极简单一职责原则，负责本地持久化缓存、随包内置资产及远程按需 CDN
/// 资源的三级寻址、校验、解包与挂载准备。
class PythonRuntimeLoader {
  static const String runtimeFolderName = 'python_runtime';
  static const String bundledAssetPath = 'assets/python/app.zip';
  static const String markerFileName = '.runtime_ready';

  static String? _cachedRuntimePath;
  static String? _lastBaseFilesDir;

  /// 获取当前已解析的运行时目录缓存 (若存在)
  static Directory? getCachedRuntimeDirectory() {
    if (_cachedRuntimePath != null && Directory(_cachedRuntimePath!).existsSync()) {
      return Directory(_cachedRuntimePath!);
    }
    return null;
  }

  /// 同步获取并按需初始化 Python 运行时目录（供 QuickJS 阻塞桥接冷启动兜底）
  static Directory? getOrInitRuntimeDirectorySync({String? baseFilesDir}) {
    final cached = getCachedRuntimeDirectory();
    if (cached != null) {
      _ensureScaffoldFilesSync(cached);
      return cached;
    }
    final candidateBase = (baseFilesDir != null && baseFilesDir.trim().isNotEmpty)
        ? baseFilesDir.trim()
        : _lastBaseFilesDir;
    Directory? target;
    if (candidateBase != null && candidateBase.isNotEmpty) {
      final baseName = p.basename(candidateBase);
      final parentDir = baseName == 'deepcloud_hiker_files'
          ? p.dirname(candidateBase)
          : candidateBase;
      target = Directory(p.join(parentDir, runtimeFolderName));
    }
    if (target != null) {
      try {
        if (!target.existsSync()) target.createSync(recursive: true);
        _ensureScaffoldFilesSync(target);
        _cachedRuntimePath = target.path;
        return target;
      } catch (_) {}
    }
    return null;
  }

  /// 安全发现当前沙箱目录内的用户自装 `libs_py` 库目录（零硬编码外部路径）
  static List<String> discoverExtraLibDirs({String? filesDir}) {
    final base = (filesDir != null && filesDir.trim().isNotEmpty)
        ? filesDir.trim()
        : _lastBaseFilesDir;
    if (base == null || base.isEmpty) return const <String>[];
    final dataDir = Directory(p.join(base, 'data'));
    if (!dataDir.existsSync()) return const <String>[];
    final found = <String>{};
    void walk(Directory dir, int depth) {
      if (depth > 4) return;
      List<FileSystemEntity> children;
      try {
        children = dir.listSync(followLinks: false);
      } catch (_) {
        return;
      }
      for (final entity in children) {
        if (entity is! Directory) continue;
        final name = p.basename(entity.path).toLowerCase();
        if (name == 'libs_py') {
          found.add(entity.path);
          continue;
        }
        if (name == '__pycache__' || name == 'arm64-v8a' || name == 'cache') {
          continue;
        }
        walk(entity, depth + 1);
      }
    }
    walk(dataDir, 0);
    return found.toList(growable: false);
  }

  /// 获取已就绪的本地 Python 运行时根目录
  static Future<String> getRuntimePath({
    String? fallbackCdnUrl,
    String? expectedSha256,
  }) async {
    if (_cachedRuntimePath != null &&
        Directory(_cachedRuntimePath!).existsSync()) {
      return _cachedRuntimePath!;
    }

    final targetDir = await _resolveTargetDirectory();
    await _ensureScaffoldFiles(targetDir);
    final markerFile = File(p.join(targetDir.path, markerFileName));

    if (await markerFile.exists()) {
      _cachedRuntimePath = targetDir.path;
      return targetDir.path;
    }

    // 1. 优先尝试从随包 Assets 解压挂载
    final extractedFromBundle = await _tryExtractBundledAssets(targetDir);
    if (extractedFromBundle) {
      await markerFile.writeAsString(DateTime.now().toIso8601String());
      _cachedRuntimePath = targetDir.path;
      return targetDir.path;
    }

    // 2. 若未内置且提供了 CDN 地址，执行按需静默下载
    if (fallbackCdnUrl != null && fallbackCdnUrl.isNotEmpty) {
      final downloaded = await downloadAndExtractRuntime(
        cdnUrl: fallbackCdnUrl,
        expectedSha256: expectedSha256,
      );
      if (downloaded) {
        _cachedRuntimePath = targetDir.path;
        return targetDir.path;
      }
    }

    // 3. 兜底返回目录结构（允许空载离线模式）
    _cachedRuntimePath = targetDir.path;
    return targetDir.path;
  }

  /// 检查运行时环境是否完整就绪
  static Future<bool> isRuntimeReady() async {
    final targetDir = await _resolveTargetDirectory();
    await _ensureScaffoldFiles(targetDir);
    final markerFile = File(p.join(targetDir.path, markerFileName));
    return markerFile.exists();
  }

  /// 从远程 CDN 静默按需拉取并解压运行时包
  static Future<bool> downloadAndExtractRuntime({
    required String cdnUrl,
    String? expectedSha256,
  }) async {
    try {
      final client = HttpClient();
      final request = await client.getUrl(Uri.parse(cdnUrl));
      final response = await request.close();

      if (response.statusCode != HttpStatus.ok) {
        return false;
      }

      final bytes = await consolidateHttpClientResponseBytes(response);

      // 校验 SHA256 完整性
      if (expectedSha256 != null && expectedSha256.isNotEmpty) {
        final actualSha256 = sha256.convert(bytes).toString();
        if (actualSha256.toLowerCase() != expectedSha256.toLowerCase()) {
          return false;
        }
      }

      final targetDir = await _resolveTargetDirectory();
      await _extractZipBytes(bytes, targetDir);

      final marker = File(p.join(targetDir.path, markerFileName));
      await marker.writeAsString(DateTime.now().toIso8601String());
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 尝试从本地 Assets 解压随包绑定的运行时
  static Future<bool> _tryExtractBundledAssets(Directory targetDir) async {
    try {
      final byteData = await rootBundle.load(bundledAssetPath);
      final bytes = byteData.buffer.asUint8List();
      await _extractZipBytes(bytes, targetDir);
      return true;
    } catch (_) {
      // 资产包不存在或读取失败，平滑降级
      return false;
    }
  }

  /// 统一解压 ZIP 字节流到目标目录
  static Future<void> _extractZipBytes(
    Uint8List bytes,
    Directory targetDir,
  ) async {
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    final archive = ZipDecoder().decodeBytes(bytes);
    for (final file in archive) {
      final filename = file.name;
      final outPath = p.join(targetDir.path, filename);

      if (file.isFile) {
        final outFile = File(outPath);
        await outFile.parent.create(recursive: true);
        await outFile.writeAsBytes(file.content as List<int>);
      } else {
        await Directory(outPath).create(recursive: true);
      }
    }
  }

  /// 确保通用的 BaseSpider 与调度脚手架文件就绪（同步）
  static void _ensureScaffoldFilesSync(Directory targetDir) {
    try {
      final baseDir = Directory(p.join(targetDir.path, 'base'));
      if (!baseDir.existsSync()) baseDir.createSync(recursive: true);
      File(p.join(baseDir.path, 'spider.py')).writeAsStringSync(PySpiderEmbeddedScript.baseSpiderSource);
      final initPy = File(p.join(baseDir.path, '__init__.py'));
      if (!initPy.existsSync()) {
        initPy.writeAsStringSync('from .spider import Spider, BaseSpider\n');
      }
      File(p.join(targetDir.path, 'pyspider_entry.py')).writeAsStringSync(PySpiderEmbeddedScript.entrySource);
      File(p.join(targetDir.path, 'pyspider_daemon.py')).writeAsStringSync(PySpiderDaemonSource.source);
    } catch (_) {}
  }

  /// 确保通用的 BaseSpider 与调度脚手架文件就绪
  static Future<void> _ensureScaffoldFiles(Directory targetDir) async {
    try {
      _ensureScaffoldFilesSync(targetDir);
      await ensureChaquopyVirtualStubs(baseFilesDir: targetDir.parent.path);
    } catch (_) {}
  }

  /// 为旧版 Chaquopy 依赖型小程序生成全端虚拟桩脚手架
  static Future<void> ensureChaquopyVirtualStubs({String? baseFilesDir}) async {
    try {
      final base = baseFilesDir;
      if (base == null || base.isEmpty) return;
      _lastBaseFilesDir = base;
      final candidates = [
        p.join(base, 'data', 'chaquopy'),
        p.join(base, 'data', 'PyHub', 'chaquopy'),
        p.join(base, 'data', 'PY源盒子', 'chaquopy'),
      ];
      for (final dirPath in candidates) {
        final d = Directory(dirPath);
        if (!await d.exists()) await d.create(recursive: true);
        final apk = File(p.join(dirPath, 'chaquopy.apk'));
        if (!await apk.exists()) await apk.writeAsString('');
        final dex = File(p.join(dirPath, 'classes.dex'));
        if (!await dex.exists()) await dex.writeAsString('');
        final arm = Directory(p.join(dirPath, 'arm64-v8a'));
        if (!await arm.exists()) await arm.create(recursive: true);
        final libs = Directory(p.join(dirPath, 'libs_py'));
        if (!await libs.exists()) await libs.create(recursive: true);
      }
    } catch (_) {}
  }

  /// 解析当前平台的持久化目标存储目录
  static Future<Directory> _resolveTargetDirectory() async {
    final appDir = await AppDirectoryResolver.resolveSupportDirectory();
    final target = Directory(p.join(appDir.path, runtimeFolderName));
    if (!await target.exists()) {
      await target.create(recursive: true);
    }
    return target;
  }
}
