import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import '../config/app_directory_resolver.dart';

/// PC 端纯中立离线 Jar 运行时桥接（探测本机 JVM + 可插拔 dex2jar + 中立 Android Shim，零内置第三方规则）
class PcJarRuntimeBridge {
  PcJarRuntimeBridge._();

  static Process? _proc;
  static StreamSubscription<String>? _stdoutSub;
  static final Map<String, Completer<Map<String, dynamic>>> _pending = {};
  static int _seq = 0;

  static bool get isDesktopSupported =>
      !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  static Future<Map<String, dynamic>> checkSupport() async {
    if (!isDesktopSupported) {
      return {'supported': false, 'reason': 'not_desktop'};
    }
    final javaExe = await _findExecutable(Platform.isWindows ? 'java.exe' : 'java', envVar: 'JAVA_HOME');
    final dex2jar = await _findDex2Jar();
    return {
      'supported': javaExe != null,
      'platform': Platform.operatingSystem,
      'javaPath': javaExe ?? '',
      'dex2jarPath': dex2jar ?? '',
    };
  }

  static Future<Map<String, dynamic>> probeDeps(
    Dio dio, {
    List<String> depJars = const [],
    bool download = false,
  }) async {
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
        items.add({
          'url': dep,
          'ready': file != null && await file.exists() && await file.length() > 0,
          'size': file != null && await file.exists() ? await file.length() : 0,
          'path': file?.path ?? '',
        });
      } catch (e) {
        items.add({'url': dep, 'ready': false, 'error': '$e'});
      }
    }
    return {'ok': true, 'items': items};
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
  }) async {
    if (!isDesktopSupported) {
      return {'supported': false, 'reason': '当前平台不支持 PC JVM Jar 运行时'};
    }
    if (jarPathOrUrl.trim().isEmpty) {
      return {'supported': false, 'reason': '未配置 Spider Jar 地址'};
    }
    final javaExe = await _findExecutable(Platform.isWindows ? 'java.exe' : 'java', envVar: 'JAVA_HOME');
    if (javaExe == null) {
      return {'supported': false, 'reason': '未检测到本机 Java (JDK/JRE)，请安装 Java 11+ 或配置 JAVA_HOME'};
    }

    final cacheDir = await _cacheRoot();
    final depPaths = <String>[];
    for (final dep in depJars) {
      try {
        final dRaw = await _ensureJarCached(dio, dep, cacheDir);
        final dJvm = await _ensureJvmJar(dRaw, cacheDir);
        if (dJvm != null) depPaths.add(dJvm.path);
      } catch (_) {}
    }
    final rawJar = await _ensureJarCached(dio, jarPathOrUrl, cacheDir);
    final jvmJar = await _ensureJvmJar(rawJar, cacheDir);
    if (jvmJar == null) {
      return {
        'supported': false,
        'reason': '该 Spider 为 Android DEX 格式，请安装 dex2jar 并配置 TVBOX_DEX2JAR_PATH 或改用局域网 RemoteSpider',
      };
    }

    final shimDir = await _ensureShimCompiled(cacheDir);
    if (shimDir == null) {
      return {'supported': false, 'reason': 'PC Jar Shim 编译失败或未检测到 javac'};
    }

    await _ensureProcess(javaExe, shimDir);
    final id = 'rpc_${++_seq}';
    final completer = Completer<Map<String, dynamic>>();
    _pending[id] = completer;

    _proc!.stdin.writeln(jsonEncode({
      'id': id,
      'op': 'invoke',
      'jarPath': jvmJar.path,
      'depJars': depPaths,
      'className': className,
      'classCandidates': classCandidates,
      'method': method,
      'ext': ext,
      'args': args,
    }));
    await _proc!.stdin.flush();

    final resp = await completer.future.timeout(
      const Duration(seconds: 25),
      onTimeout: () {
        _pending.remove(id);
        return {'ok': false, 'error': 'JVM Spider 执行超时'};
      },
    );
    if (resp['ok'] == true) return {'ok': true, 'data': resp['data']};
    return {'ok': false, 'error': '${resp['error'] ?? 'JVM 执行失败'}'};
  }

  static Future<File> _ensureJarCached(Dio dio, String rawJar, Directory cacheRoot) async {
    final parts = rawJar.split(RegExp(r';md5;', caseSensitive: false));
    final location = parts.first.trim();
    final expectedMd5 = parts.length > 1 ? parts[1].trim().toLowerCase() : '';
    if (!location.startsWith('http://') && !location.startsWith('https://')) {
      return File(location);
    }
    final jarsDir = Directory(p.join(cacheRoot.path, 'jars'))..createSync(recursive: true);
    final hash = sha256.convert(utf8.encode(location)).toString();
    final file = File(p.join(jarsDir.path, '$hash.jar'));
    if (await file.exists() && await file.length() > 0) {
      if (expectedMd5.isEmpty || md5.convert(await file.readAsBytes()).toString() == expectedMd5) {
        return file;
      }
    }
    List<int>? bytes;
    Object? lastErr;
    for (final cand in _expandJarUrls(location)) {
      try {
        final resp = await dio.get<List<int>>(
          cand,
          options: Options(responseType: ResponseType.bytes, headers: const {'User-Agent': 'okhttp/4.12.0'}),
        );
        if (resp.data != null && resp.data!.isNotEmpty) {
          bytes = resp.data;
          break;
        }
      } catch (e) {
        lastErr = e;
      }
    }
    if (bytes == null) throw lastErr ?? StateError('无法下载 Jar: $location');
    if (expectedMd5.isNotEmpty && md5.convert(bytes).toString() != expectedMd5) {
      throw StateError('Spider jar MD5 校验失败');
    }
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  static List<String> _expandJarUrls(String location) {
    final m = RegExp(r'^https?://raw\.githubusercontent\.com/([^/]+)/([^/]+)/([^/]+)/(.+)$').firstMatch(location);
    if (m == null) return [location];
    final raw = 'https://raw.githubusercontent.com/${m.group(1)}/${m.group(2)}/${m.group(3)}/${m.group(4)}';
    return ['https://ghproxy.net/$raw', 'https://gh-proxy.com/$raw', raw];
  }

  static Future<File?> _ensureJvmJar(File rawJar, Directory cacheRoot) async {
    final bytes = await rawJar.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);
    final hasClass = archive.files.any((f) => f.name.endsWith('.class'));
    final hasDex = archive.files.any((f) => f.name.endsWith('.dex'));
    if (hasClass || !hasDex) return rawJar;

    final outJar = File(p.join(cacheRoot.path, 'jvm_${p.basename(rawJar.path)}'));
    if (await outJar.exists() && await outJar.length() > 0) return outJar;

    final d2j = await _findDex2Jar();
    if (d2j == null) return null;
    final res = await Process.run(
      d2j,
      ['-f', '-o', outJar.path, rawJar.path],
      runInShell: Platform.isWindows,
    );
    if (res.exitCode == 0 && await outJar.exists()) return outJar;
    return null;
  }

  static Future<String?> _ensureShimCompiled(Directory cacheRoot) async {
    final outDir = Directory(p.join(cacheRoot.path, 'shim_classes'));
    final runnerClass = File(p.join(outDir.path, 'com', 'deepcloud', 'tvbox', 'PcSpiderRunner.class'));
    if (await runnerClass.exists()) return outDir.path;

    final javac = await _findExecutable(Platform.isWindows ? 'javac.exe' : 'javac', envVar: 'JAVA_HOME');
    if (javac == null) return null;
    final srcRoot = _locateShimSrcDir() ?? await _materializeBundledShimSrc(cacheRoot);
    if (srcRoot == null) return null;

    await outDir.create(recursive: true);
    final javaFiles = Directory(srcRoot)
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.java'))
        .map((f) => f.path)
        .toList();
    if (javaFiles.isEmpty) return null;

    final res = await Process.run(javac, ['-encoding', 'UTF-8', '-d', outDir.path, ...javaFiles]);
    return res.exitCode == 0 ? outDir.path : null;
  }

  static String? _locateShimSrcDir() {
    var cur = Directory.current;
    for (var i = 0; i < 4; i++) {
      final candidate = Directory(p.join(cur.path, 'packages', 'tvbox-jar-shim', 'src'));
      if (candidate.existsSync()) return candidate.path;
      cur = cur.parent;
    }
    return null;
  }

  static Future<String?> _materializeBundledShimSrc(Directory cacheRoot) async {
    const relPaths = [
      'android/content/Context.java',
      'com/deepcloud/tvbox/PcSpiderRunner.java',
      'com/github/catvod/crawler/Spider.java',
    ];
    final stageDir = Directory(p.join(cacheRoot.path, 'shim_src'));
    try {
      for (final rel in relPaths) {
        final content = await rootBundle.loadString('assets/shims/tvbox-jar-shim/$rel');
        final outFile = File(p.join(stageDir.path, rel));
        await outFile.parent.create(recursive: true);
        await outFile.writeAsString(content);
      }
      return stageDir.path;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _ensureProcess(String javaExe, String shimDir) async {
    if (_proc != null) return;
    final proc = await Process.start(javaExe, ['-cp', shimDir, 'com.deepcloud.tvbox.PcSpiderRunner']);
    _proc = proc;
    _stdoutSub = proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
      if (line.trim().isEmpty) return;
      try {
        final msg = jsonDecode(line) as Map<String, dynamic>;
        final id = '${msg['id'] ?? ''}';
        _pending.remove(id)?.complete(msg);
      } catch (_) {}
    });
    proc.exitCode.then((_) {
      _proc = null;
      _stdoutSub?.cancel();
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

  static Future<String?> _findExecutable(String name, {String? envVar}) async {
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

  static Future<String?> _findDex2Jar() async {
    final env = Platform.environment['TVBOX_DEX2JAR_PATH']?.trim() ?? '';
    if (env.isNotEmpty && await File(env).exists()) return env;
    final names = Platform.isWindows ? ['d2j-dex2jar.bat', 'd2j-dex2jar.cmd'] : ['d2j-dex2jar.sh', 'd2j-dex2jar'];
    for (final n in names) {
      final found = await _findExecutable(n);
      if (found != null) return found;
    }
    return null;
  }

  static Future<void> dispose() async {
    await _stdoutSub?.cancel();
    _proc?.kill();
    _proc = null;
  }
}
