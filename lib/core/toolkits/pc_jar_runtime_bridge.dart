import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import '../config/app_directory_resolver.dart';
import '../engine/bridge/engine_filesystem_bridge.dart';
import 'pc_jar_cache_helper.dart';
import 'pc_tvbox_credential_sync.dart';
import 'pc_unidbg_spider_runner.dart';

/// PC 端纯中立离线 Jar 运行时桥接（快路径分流 + Isolate 探测 + 内容寻址 + SingleFlight + 能力协商 + 负缓存）。
class PcJarRuntimeBridge {
  PcJarRuntimeBridge._();

  static Process? _proc;
  static String _activeCtxDir = '';
  static Set<String>? _capabilities;
  static StreamSubscription<String>? _stdoutSub;
  static StreamSubscription<List<int>>? _stderrSub;
  static final Map<String, Completer<Map<String, dynamic>>> _pending = {};
  static int _seq = 0;
  static int _activeProxyPort = 0;
  static DateTime _pinnedUntil = DateTime.fromMillisecondsSinceEpoch(0);
  static bool _warming = false;

  static int get activeProxyPort => _activeProxyPort;
  static bool get isSessionPinned => DateTime.now().isBefore(_pinnedUntil);
  static bool get isDesktopSupported => !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  static void invalidateCaches() {
    PcJarCacheHelper.invalidateAll();
    PcUnidbgSpiderRunner.invalidateCache();
    PcTvboxCredentialSync.invalidateCache();
  }

  static List<String> _candidateRuntimeRoots(String persistentRoot) {
    final envDir = (Platform.environment['DEEPCLOUD_TVBOX_RUNTIME_DIR'] ?? '').trim();
    return [if (envDir.isNotEmpty) envDir, p.join(persistentRoot, 'tvbox_runtime')];
  }

  static Future<String?> findManagedJavaExe() => PcJarCacheHelper.cachedJava(() async {
        final exe = Platform.isWindows ? 'java.exe' : 'java';
        final root = EngineFileSystemBridge.persistentRootDirectory ?? (await _cacheRoot()).parent.path;
        for (final rt in _candidateRuntimeRoots(root)) {
          for (final cand in [p.join(rt, 'tvbox-jvm', 'bin', exe), p.join(rt, 'tvbox-jvm-${Platform.operatingSystem}-x64', 'bin', exe), p.join(rt, '..', 'runtimes', 'java', 'bin', exe)]) {
            if (await File(cand).exists()) return cand;
          }
        }
        return PcUnidbgSpiderRunner.findExecutable(exe, envVar: 'JAVA_HOME');
      });

  static Future<String?> findManagedDepsJar() => PcJarCacheHelper.cachedDeps(() async {
        final root = EngineFileSystemBridge.persistentRootDirectory ?? (await _cacheRoot()).parent.path;
        for (final rt in _candidateRuntimeRoots(root)) {
          for (final c in [p.join(rt, 'tvbox-runtime-deps-jvm.jar'), p.join(rt, 'tvbox-jar-shims', 'tvbox-runtime-deps-jvm.jar'), p.join(rt, '..', 'runtimes', 'java', 'tvbox-runtime-deps-jvm.jar')]) {
            if (await File(c).exists() && await File(c).length() > 0) return c;
          }
        }
        return null;
      });

  static Future<String?> findManagedShimsJar() => PcJarCacheHelper.cachedShims(() async {
        final root = EngineFileSystemBridge.persistentRootDirectory ?? (await _cacheRoot()).parent.path;
        final cands = [p.join(Directory.current.path, 'packages', 'tvbox-jar-shim', 'dist', 'tvbox-jar-shims.jar'), for (final rt in _candidateRuntimeRoots(root)) ...[p.join(rt, 'tvbox-jar-shims', 'tvbox-jar-shims.jar'), p.join(rt, '..', 'runtimes', 'java', 'tvbox-jar-shims.jar')]];
        for (final c in cands) { if (await File(c).exists() && await File(c).length() > 0) return c; }
        return null;
      });

  static Future<String?> findManagedDex2Jar() => PcJarCacheHelper.cachedDex2Jar(() async {
        final fallback = (await _cacheRoot()).parent.path;
        return PcUnidbgSpiderRunner.findManagedDex2Jar(fallbackRoot: fallback);
      });

  static Future<Map<String, dynamic>> checkSupport() async {
    if (!isDesktopSupported) return {'supported': false, 'reason': 'not_desktop'};
    final javaExe = await findManagedJavaExe();
    final shimsJar = await findManagedShimsJar();
    final dex2jar = await findManagedDex2Jar();
    return {
      'supported': javaExe != null && (shimsJar != null || await PcUnidbgSpiderRunner.findExecutable(Platform.isWindows ? 'javac.exe' : 'javac', envVar: 'JAVA_HOME') != null),
      'platform': Platform.operatingSystem,
      'javaPath': javaExe ?? '',
      'shimsJar': shimsJar ?? '',
      'dex2jarPath': dex2jar ?? '',
      'managedNoJavac': javaExe != null && shimsJar != null,
      'proxyPort': _activeProxyPort,
    };
  }

  static Future<Map<String, dynamic>> probeDeps(Dio dio, {List<String> depJars = const [], bool download = false}) async {
    if (!isDesktopSupported) return {'ok': false, 'items': const []};
    final cacheDir = await _cacheRoot();
    final items = <Map<String, dynamic>>[];
    for (final dep in depJars) {
      final loc = dep.split(RegExp(r';md5;', caseSensitive: false)).first.trim();
      if (loc.isEmpty) continue;
      try {
        File? file;
        if (!loc.startsWith('http://') && !loc.startsWith('https://')) {
          final local = File(loc);
          if (await local.exists()) file = local;
        } else {
          final hash = sha256.convert(utf8.encode(loc)).toString();
          final cached = File(p.join(cacheDir.path, 'jars', '$hash.jar'));
          if (await cached.exists() && await cached.length() > 0) {
            file = cached;
          } else if (download) {
            file = await _ensureJarCached(dio, dep, cacheDir);
          }
        }
        items.add({'url': dep, 'ready': file != null && await file.exists() && await file.length() > 0, 'size': file != null && await file.exists() ? await file.length() : 0, 'path': file?.path ?? ''});
      } catch (e) {
        items.add({'url': dep, 'ready': false, 'error': '$e'});
      }
    }
    return {'ok': true, 'items': items};
  }

  static Future<void> warmup(
    Dio dio, {
    required String jarPathOrUrl,
    List<String> depJars = const [],
    String className = '',
    List<String> classCandidates = const [],
    String ext = '',
  }) async {
    if (!isDesktopSupported || _warming || jarPathOrUrl.trim().isEmpty) return;
    _warming = true;
    try {
      final javaExe = await findManagedJavaExe();
      final shimClasspath = javaExe != null ? await _ensureShimClasspath(await _cacheRoot()) : null;
      if (javaExe == null || shimClasspath == null) return;
      final cacheDir = await _cacheRoot();
      final rawJar = await _ensureJarCached(dio, jarPathOrUrl, cacheDir);
      final meta = await PcJarCacheHelper.inspectJar(rawJar);
      final jvmJar = await _ensureJvmJar(rawJar, cacheDir, javaExe: javaExe, meta: meta);
      if (jvmJar == null || meta.nativeHint != null || PcJarCacheHelper.requiresUnidbg(meta.digest)) return;
      final ctxDir = Directory(p.join(cacheDir.path, 'pc_ctx'))..createSync(recursive: true);
      await _ensureProcess(javaExe, shimClasspath, ctxDir.path);
      if (!(await _ensureCapabilities()).contains('warm')) return;
      await _sendRpc({'op': 'warm', 'jarPath': jvmJar.path, 'depJars': depJars, 'className': className, 'classCandidates': classCandidates, 'ext': ext});
    } catch (_) {} finally {
      _warming = false;
    }
  }

  static Future<dynamic> invoke(
    Dio dio, {
    required String jarPathOrUrl,
    List<String> depJars = const [],
    required String className,
    List<String> classCandidates = const [],
    required String method,
    String ext = '',
    List<dynamic> args = const [],
    Map<String, String> driveCredentials = const {},
    bool resetInstance = false,
    bool forceRetry = false,
    CancelToken? cancelToken,
    void Function(String stage)? onStage,
  }) async {
    final swTotal = Stopwatch()..start();
    if (!isDesktopSupported) return {'supported': false, 'reason': '当前平台不支持 PC JVM Jar 运行时'};
    if (jarPathOrUrl.trim().isEmpty) return {'supported': false, 'reason': '未配置 Spider Jar 地址'};
    if (cancelToken?.isCancelled == true) return {'ok': false, 'cancelled': true, 'error': '请求已取消'};

    final neg = PcJarCacheHelper.getNegativeCache(jarPathOrUrl, forceRetry: forceRetry);
    if (neg != null) {
      PcJarCacheHelper.logPerf(stage: method, runtime: 'neg', cacheHit: false, negCacheHit: true, totalMs: swTotal.elapsedMilliseconds);
      return {'ok': false, 'error': neg, 'negCacheHit': true};
    }

    final javaExe = await findManagedJavaExe();
    if (javaExe == null) return {'supported': false, 'reason': '未检测到受管 JRE 或本机 Java，请在「运行环境检测」安装外置依赖包或导入离线包'};

    final cacheDir = await _cacheRoot();
    final credSync = await PcTvboxCredentialSync.sync(cacheDir: cacheDir, credentials: driveCredentials);
    final needReset = resetInstance || credSync.changed;

    final dlSw = Stopwatch()..start();
    onStage?.call('downloading');
    final depPaths = <String>[];
    final managedDeps = await findManagedDepsJar();
    if (managedDeps != null) depPaths.add(managedDeps);
    final rawJarFuture = _ensureJarCached(dio, jarPathOrUrl, cacheDir, cancelToken: cancelToken, forceRetry: forceRetry);
    final extraDepFutures = depJars
        .where((d) => !(managedDeps != null && d.contains('tvbox-runtime-deps-android.jar')))
        .map((d) => _ensureJarCached(dio, d, cacheDir, cancelToken: cancelToken, forceRetry: forceRetry).catchError((_) => File('')))
        .toList();
    final File rawJar;
    try {
      rawJar = await rawJarFuture;
    } catch (e) {
      final msg = '$e';
      if (!msg.contains('未找到本地 Spider Jar 文件')) {
        PcJarCacheHelper.putNegativeCache(jarPathOrUrl, msg);
      }
      rethrow;
    }
    final extraDeps = await Future.wait(extraDepFutures);
    final downloadMs = dlSw.elapsedMilliseconds;
    if (cancelToken?.isCancelled == true) return {'ok': false, 'cancelled': true, 'error': '请求已取消'};

    final cvSw = Stopwatch()..start();
    final meta = await PcJarCacheHelper.inspectJar(rawJar);
    for (final dRaw in extraDeps) {
      if (dRaw.path.isEmpty) continue;
      final dJvm = await _ensureJvmJar(dRaw, cacheDir, javaExe: javaExe, onStage: onStage);
      if (dJvm != null) depPaths.add(dJvm.path);
    }
    final jvmJar = await _ensureJvmJar(rawJar, cacheDir, javaExe: javaExe, meta: meta, forceRetry: forceRetry, onStage: onStage);
    final convertMs = cvSw.elapsedMilliseconds;
    if (jvmJar == null) {
      return {'supported': false, 'reason': '该 Spider 为 Android DEX 格式，请安装 dex2jar 并配置 TVBOX_DEX2JAR_PATH 或改用局域网 RemoteSpider'};
    }

    final root = EngineFileSystemBridge.persistentRootDirectory ?? cacheDir.parent.path;
    final unidbgPaths = await PcUnidbgSpiderRunner.resolveUnidbgPaths(persistentRoot: root, findDex2Jar: findManagedDex2Jar, findDepsJar: findManagedDepsJar);
    PcJarCacheHelper.appendOptionalJvmSupportJars(depPaths, root);
    final shouldUseUnidbg = unidbgPaths != null && (meta.nativeHint != null || PcJarCacheHelper.requiresUnidbg(meta.digest));

    if (shouldUseUnidbg) {
      onStage?.call('emulating_unidbg');
      final invSw = Stopwatch()..start();
      final res = await _invokeUnidbg(javaExe, unidbgPaths, jvmJar.path, depPaths, className, classCandidates, method, ext, args, cacheDir, needReset, cancelToken);
      PcJarCacheHelper.logPerf(stage: method, runtime: 'unidbg', cacheHit: convertMs < 20, downloadMs: downloadMs, convertMs: convertMs, invokeMs: invSw.elapsedMilliseconds, totalMs: swTotal.elapsedMilliseconds);
      return {...res, 'hint': '当前源含原生加密壳，本地模拟较慢，可配对局域网 Android 节点协同加速'};
    }

    if (meta.nativeHint != null) {
      return {
        'ok': false,
        'supported': false,
        'requiresAndroidNative': true,
        'error': '该 Spider JAR 内含 Android 原生加密壳（${meta.nativeHint}），请前往「运行环境检测」安装全套 unidbg 依赖包或连接局域网 Android 节点协同执行',
      };
    }

    final shimClasspath = await _ensureShimClasspath(cacheDir);
    if (shimClasspath == null) return {'supported': false, 'reason': '未找到预编译 tvbox-jar-shims.jar 且本机无 javac，请先在环境面板安装外置依赖包'};

    onStage?.call('starting_jvm');
    final invSw = Stopwatch()..start();
    final ctxDir = Directory(p.join(cacheDir.path, 'pc_ctx'))..createSync(recursive: true);
    await _ensureProcess(javaExe, shimClasspath, ctxDir.path);
    final caps = await _ensureCapabilities();
    if (credSync.changed) {
      try { await _sendRpc({'op': 'reloadPrefs'}, timeout: const Duration(seconds: 5)); } catch (_) {}
    }
    final resp = await _sendRpc({
      'op': 'invoke', 'jarPath': jvmJar.path, 'depJars': depPaths, 'className': className, 'classCandidates': classCandidates,
      'method': method, 'ext': ext, 'args': args,
      if (needReset && caps.contains('resetScope')) 'resetScope': jvmJar.path,
      if (needReset && !caps.contains('resetScope')) 'resetInstance': true,
    });
    if (cancelToken?.isCancelled == true) return {'ok': false, 'cancelled': true, 'error': '请求已取消'};

    if (resp['ok'] == true) {
      final rawData = resp['data'];
      if (rawData is Map && rawData.containsKey('result')) {
        final pPort = int.tryParse('${rawData['proxyPort'] ?? 0}') ?? 0;
        if (pPort > 0) _activeProxyPort = pPort;
        if (method == 'playerContent' || method == 'play') _pinnedUntil = DateTime.now().add(const Duration(minutes: 5));
        PcJarCacheHelper.logPerf(stage: method, runtime: 'lite', cacheHit: convertMs < 20, downloadMs: downloadMs, convertMs: convertMs, invokeMs: invSw.elapsedMilliseconds, totalMs: swTotal.elapsedMilliseconds);
        return {'ok': true, 'data': rawData['result'], 'proxyPort': _activeProxyPort, 'runtime': 'lite'};
      }
      PcJarCacheHelper.logPerf(stage: method, runtime: 'lite', cacheHit: convertMs < 20, downloadMs: downloadMs, convertMs: convertMs, invokeMs: invSw.elapsedMilliseconds, totalMs: swTotal.elapsedMilliseconds);
      return {'ok': true, 'data': rawData, 'proxyPort': _activeProxyPort, 'runtime': 'lite'};
    }

    final errMsg = '${resp['error'] ?? 'JVM 执行失败'}';
    final isAndroidNativeErr = errMsg.contains('UnsatisfiedLinkError') || errMsg.contains('BaseSpiderGuard') || errMsg.contains('DexNative') || errMsg.contains('wexguard') || errMsg.contains('oOoOoOo');
    if (isAndroidNativeErr && unidbgPaths != null) {
      PcJarCacheHelper.markRequiresUnidbg(meta.digest);
      onStage?.call('emulating_unidbg');
      final fb = await _invokeUnidbg(javaExe, unidbgPaths, jvmJar.path, depPaths, className, classCandidates, method, ext, args, cacheDir, needReset, cancelToken);
      return {...fb, 'runtime': 'unidbg_fallback', 'hint': '当前源含原生加密壳，本地模拟较慢，可配对局域网 Android 节点协同加速'};
    }
    return {
      'ok': false,
      if (isAndroidNativeErr) 'supported': false,
      if (isAndroidNativeErr) 'requiresAndroidNative': true,
      'error': isAndroidNativeErr ? '该 Spider JAR 依赖 Android 原生 .so/加固壳（$errMsg），请连接局域网 Android 节点协同执行' : errMsg,
    };
  }

  static Future<Map<String, dynamic>> _invokeUnidbg(
    String javaExe, UnidbgRuntimePaths paths, String jvmJarPath, List<String> depPaths,
    String className, List<String> classCandidates, String method, String ext, List<dynamic> args,
    Directory cacheDir, bool resetInstance, CancelToken? cancelToken,
  ) =>
      PcUnidbgSpiderRunner.invoke(
        javaExe: javaExe, paths: paths, jvmJarPath: jvmJarPath, depJars: depPaths,
        className: className, classCandidates: classCandidates, method: method, ext: ext,
        args: args, cacheDir: cacheDir, resetInstance: resetInstance, cancelToken: cancelToken,
        onProxyPort: (port) {
          _activeProxyPort = port;
          if (method == 'playerContent' || method == 'play') _pinnedUntil = DateTime.now().add(const Duration(minutes: 5));
        },
      );

  @visibleForTesting
  static Future<File> ensureJarCachedForTest(Dio dio, String rawJar, Directory cacheRoot) => _ensureJarCached(dio, rawJar, cacheRoot);

  static Future<File> _ensureJarCached(Dio dio, String rawJar, Directory cacheRoot, {CancelToken? cancelToken, bool forceRetry = false}) async {
    final parts = rawJar.split(RegExp(r';md5;', caseSensitive: false));
    final location = parts.first.trim();
    final expectedMd5 = parts.length > 1 ? parts[1].trim().toLowerCase() : '';
    if (!location.startsWith('http://') && !location.startsWith('https://')) {
      final localFile = File(location);
      if (!await localFile.exists()) {
        throw StateError('未找到本地 Spider Jar 文件 ($location)：请确认订阅同级目录存在该 Jar 文件');
      }
      return localFile;
    }
    return PcJarCacheHelper.singleFlightDownload(location, () async {
      final jarsDir = Directory(p.join(cacheRoot.path, 'jars'))..createSync(recursive: true);
      final hash = sha256.convert(utf8.encode(location)).toString();
      final file = File(p.join(jarsDir.path, '$hash.jar'));
      if (await file.exists() && await file.length() > 0 && !forceRetry) {
        if (expectedMd5.isEmpty || md5.convert(await file.readAsBytes()).toString() == expectedMd5) return file;
      }
      List<int>? bytes;
      Object? lastErr;
      for (final cand in _expandJarUrls(location)) {
        try {
          final resp = await dio.get<List<int>>(cand, cancelToken: cancelToken, options: Options(responseType: ResponseType.bytes, headers: const {'User-Agent': 'okhttp/4.12.0'}));
          if (resp.data != null && resp.data!.isNotEmpty) { bytes = resp.data; break; }
        } catch (e) {
          if (cancelToken?.isCancelled == true) rethrow;
          lastErr = e;
        }
      }
      if (bytes == null) throw lastErr ?? StateError('无法下载 Jar: $location');
      if (expectedMd5.isNotEmpty && md5.convert(bytes).toString() != expectedMd5) throw StateError('Spider jar MD5 校验失败');
      await file.writeAsBytes(bytes, flush: true);
      return file;
    });
  }

  static List<String> _expandJarUrls(String location) {
    final m = RegExp(r'^https?://raw\.githubusercontent\.com/([^/]+)/([^/]+)/([^/]+)/(.+)$').firstMatch(location);
    if (m == null) return [location];
    final raw = 'https://raw.githubusercontent.com/${m.group(1)}/${m.group(2)}/${m.group(3)}/${m.group(4)}';
    return ['https://gh-proxy.com/$raw', 'https://fastly.jsdelivr.net/gh/${m.group(1)}/${m.group(2)}@${m.group(3)}/${m.group(4)}', raw, 'https://ghfast.top/$raw'];
  }

  static Future<String> resolveJvmReadableJar(String inputPath) async {
    final trimmed = inputPath.trim();
    if (trimmed.isEmpty) return trimmed;
    final rawFile = File(trimmed);
    if (!await rawFile.exists()) return trimmed;
    final cacheRoot = await _cacheRoot();
    return (await _ensureJvmJar(rawFile, cacheRoot))?.path ?? trimmed;
  }

  static Future<String?> detectAndroidNativeShellFile(File rawJar) => PcUnidbgSpiderRunner.detectAndroidNativeShellFile(rawJar);

  static Future<File?> _ensureJvmJar(File rawJar, Directory cacheRoot, {String? javaExe, JarInspectionMeta? meta, bool forceRetry = false, void Function(String stage)? onStage}) async {
    final info = meta ?? await PcJarCacheHelper.inspectJar(rawJar);
    if (info.hasClass || !info.hasDex) return rawJar;
    final outJar = File(p.join(cacheRoot.path, 'jvm_v2_${info.digest}.jar'));
    if (await outJar.exists() && await outJar.length() > 0) return outJar;
    if (PcJarCacheHelper.getNegativeCache('d2j:${info.digest}', forceRetry: forceRetry) != null) return null;
    return PcJarCacheHelper.singleFlightConvert(outJar.path, () async {
      final d2j = await findManagedDex2Jar();
      if (d2j == null) return null;
      final partJar = File('${outJar.path}.part.jar');
      onStage?.call('converting_dex');
      try {
        if (await partJar.exists()) await partJar.delete();
        final cmd = PcJarCacheHelper.buildDex2JarCommand(javaExe: javaExe ?? await findManagedJavaExe(), d2jBin: d2j, rawJarPath: rawJar.path, outPartPath: partJar.path, rawByteLength: await rawJar.length());
        final res = await Process.run(cmd.exe, cmd.args, runInShell: cmd.runInShell);
        if (res.exitCode == 0 && await partJar.exists() && await partJar.length() > 0) {
          await PcUnidbgSpiderRunner.mergeRawAssetsIntoJar(rawJar, partJar);
          await partJar.rename(outJar.path);
          PcJarCacheHelper.clearNegativeCache('d2j:${info.digest}');
          return outJar;
        }
        PcJarCacheHelper.putNegativeCache('d2j:${info.digest}', 'dex2jar 退出码 ${res.exitCode}');
        return null;
      } catch (e) {
        PcJarCacheHelper.putNegativeCache('d2j:${info.digest}', '$e');
        return null;
      } finally {
        if (await partJar.exists()) await partJar.delete().catchError((_) => partJar);
      }
    });
  }

  static Future<String?> _ensureShimClasspath(Directory cacheRoot) async {
    final precompiled = await findManagedShimsJar();
    if (precompiled != null) return precompiled;
    final outDir = Directory(p.join(cacheRoot.path, 'shim_classes'));
    final runnerClass = File(p.join(outDir.path, 'com', 'deepcloud', 'tvbox', 'PcSpiderRunner.class'));
    if (await runnerClass.exists()) return outDir.path;
    final javac = await PcUnidbgSpiderRunner.findExecutable(Platform.isWindows ? 'javac.exe' : 'javac', envVar: 'JAVA_HOME');
    final srcRoot = PcUnidbgSpiderRunner.locateShimSrcDir();
    if (javac == null || srcRoot == null) return null;
    await outDir.create(recursive: true);
    final javaFiles = Directory(srcRoot).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.java')).map((f) => f.path).toList();
    if (javaFiles.isEmpty) return null;
    final res = await Process.run(javac, ['-encoding', 'UTF-8', '-d', outDir.path, ...javaFiles]);
    return res.exitCode == 0 ? outDir.path : null;
  }

  static Future<Map<String, dynamic>> runOptionalUnidbg({required String jarPath, String targetSo = '', Duration timeout = const Duration(seconds: 35)}) async {
    final root = EngineFileSystemBridge.persistentRootDirectory ?? (await _cacheRoot()).parent.path;
    return PcUnidbgSpiderRunner.runOptionalUnidbg(isDesktopSupported: isDesktopSupported, findJavaExe: findManagedJavaExe, rootPath: root, jarPath: jarPath, targetSo: targetSo, timeout: timeout);
  }

  static Future<Map<String, dynamic>> _sendRpc(Map<String, dynamic> payload, {Duration timeout = const Duration(seconds: 25)}) async {
    final id = 'rpc_${++_seq}';
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;
    _proc!.stdin.writeln(jsonEncode({'id': id, ...payload}));
    await _proc!.stdin.flush();
    return completer.future.timeout(timeout, onTimeout: () {
      _pending.remove(id);
      return {'ok': false, 'error': 'JVM Spider 执行超时'};
    });
  }

  static Future<Set<String>> _ensureCapabilities() async {
    if (_capabilities != null) return _capabilities!;
    try {
      final resp = await _sendRpc({'op': 'ping'}, timeout: const Duration(seconds: 8));
      final data = resp['data'];
      if (resp['ok'] == true && data is Map) {
        final pPort = int.tryParse('${data['proxyPort'] ?? 0}') ?? 0;
        if (pPort > 0) _activeProxyPort = pPort;
        final caps = data['capabilities'];
        _capabilities = caps is List ? caps.map((e) => '$e').toSet() : <String>{};
        return _capabilities!;
      }
    } catch (_) {}
    _capabilities = <String>{};
    return _capabilities!;
  }

  static Future<void> _ensureProcess(String javaExe, String shimDir, String ctxDir) async {
    if (_proc != null && _activeCtxDir == ctxDir) return;
    if (_proc != null) await dispose();
    _activeCtxDir = ctxDir;
    _capabilities = null;
    final proc = await Process.start(javaExe, [
      '-XX:TieredStopAtLevel=1', '-XX:+UnlockDiagnosticVMOptions', '-XX:-BytecodeVerificationRemote', '-XX:-BytecodeVerificationLocal',
      '-Dfile.encoding=UTF-8', '-Dstdout.encoding=UTF-8', '-Dstderr.encoding=UTF-8', '-Dsun.stdout.encoding=UTF-8', '-Dsun.stderr.encoding=UTF-8',
      '-Ddeepcloud.tvbox.ctxDir=$ctxDir', '-Dtvbox.spiderCacheDir=$ctxDir', '-cp', shimDir, 'com.deepcloud.tvbox.PcSpiderRunner',
    ]);
    _proc = proc;
    _stderrSub = proc.stderr.listen((_) {}, onError: (_) {});
    _stdoutSub = proc.stdout.transform(const Utf8Decoder(allowMalformed: true)).transform(const LineSplitter()).listen((line) {
      if (line.trim().isEmpty) return;
      try {
        final msg = jsonDecode(line) as Map<String, dynamic>;
        _pending.remove('${msg['id'] ?? ''}')?.complete(msg);
      } catch (_) {}
    }, onError: (_) {});
    proc.exitCode.then((_) {
      _proc = null;
      _capabilities = null;
      _stdoutSub?.cancel();
      _stderrSub?.cancel();
      for (final c in _pending.values) {
        if (!c.isCompleted) c.complete({'ok': false, 'error': 'JVM 进程已退出'});
      }
      _pending.clear();
    });
  }

  static Future<Directory> _cacheRoot() async {
    try {
      final base = await AppDirectoryResolver.resolveSupportDirectory();
      return Directory(p.join(base.path, 'tvbox_pc_jar'))..createSync(recursive: true);
    } catch (_) {
      return Directory(p.join(Directory.systemTemp.path, 'deepcloud_tvbox_pc_jar'))..createSync(recursive: true);
    }
  }

  static Future<void> dispose() async {
    await PcUnidbgSpiderRunner.dispose();
    try { _proc?.stdin.writeln('{"id":"shutdown","op":"shutdown"}'); await _proc?.stdin.flush(); } catch (_) {}
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    _proc?.kill();
    _proc = null;
    _capabilities = null;
    _activeProxyPort = 0;
  }
}
