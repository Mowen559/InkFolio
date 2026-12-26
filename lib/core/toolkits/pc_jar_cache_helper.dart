import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

class JarInspectionMeta {
  final String stamp;
  final String digest;
  final bool hasClass;
  final bool hasDex;
  final String? nativeHint;
  final Set<String> classEntries;

  const JarInspectionMeta({
    required this.stamp,
    required this.digest,
    required this.hasClass,
    required this.hasDex,
    required this.nativeHint,
    required this.classEntries,
  });
}

class _NegCacheEntry {
  final String message;
  final DateTime expireAt;
  const _NegCacheEntry(this.message, this.expireAt);
}

/// PC 端 TVBox JAR 元数据缓存、Isolate ZIP/SHA-256 探测、SingleFlight 单飞表、负缓存与工具链缓存助手。
class PcJarCacheHelper {
  PcJarCacheHelper._();

  static const Duration negativeCacheTtl = Duration(seconds: 120);

  static String? _cachedJavaExe;
  static bool _javaProbed = false;
  static String? _cachedShimsJar;
  static bool _shimsProbed = false;
  static String? _cachedDepsJar;
  static bool _depsProbed = false;
  static String? _cachedDex2Jar;
  static bool _d2jProbed = false;

  static final Map<String, JarInspectionMeta> _metaCache = {};
  static final Map<String, _NegCacheEntry> _negCache = {};
  static final Set<String> _requiresUnidbgDigests = {};
  static final Map<String, Future<File>> _inFlightDownloads = {};
  static final Map<String, Future<File?>> _inFlightConversions = {};

  static void invalidateAll() {
    _cachedJavaExe = null;
    _javaProbed = false;
    _cachedShimsJar = null;
    _shimsProbed = false;
    _cachedDepsJar = null;
    _depsProbed = false;
    _cachedDex2Jar = null;
    _d2jProbed = false;
    _metaCache.clear();
    _negCache.clear();
    _requiresUnidbgDigests.clear();
  }

  static Future<String?> cachedJava(Future<String?> Function() probe) async {
    if (_javaProbed && _cachedJavaExe != null && File(_cachedJavaExe!).existsSync()) {
      return _cachedJavaExe;
    }
    _cachedJavaExe = await probe();
    _javaProbed = _cachedJavaExe != null;
    return _cachedJavaExe;
  }

  static Future<String?> cachedShims(Future<String?> Function() probe) async {
    if (_shimsProbed && _cachedShimsJar != null && File(_cachedShimsJar!).existsSync()) {
      return _cachedShimsJar;
    }
    _cachedShimsJar = await probe();
    _shimsProbed = _cachedShimsJar != null;
    return _cachedShimsJar;
  }

  static Future<String?> cachedDeps(Future<String?> Function() probe) async {
    if (_depsProbed && _cachedDepsJar != null && File(_cachedDepsJar!).existsSync()) {
      return _cachedDepsJar;
    }
    _cachedDepsJar = await probe();
    _depsProbed = _cachedDepsJar != null;
    return _cachedDepsJar;
  }

  static Future<String?> cachedDex2Jar(Future<String?> Function() probe) async {
    if (_d2jProbed && _cachedDex2Jar != null && File(_cachedDex2Jar!).existsSync()) {
      return _cachedDex2Jar;
    }
    _cachedDex2Jar = await probe();
    _d2jProbed = _cachedDex2Jar != null;
    return _cachedDex2Jar;
  }

  static void markRequiresUnidbg(String digest) {
    if (digest.isNotEmpty) _requiresUnidbgDigests.add(digest);
  }

  static bool requiresUnidbg(String digest) => _requiresUnidbgDigests.contains(digest);

  /// 追加已安装的轻量 Android 桩与 `org.json` 依赖 JAR（不改动 `tvbox-jar-shims.jar`，解决无 `.so` 源缺 `android.os.Handler` / `org.json.JSONTokener`）
  static void appendOptionalJvmSupportJars(List<String> depPaths, String? persistentRoot) {
    final root = persistentRoot?.trim() ?? '';
    if (root.isEmpty) return;
    final packDir = Directory(p.join(root, 'tvbox_runtime', 'tvbox-unidbg-pack'));
    if (!packDir.existsSync()) return;
    final seen = depPaths.map((e) => e.toLowerCase()).toSet();
    final stubsJar = File(p.join(packDir.path, 'android-stubs.jar'));
    if (stubsJar.existsSync() && seen.add(stubsJar.path.toLowerCase())) {
      depPaths.add(stubsJar.path);
    }
    final depsDir = Directory(p.join(packDir.path, 'deps'));
    if (!depsDir.existsSync()) return;
    final jsonJars = depsDir
        .listSync()
        .whereType<File>()
        .where((f) {
          final name = p.basename(f.path).toLowerCase();
          return name.startsWith('json-') && name.endsWith('.jar');
        })
        .map((f) => f.path)
        .toList()
      ..sort();
    for (final j in jsonJars) {
      if (seen.add(j.toLowerCase())) depPaths.add(j);
    }
  }

  static String? getNegativeCache(String key, {bool forceRetry = false}) {
    if (forceRetry) {
      _negCache.remove(key);
      return null;
    }
    final entry = _negCache[key];
    if (entry == null) return null;
    if (DateTime.now().isAfter(entry.expireAt)) {
      _negCache.remove(key);
      return null;
    }
    return entry.message;
  }

  static void putNegativeCache(String key, String message) {
    if (_negCache.length > 128) _negCache.clear();
    _negCache[key] = _NegCacheEntry(message, DateTime.now().add(negativeCacheTtl));
  }

  static void clearNegativeCache(String key) => _negCache.remove(key);

  static Future<File> singleFlightDownload(String key, Future<File> Function() runner) {
    final existing = _inFlightDownloads[key];
    if (existing != null) return existing;
    final fut = runner();
    _inFlightDownloads[key] = fut;
    fut.whenComplete(() => _inFlightDownloads.remove(key));
    return fut;
  }

  static Future<File?> singleFlightConvert(String key, Future<File?> Function() runner) {
    final existing = _inFlightConversions[key];
    if (existing != null) return existing;
    final fut = runner();
    _inFlightConversions[key] = fut;
    fut.whenComplete(() => _inFlightConversions.remove(key));
    return fut;
  }

  /// 在后台 Isolate 中计算 SHA-256 与 ZIP 条目索引（UI 线程零阻塞）。
  static Future<JarInspectionMeta> inspectJar(File file, {bool forceRefresh = false}) async {
    final stat = await file.stat();
    final stamp = '${stat.size}:${stat.modified.millisecondsSinceEpoch}';
    final cached = _metaCache[file.path];
    if (!forceRefresh && cached != null && cached.stamp == stamp) {
      return cached;
    }
    final filePath = file.path;
    final result = await Isolate.run(() {
      final bytes = File(filePath).readAsBytesSync();
      final digest = sha256.convert(bytes).toString();
      var hasClass = false;
      var hasDex = false;
      String? nativeHint;
      final classSet = <String>{};
      final isZip = bytes.length >= 4 && bytes[0] == 0x50 && bytes[1] == 0x4b;
      if (!isZip && bytes.length >= 4 && bytes[0] == 0x64 && bytes[1] == 0x65 && bytes[2] == 0x78) {
        hasDex = true;
      } else if (isZip) {
        try {
          final archive = ZipDecoder().decodeBytes(bytes);
          for (final f in archive.files) {
            final name = f.name.replaceAll('\\', '/');
            final lower = name.toLowerCase();
            if (lower.endsWith('.class')) {
              hasClass = true;
              classSet.add(name);
            }
            if (RegExp(r'^classes\d*\.dex$').hasMatch(lower) || lower.endsWith('.dex')) {
              hasDex = true;
            }
            if (nativeHint == null &&
                ((lower.startsWith('assets/') && (lower.endsWith('.guard') || (lower.contains('guard') && lower.endsWith('.so')))) ||
                    (lower.startsWith('lib/') && lower.endsWith('.so')))) {
              nativeHint = p.basename(lower);
            }
          }
        } catch (_) {}
      }
      return (
        digest: digest,
        hasClass: hasClass,
        hasDex: hasDex,
        nativeHint: nativeHint,
        classEntries: classSet,
      );
    });
    final meta = JarInspectionMeta(
      stamp: stamp,
      digest: result.digest,
      hasClass: result.hasClass,
      hasDex: result.hasDex,
      nativeHint: result.nativeHint,
      classEntries: result.classEntries,
    );
    if (_metaCache.length > 64) _metaCache.clear();
    _metaCache[file.path] = meta;
    return meta;
  }

  /// 计算按 dex/jar 体积自适应的 dex2jar JVM 堆上限（256m ~ 1024m）。
  static int computeDexHeapMb(int rawByteLength) {
    final mb = (rawByteLength / (1024 * 1024)).ceil();
    final est = mb * 128;
    if (est < 256) return 256;
    if (est > 1024) return 1024;
    return est;
  }

  /// 构造跨平台安全的 dex2jar 启动命令（Windows 绕过 `.bat` 壳直启 `Dex2jarCmd`，规避中文/空格路径坑）。
  static ({String exe, List<String> args, bool runInShell}) buildDex2JarCommand({
    required String? javaExe,
    required String d2jBin,
    required String rawJarPath,
    required String outPartPath,
    required int rawByteLength,
  }) {
    final heapMb = computeDexHeapMb(rawByteLength);
    final isScript = RegExp(r'\.(bat|cmd|sh)$', caseSensitive: false).hasMatch(d2jBin);
    final libDir = Directory(p.join(p.dirname(d2jBin), 'lib'));
    if (javaExe != null && javaExe.isNotEmpty && isScript && libDir.existsSync()) {
      final sep = Platform.isWindows ? ';' : ':';
      final cp = libDir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.toLowerCase().endsWith('.jar'))
          .map((f) => f.path)
          .join(sep);
      if (cp.isNotEmpty) {
        return (
          exe: javaExe,
          args: ['-Xms64m', '-Xmx${heapMb}m', '-cp', cp, 'com.googlecode.dex2jar.tools.Dex2jarCmd', '-f', '-o', outPartPath, rawJarPath],
          runInShell: false,
        );
      }
    }
    if (!isScript && javaExe != null && javaExe.isNotEmpty) {
      return (
        exe: javaExe,
        args: ['-Xms64m', '-Xmx${heapMb}m', '-jar', d2jBin, '-f', '-o', outPartPath, rawJarPath],
        runInShell: false,
      );
    }
    return (
      exe: d2jBin,
      args: ['-f', '-o', outPartPath, rawJarPath],
      runInShell: Platform.isWindows,
    );
  }

  static void logPerf({
    required String stage,
    required String runtime,
    required bool cacheHit,
    int downloadMs = 0,
    int convertMs = 0,
    int invokeMs = 0,
    required int totalMs,
    bool negCacheHit = false,
  }) {
    debugPrint(
      '[TvboxPerf] stage=$stage runtime=$runtime cacheHit=$cacheHit negCacheHit=$negCacheHit downloadMs=$downloadMs convertMs=$convertMs invokeMs=$invokeMs totalMs=$totalMs',
    );
  }
}
