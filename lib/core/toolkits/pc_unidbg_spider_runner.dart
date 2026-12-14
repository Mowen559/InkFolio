import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import '../engine/bridge/engine_filesystem_bridge.dart';

class UnidbgRuntimePaths {
  final String stubsJar;
  final String bridgeJar;
  final String depsJar;
  final String d2jCp;
  final List<String> unidbgJars;

  const UnidbgRuntimePaths({
    required this.stubsJar,
    required this.bridgeJar,
    required this.depsJar,
    required this.d2jCp,
    required this.unidbgJars,
  });

  String get runtimeClasspath {
    final sep = Platform.isWindows ? ';' : ':';
    return [stubsJar, bridgeJar, if (depsJar.isNotEmpty) depsJar, ...unidbgJars].join(sep);
  }
}

/// 桌面端 Win-box MIT 完整 Android 桩 + unidbg 原生 `.so` 模拟运行器（单槽位守护 + 60s 超时看门狗）
class PcUnidbgSpiderRunner {
  PcUnidbgSpiderRunner._();

  static Process? _proc;
  static StreamSubscription<String>? _stdoutSub;
  static StreamSubscription<List<int>>? _stderrSub;
  static String _activeLoadCp = '';
  static final Map<String, Completer<Map<String, dynamic>>> _pending = {};
  static int _seq = 0;
  static Future<void> _serialLock = Future.value();

  static Future<UnidbgRuntimePaths?> resolveUnidbgPaths({
    required String? persistentRoot,
    required Future<String?> Function() findDex2Jar,
    required Future<String?> Function() findDepsJar,
  }) async {
    final root = persistentRoot?.trim() ?? EngineFileSystemBridge.persistentRootDirectory ?? '';
    if (root.isEmpty) return null;
    final packDir = Directory(p.join(root, 'tvbox_runtime', 'tvbox-unidbg-pack'));
    final stubsJar = File(p.join(packDir.path, 'android-stubs.jar'));
    final bridgeJar = File(p.join(packDir.path, 'native-bridge.jar'));
    final depsDir = Directory(p.join(packDir.path, 'deps'));
    if (!await stubsJar.exists() || !await bridgeJar.exists() || !await depsDir.exists()) {
      return null;
    }
    final unidbgJars = depsDir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.jar'))
        .map((f) => f.path)
        .toList()
      ..sort();
    if (!unidbgJars.any((j) => p.basename(j).contains('unidbg-android'))) return null;

    final d2jBin = (await findDex2Jar()) ?? '';
    var d2jCp = '';
    if (d2jBin.isNotEmpty) {
      final libDir = Directory(p.join(p.dirname(d2jBin), 'lib'));
      if (await libDir.exists()) {
        final sep = Platform.isWindows ? ';' : ':';
        d2jCp = libDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.toLowerCase().endsWith('.jar'))
            .map((f) => f.path)
            .join(sep);
      }
    }
    final depsJar = (await findDepsJar()) ?? '';
    return UnidbgRuntimePaths(
      stubsJar: stubsJar.path,
      bridgeJar: bridgeJar.path,
      depsJar: depsJar,
      d2jCp: d2jCp,
      unidbgJars: unidbgJars,
    );
  }

  /// d2j-dex2jar 仅保留 classes.dex 产物，会丢弃原 JAR 中的 assets/.so/.guard，需在重命名落盘前回写
  static Future<void> mergeRawAssetsIntoJar(File rawJar, File partJar) async {
    final rawPath = rawJar.path;
    final partPath = partJar.path;
    await Isolate.run(() {
      final partBytes = File(partPath).readAsBytesSync();
      final rawBytes = File(rawPath).readAsBytesSync();
      final partArch = ZipDecoder().decodeBytes(partBytes);
      final rawArch = ZipDecoder().decodeBytes(rawBytes);
      final existing = <String>{};
      final merged = Archive();
      for (final f in partArch.files) {
        if (!f.isFile) continue;
        final name = f.name.replaceAll('\\', '/');
        existing.add(name);
        final data = f.content as List<int>;
        merged.addFile(ArchiveFile(name, data.length, data));
      }
      var added = 0;
      for (final f in rawArch.files) {
        if (!f.isFile) continue;
        final name = f.name.replaceAll('\\', '/');
        if (existing.contains(name)) continue;
        if (name.endsWith('.dex') || name.startsWith('META-INF/')) continue;
        final data = f.content as List<int>;
        merged.addFile(ArchiveFile(name, data.length, data));
        added++;
      }
      if (added > 0) {
        final outBytes = ZipEncoder().encode(merged);
        if (outBytes != null && outBytes.isNotEmpty) {
          File(partPath).writeAsBytesSync(outBytes, flush: true);
        }
      }
    });
  }

  static Future<String> pickMatchingClass(String jarPath, String primary, List<String> candidates) async {
    final all = <String>[
      if (primary.trim().isNotEmpty) primary.trim(),
      ...candidates.map((e) => e.trim()).where((e) => e.isNotEmpty),
    ];
    if (all.isEmpty) return primary;
    try {
      final bytes = await File(jarPath).readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes);
      final classSet = archive.files.map((f) => f.name.replaceAll('\\', '/')).toSet();
      for (final cand in all) {
        final entry = '${cand.replaceAll('.', '/')}.class';
        if (classSet.contains(entry)) return cand;
      }
    } catch (_) {}
    return all.first;
  }

  static Future<Map<String, dynamic>> invoke({
    required String javaExe,
    required UnidbgRuntimePaths paths,
    required String jvmJarPath,
    List<String> depJars = const [],
    required String className,
    List<String> classCandidates = const [],
    required String method,
    required String ext,
    List<dynamic> args = const [],
    required Directory cacheDir,
    bool resetInstance = false,
    void Function(int port)? onProxyPort,
  }) {
    final next = _serialLock.catchError((_) {}).then((_) => _invokeSerial(
          javaExe: javaExe,
          paths: paths,
          jvmJarPath: jvmJarPath,
          depJars: depJars,
          className: className,
          classCandidates: classCandidates,
          method: method,
          ext: ext,
          args: args,
          cacheDir: cacheDir,
          resetInstance: resetInstance,
          onProxyPort: onProxyPort,
        ));
    _serialLock = next.then((_) {}, onError: (_) {});
    return next;
  }

  static Future<Map<String, dynamic>> _invokeSerial({
    required String javaExe,
    required UnidbgRuntimePaths paths,
    required String jvmJarPath,
    required List<String> depJars,
    required String className,
    required List<String> classCandidates,
    required String method,
    required String ext,
    required List<dynamic> args,
    required Directory cacheDir,
    required bool resetInstance,
    void Function(int port)? onProxyPort,
  }) async {
    final sep = Platform.isWindows ? ';' : ':';
    final loadCp = [...depJars, jvmJarPath].where((e) => e.trim().isNotEmpty).join(sep);
    if (resetInstance && _proc != null) {
      await dispose();
    }
    await _ensureProcess(javaExe: javaExe, paths: paths, loadCp: loadCp, cacheDir: cacheDir);
    final resolvedClass = await pickMatchingClass(jvmJarPath, className, classCandidates);
    final mappedArgs = _mapSpiderRunnerArgs(method, ext, args);

    final id = 'u_${++_seq}';
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;

    _proc!.stdin.writeln(jsonEncode({
      'id': id,
      'className': resolvedClass,
      'method': method,
      'args': mappedArgs,
    }));
    await _proc!.stdin.flush();

    final resp = await completer.future.timeout(
      const Duration(seconds: 60),
      onTimeout: () {
        _pending.remove(id);
        dispose();
        return {'ok': false, 'error': 'unidbg 原生蜘蛛执行超时 (60s)'};
      },
    );

    final pp = int.tryParse('${resp['pp'] ?? 0}') ?? 0;
    if (pp > 0) onProxyPort?.call(pp);

    if (resp['ok'] == true) {
      return {'ok': true, 'data': resp['data'], 'proxyPort': pp};
    }
    return {'ok': false, 'error': '${resp['data'] ?? resp['error'] ?? 'SpiderRunner 执行失败'}'};
  }

  static List<String> _mapSpiderRunnerArgs(String method, String ext, List<dynamic> args) {
    switch (method) {
      case 'homeContent':
      case 'homeVideoContent':
        return [ext];
      case 'categoryContent':
        final tid = args.isNotEmpty ? '${args[0] ?? ''}' : '';
        final pg = args.length > 1 ? '${args[1] ?? '1'}' : '1';
        var extQuery = '';
        if (args.length > 3 && args[3] is Map) {
          final q = <String, String>{};
          (args[3] as Map).forEach((k, v) => q['$k'] = '$v');
          extQuery = Uri(queryParameters: q).query;
        } else if (args.length > 3 && args[3] != null) {
          extQuery = '${args[3]}';
        }
        return [ext, tid, pg, extQuery];
      case 'detailContent':
        final rawIds = args.isNotEmpty ? args[0] : '';
        final idsCsv = rawIds is List ? rawIds.map((e) => '$e').join(',') : '$rawIds';
        return [ext, idsCsv];
      case 'searchContent':
        final wd = args.isNotEmpty ? '${args[0] ?? ''}' : '';
        final pg = args.length > 2 ? '${args[2] ?? '1'}' : '1';
        return [ext, wd, pg];
      case 'playerContent':
        final flag = args.isNotEmpty ? '${args[0] ?? ''}' : '';
        final id = args.length > 1 ? '${args[1] ?? ''}' : '';
        final vips = args.length > 2 && args[2] is List ? (args[2] as List).map((e) => '$e').join(',') : '';
        return [ext, flag, id, vips];
      case 'liveContent':
        return [ext, args.isNotEmpty ? '${args[0] ?? ''}' : ''];
      case 'proxy':
        final pJson = args.isNotEmpty ? jsonEncode(args[0]) : '{}';
        return [ext, pJson];
      default:
        return [ext, ...args.map((e) => e is Map || e is List ? jsonEncode(e) : '${e ?? ''}')];
    }
  }

  static Future<void> _ensureProcess({
    required String javaExe,
    required UnidbgRuntimePaths paths,
    required String loadCp,
    required Directory cacheDir,
  }) async {
    if (_proc != null && _activeLoadCp == loadCp) return;
    await dispose();

    final workDir = Directory(p.join(cacheDir.path, 'unidbg_work'))..createSync(recursive: true);
    final patchDir = Directory(p.join(cacheDir.path, 'unidbg_patch'))..createSync(recursive: true);
    final d2jCache = Directory(p.join(cacheDir.path, 'unidbg_d2j'))..createSync(recursive: true);
    final ctxDir = Directory(p.join(cacheDir.path, 'unidbg_ctx'))..createSync(recursive: true);

    final jvmArgs = [
      '-Xmx512m',
      '-XX:+UnlockDiagnosticVMOptions',
      '-XX:-BytecodeVerificationLocal',
      '-XX:-BytecodeVerificationRemote',
      '-XX:+UnlockDiagnosticVMOptions',
      '-XX:-BytecodeVerificationRemote',
      '-XX:-BytecodeVerificationLocal',
      '--add-opens=java.base/sun.net.www.protocol.jar=ALL-UNNAMED',
      '--add-opens=java.base/java.io=ALL-UNNAMED',
      '--add-opens=java.base/java.lang=ALL-UNNAMED',
      '-Dfile.encoding=UTF-8',
      '-Dstdout.encoding=UTF-8',
      '-Dstderr.encoding=UTF-8',
      '-Dsun.stdout.encoding=UTF-8',
      '-Dsun.stderr.encoding=UTF-8',
      '-Dtvbox.native.work=${workDir.path}',
      '-Dtvbox.native.patch=${patchDir.path}',
      '-Dtvbox.spiderCacheDir=${ctxDir.path}',
      '-Ddeepcloud.tvbox.ctxDir=${ctxDir.path}',
      '-Dtvbox.d2j.java=$javaExe',
      if (paths.d2jCp.isNotEmpty) '-Dtvbox.d2j.cp=${paths.d2jCp}',
      '-Dtvbox.d2j.cache=${d2jCache.path}',
      '-cp',
      paths.runtimeClasspath,
      'SpiderRunner',
      '--serve',
      loadCp,
    ];

    final proc = await Process.start(javaExe, jvmArgs);
    _proc = proc;
    _activeLoadCp = loadCp;
    _stderrSub = proc.stderr.listen((_) {}, onError: (_) {});
    _stdoutSub = proc.stdout
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter())
        .listen(
      (line) {
        if (line.trim().isEmpty) return;
        try {
          final msg = jsonDecode(line) as Map<String, dynamic>;
          final id = '${msg['id'] ?? ''}';
          _pending.remove(id)?.complete(msg);
        } catch (_) {}
      },
      onError: (_) {},
    );
    proc.exitCode.then((_) {
      if (identical(_proc, proc)) {
        _proc = null;
        _activeLoadCp = '';
      }
      for (final c in _pending.values) {
        if (!c.isCompleted) c.complete({'ok': false, 'error': 'SpiderRunner JVM 进程已退出'});
      }
      _pending.clear();
    });
  }

  static Future<String?> detectAndroidNativeShellFile(File rawJar) async {
    try {
      final bytes = await rawJar.readAsBytes();
      final archive = ZipDecoder().decodeBytes(bytes);
      for (final f in archive.files) {
        final lower = f.name.replaceAll('\\', '/').toLowerCase();
        if (lower.startsWith('assets/') && (lower.endsWith('.guard') || (lower.contains('guard') && lower.endsWith('.so')))) {
          return p.basename(lower);
        }
      }
    } catch (_) {}
    return null;
  }

  static bool _optionalBusy = false;

  static Future<Map<String, dynamic>> runOptionalUnidbg({
    required bool isDesktopSupported,
    required Future<String?> Function() findJavaExe,
    required String rootPath,
    required String jarPath,
    String targetSo = '',
    Duration timeout = const Duration(seconds: 35),
  }) async {
    if (!isDesktopSupported) return {'ok': false, 'reason': '仅桌面端支持可选 unidbg 扩展'};
    final javaExe = await findJavaExe();
    final packDir = p.join(rootPath, 'tvbox_runtime', 'tvbox-unidbg-pack');
    final unidbgJar = File(p.join(packDir, 'native-bridge.jar')).existsSync()
        ? p.join(packDir, 'native-bridge.jar')
        : p.join(packDir, 'unidbg-runner.jar');
    if (javaExe == null || !await File(unidbgJar).exists()) {
      return {'ok': false, 'reason': '未启用可选 P2 unidbg 扩展包，请配对局域网 Android 节点协同'};
    }
    if (_optionalBusy) return {'ok': false, 'reason': 'unidbg 槽位繁忙（单并发保护）'};
    _optionalBusy = true;
    Process? proc;
    try {
      proc = await Process.start(javaExe, ['-Xmx512m', '-jar', unidbgJar, jarPath, targetSo]);
      final stdoutFut = proc.stdout.transform(utf8.decoder).join();
      final exitCode = await proc.exitCode.timeout(timeout);
      final out = await stdoutFut;
      if (exitCode == 0) return {'ok': true, 'output': out.trim()};
      return {'ok': false, 'reason': 'unidbg 解包退出码 $exitCode，建议转用局域网 Android 节点'};
    } on TimeoutException {
      proc?.kill(ProcessSignal.sigkill);
      return {'ok': false, 'reason': 'unidbg 执行超时已强杀熔断，请转用局域网 Android 节点'};
    } finally {
      _optionalBusy = false;
    }
  }

  static Future<String?> findExecutable(String name, {String? envVar}) async {
    if (envVar != null) {
      final home = Platform.environment[envVar]?.trim() ?? '';
      if (home.isNotEmpty) {
        final f = File(p.join(home, 'bin', name));
        if (await f.exists()) return f.path;
      }
    }
    final pathEnv = Platform.environment['PATH'] ?? '';
    for (final dir in pathEnv.split(Platform.isWindows ? ';' : ':')) {
      if (dir.trim().isEmpty) continue;
      final f = File(p.join(dir.trim(), name));
      if (await f.exists()) return f.path;
    }
    return null;
  }

  static String? locateShimSrcDir() {
    var cur = Directory.current;
    for (var i = 0; i < 4; i++) {
      final candidate = Directory(p.join(cur.path, 'packages', 'tvbox-jar-shim', 'src'));
      if (candidate.existsSync()) return candidate.path;
      cur = cur.parent;
    }
    return null;
  }

  static Future<String?> findManagedDex2Jar({String? fallbackRoot}) async {
    final env = Platform.environment['TVBOX_DEX2JAR_PATH']?.trim() ?? '';
    if (env.isNotEmpty && await File(env).exists()) return env;
    final root = EngineFileSystemBridge.persistentRootDirectory ?? fallbackRoot ?? '';
    final managedNames = Platform.isWindows ? ['d2j-dex2jar.bat', 'd2j-dex2jar.cmd'] : ['d2j-dex2jar.sh', 'd2j-dex2jar'];
    if (root.isNotEmpty) {
      for (final n in managedNames) {
        final f = File(p.join(root, 'tvbox_runtime', 'tvbox-jvm', 'dex2jar', n));
        if (await f.exists()) return f.path;
      }
    }
    for (final n in managedNames) {
      final found = await findExecutable(n);
      if (found != null) return found;
    }
    return null;
  }

  static Future<void> dispose() async {
    final old = _proc;
    _proc = null;
    _activeLoadCp = '';
    if (old != null) {
      try {
        old.stdin.writeln('quit');
        await old.stdin.flush();
      } catch (_) {}
      await _stdoutSub?.cancel();
      _stdoutSub = null;
      await _stderrSub?.cancel();
      _stderrSub = null;
      old.kill();
    }
  }
}
