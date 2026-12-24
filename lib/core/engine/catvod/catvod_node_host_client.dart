import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import '../../config/app_directory_resolver.dart';
import '../bridge/engine_filesystem_bridge.dart';
import '../../workbench/code_environment_config.dart';
import 'catvod_android_node_bridge.dart';
import 'catvod_credential_sync_helper.dart';
import 'catvod_host_source.dart';
import 'catvod_ios_jsc_runner.dart';

part 'catvod_node_host_rpc_part.dart';

class CatVodHostEvent {
  final String sourceId;
  final String action;
  final Map<String, dynamic> payload;

  const CatVodHostEvent({
    required this.sourceId,
    required this.action,
    required this.payload,
  });
}

/// 桌面端 CatVod / 猫源 Node Worker 宿主客户端
///
/// 负责懒启动隔离的 `node catvod_host.js` 子进程，按目录加载标准 `index.js` 猫源，
/// 并将 `categories`/`list`/`search`/`detail`/`play` 映射至猫源服务端口的 HTTP 接口。
class CatVodNodeHostClient {
  CatVodNodeHostClient._();
  static final CatVodNodeHostClient instance = CatVodNodeHostClient._();

  Process? _proc;
  HttpServer? _msgServer;
  int? _controlPort;
  int? _msgPort;
  String? _token;
  bool _isAndroidNativeHost = false;
  String? _lastStartError;
  Completer<int?>? _starting;
  final Map<String, int> _loadedPorts = {};
  final Map<String, String> _lastCredDigestByDir = {};
  final StreamController<CatVodHostEvent> _hostEventsCtrl = StreamController<CatVodHostEvent>.broadcast();
  String? debugWorkingDirOverride;
  @visibleForTesting
  bool? debugIsAndroidOverride;
  @visibleForTesting
  bool? debugIsIosOverride;

  static Future<void> Function(CatVodHostEvent event)? hostEventDispatcher;

  Stream<CatVodHostEvent> get hostEvents => _hostEventsCtrl.stream;
  int? get messagePort => _msgPort;

  /// 将跨设备同步过来的旧路径（如 Windows `D:\...\rules\CatVodHub\xxx`）重映射到当前设备沙箱目录
  static String resolveLocalDirPath(String rawDirPath, {String? sandboxRootOverride}) {
    final trimmed = rawDirPath.trim();
    if (trimmed.isEmpty) return trimmed;
    final direct = Directory(trimmed);
    if (direct.existsSync() && File(p.join(direct.path, 'index.js')).existsSync()) {
      return direct.path;
    }
    final normalizedSlash = trimmed.replaceAll('\\', '/');
    const marker = 'CatVodHub/';
    final idx = normalizedSlash.indexOf(marker);
    if (idx >= 0) {
      final rel = normalizedSlash.substring(idx).replaceAll(RegExp(r'/+$'), '');
      if (rel.length > marker.length) {
        if (sandboxRootOverride != null && sandboxRootOverride.isNotEmpty) {
          return p.joinAll([sandboxRootOverride, 'rules', ...rel.split('/')]);
        }
        final localCandidate = EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/$rel');
        if (localCandidate != null) {
          return localCandidate.path;
        }
        final root = EngineFileSystemBridge.persistentRootDirectory;
        if (root != null && root.isNotEmpty) {
          return p.joinAll([root, 'rules', ...rel.split('/')]);
        }
      }
    }
    return trimmed;
  }

  String? workerBaseUrl(String dirPath) {
    final clean = resolveLocalDirPath(dirPath).trim();
    if (clean.isEmpty) return null;
    if (useIosJscHost) return CatVodIosJscRunner.instance.workerBaseUrl(clean);
    final port = _loadedPorts[p.normalize(clean)];
    return (port != null && port > 0) ? 'http://127.0.0.1:$port' : null;
  }

  static String normalizePlayUrl(String rawUrl, {String? workerBaseUrl}) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('/') && workerBaseUrl != null && workerBaseUrl.trim().isNotEmpty) {
      final base = workerBaseUrl.trim().replaceAll(RegExp(r'/+$'), '');
      return '$base$trimmed';
    }
    return trimmed;
  }

  bool get isSupportedPlatform =>
      !kIsWeb &&
      (Platform.isWindows ||
          Platform.isMacOS ||
          Platform.isLinux ||
          Platform.isAndroid ||
          Platform.isIOS ||
          debugIsAndroidOverride == true ||
          debugIsIosOverride == true);

  bool get useIosJscHost =>
      !kIsWeb && (Platform.isIOS || debugIsIosOverride == true);

  bool get _useAndroidNativeHost =>
      !useIosJscHost && !kIsWeb && (Platform.isAndroid || debugIsAndroidOverride == true);

  @visibleForTesting
  Future<void> debugResetForTest() async {
    _isAndroidNativeHost = false;
    _lastStartError = null;
    await dispose();
  }

  void _emitHostEvent(CatVodHostEvent evt) {
    _hostEventsCtrl.add(evt);
    final dispatcher = hostEventDispatcher;
    if (dispatcher != null) unawaited(dispatcher(evt));
  }

  Future<String?> _findNodeBinary() async {
    String customNode = '';
    try { customNode = (await CodeEnvironmentConfig.load()).nodePath.trim(); } catch (_) {}
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final bundled = p.join(exeDir, 'node', Platform.isWindows ? 'node.exe' : 'node');
    for (final bin in [if (customNode.isNotEmpty) customNode, if (File(bundled).existsSync()) bundled, 'node', 'node.exe']) {
      if (p.isAbsolute(bin) && File(bin).existsSync()) return bin;
      try { if ((await Process.run(bin, ['--version'], runInShell: Platform.isWindows)).exitCode == 0) return bin; } catch (_) {}
    }
    return null;
  }

  Future<bool> _waitForHttpPing(int ctrlPort, String tok) async {
    final deadline = DateTime.now().add(const Duration(seconds: 6));
    final client = HttpClient()..connectionTimeout = const Duration(milliseconds: 500);
    try {
      while (DateTime.now().isBefore(deadline)) {
        try {
          final req = await client.getUrl(Uri.parse('http://127.0.0.1:$ctrlPort/ping'));
          req.headers.set('x-token', tok);
          final resp = await req.close();
          await resp.drain<void>();
          if (resp.statusCode == 200) return true;
        } catch (_) {}
        await Future.delayed(const Duration(milliseconds: 80));
      }
      return false;
    } finally { client.close(force: true); }
  }

  Future<int?> _ensureStarted({String? workingDirOverride}) async {
    if (!isSupportedPlatform) return null;
    if (_proc != null && _controlPort != null) return _controlPort;
    if (_isAndroidNativeHost && _controlPort != null && _token != null) {
      if (await _waitForHttpPing(_controlPort!, _token!)) return _controlPort;
    }
    if (_starting != null) return _starting!.future;

    final comp = Completer<int?>();
    _starting = comp;
    _lastStartError = null;
    try {
      final isAndroidHost = _useAndroidNativeHost;
      String? nodeBin;
      Map<String, dynamic>? androidProbe;
      if (isAndroidHost) {
        var customNode = '';
        try {
          customNode = (await CodeEnvironmentConfig.load()).nodePath.trim();
        } catch (_) {}
        androidProbe = await CatVodAndroidNodeBridge.probeNode(customPath: customNode);
        if (androidProbe['loadable'] != true) {
          _lastStartError = CatVodAndroidNodeBridge.formatLoadFailure(androidProbe);
          comp.complete(null);
          return null;
        }
        nodeBin = '${androidProbe['path'] ?? ''}'.trim();
      } else {
        nodeBin = await _findNodeBinary();
        if (nodeBin == null) {
          _lastStartError = '未检测到 Node.js 环境（运行 CatVod 猫源需 Node 18+）';
          comp.complete(null);
          return null;
        }
      }

      String baseDir;
      if (workingDirOverride?.trim().isNotEmpty == true) {
        baseDir = workingDirOverride!.trim();
      } else if (debugWorkingDirOverride?.trim().isNotEmpty == true) {
        baseDir = debugWorkingDirOverride!.trim();
      } else {
        try { baseDir = (await AppDirectoryResolver.resolveSupportDirectory()).path; } catch (_) { baseDir = Directory.systemTemp.path; }
      }
      final rtDir = Directory(p.join(baseDir, 'catvod_runtime'));
      if (!await rtDir.exists()) await rtDir.create(recursive: true);
      final hostFile = File(p.join(rtDir.path, 'catvod_host.js'));
      await hostFile.writeAsString(CatVodHostSource.source, flush: true);
      try {
        final polywasmFile = File(p.join(rtDir.path, 'polywasm.js'));
        final wasmSrc = await rootBundle.loadString('assets/shims/polywasm/polywasm.js');
        if (wasmSrc.isNotEmpty) await polywasmFile.writeAsString(wasmSrc, flush: true);
      } catch (_) {}

      // 绑定随机空闲环回端口供 catvod_host.js 控制面使用
      final probeSocket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final ctrlPort = probeSocket.port;
      await probeSocket.close();

      final tok = List.generate(24, (_) => Random.secure().nextInt(36).toRadixString(36)).join();
      final msgServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final msgPort = msgServer.port;
      _msgServer = msgServer;
      _msgPort = msgPort;
      msgServer.listen((HttpRequest req) async {
        try {
          if (req.method != 'POST' || req.uri.path != '/msg' || req.headers.value('x-token') != tok) {
            req.response.statusCode = HttpStatus.forbidden;
            await req.response.close();
            return;
          }
          final bodyBytes = await req.fold<List<int>>(<int>[], (acc, chunk) {
            if (acc.length + chunk.length > 1048576) {
              throw const FormatException('payload too large');
            }
            return acc..addAll(chunk);
          });
          final decoded = jsonDecode(utf8.decode(bodyBytes));
          if (decoded is Map) {
            final map = Map<String, dynamic>.from(decoded);
            _emitHostEvent(CatVodHostEvent(sourceId: '${map['id'] ?? ''}', action: '${map['action'] ?? ''}', payload: map));
          }
          req.response.statusCode = HttpStatus.ok;
          req.response.headers.contentType = ContentType.json;
          req.response.write('null');
          await req.response.close();
        } catch (_) {
          try {
            req.response.statusCode = HttpStatus.badRequest;
            await req.response.close();
          } catch (_) {}
        }
      });

      if (isAndroidHost) {
        final started = await CatVodAndroidNodeBridge.startHost(
          customPath: nodeBin,
          args: ['node', hostFile.path, '$ctrlPort', tok, rtDir.path, 'none', '$msgPort'],
        );
        if (started['ok'] != true) {
          _lastStartError = CatVodAndroidNodeBridge.formatLoadFailure(started);
          debugPrint('[CatVodNodeHost] Android startHost failed: $_lastStartError');
          await msgServer.close(force: true);
          _msgServer = null;
          _msgPort = null;
          comp.complete(null);
          return null;
        }
        final ok = await _waitForHttpPing(ctrlPort, tok);
        if (!ok) {
          _lastStartError = 'Android libnode.so 启动控制端口超时 ($ctrlPort)';
          debugPrint('[CatVodNodeHost] $_lastStartError');
          await msgServer.close(force: true);
          _msgServer = null;
          _msgPort = null;
          comp.complete(null);
          return null;
        }
        _isAndroidNativeHost = true;
        _controlPort = ctrlPort;
        _token = tok;
        comp.complete(ctrlPort);
        return ctrlPort;
      }

      final proc = await Process.start(
        nodeBin,
        [hostFile.path, '$ctrlPort', tok, rtDir.path, 'stdin', '$msgPort'],
        workingDirectory: rtDir.path,
        runInShell: !p.isAbsolute(nodeBin) && Platform.isWindows,
      );

      final readyCompleter = Completer<bool>();
      proc.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
        if (line.contains('CATVOD_HOST_READY:$ctrlPort') && !readyCompleter.isCompleted) {
          readyCompleter.complete(true);
        }
      });
      proc.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen((line) {
        debugPrint('[CatVodHost stderr] $line');
      });
      unawaited(proc.exitCode.then((_) => _teardown()));

      final ok = await readyCompleter.future.timeout(const Duration(seconds: 5), onTimeout: () => false);
      if (!ok) {
        proc.kill();
        comp.complete(null);
        return null;
      }
      _proc = proc;
      _controlPort = ctrlPort;
      _token = tok;
      comp.complete(ctrlPort);
      return ctrlPort;
    } catch (e) {
      debugPrint('[CatVodHost] start failed: $e');
      _lastStartError = 'CatVod Node 宿主启动异常: $e';
      await dispose();
      comp.complete(null);
      return null;
    } finally {
      _starting = null;
    }
  }

  /// 加载指定猫源目录并缓存其 HTTP Worker 端口（按目录复用同一 Worker）
  Future<({int? port, String? error})> loadSource(String sourceId, String dirPath, Dio dio) async {
    final resolvedDir = resolveLocalDirPath(dirPath);
    final dirKey = p.normalize(resolvedDir);
    final dir = Directory(resolvedDir);
    if (!await dir.exists() || !await File(p.join(dir.path, 'index.js')).exists()) {
      return (port: null, error: '当前设备缺少猫源源码 (${p.basename(resolvedDir)})，请同步订阅或重新导入');
    }
    if (useIosJscHost) {
      final iosRes = await CatVodIosJscRunner.instance.loadSource(sourceId, dir.path, onHostEvent: _emitHostEvent);
      return (port: iosRes.port, error: iosRes.error);
    }
    var credDigest = '';
    try {
      credDigest = await CatVodCredentialSyncHelper.syncCredentialsToDir(dir.path);
    } catch (_) {}
    final prevDigest = _lastCredDigestByDir[dirKey];
    var cached = _loadedPorts[dirKey];
    if (cached != null && cached > 0 && prevDigest != null && prevDigest != credDigest) {
      await _unloadWorker(dirKey, dio);
      cached = null;
    }
    _lastCredDigestByDir[dirKey] = credDigest;
    if (cached != null && cached > 0) return (port: cached, error: null);
    final ctrlPort = await _ensureStarted();
    if (ctrlPort == null || _token == null) {
      return (port: null, error: _lastStartError ?? '未检测到 Node.js 环境（运行 CatVod 猫源需 Node 18+）');
    }
    try {
      final resp = await dio.post<dynamic>(
        'http://127.0.0.1:$ctrlPort/load',
        data: {'id': dirKey, 'dir': dir.path},
        options: Options(headers: {'x-token': _token!}, sendTimeout: const Duration(seconds: 30), receiveTimeout: const Duration(seconds: 35), validateStatus: (_) => true),
      );
      final map = resp.data is Map ? Map<String, dynamic>.from(resp.data as Map) : (resp.data is String ? jsonDecode(resp.data as String) : {});
      if (resp.statusCode == 200 && map is Map && map['port'] != null) {
        final port = int.tryParse('${map['port']}');
        if (port != null && port > 0) {
          _loadedPorts[dirKey] = port;
          return (port: port, error: null);
        }
      }
      return (port: null, error: '${map is Map ? (map['error'] ?? '加载失败') : '加载失败'}');
    } catch (e) {
      debugPrint('[CatVodNodeHost] loadSource error ($dirPath): $e');
      return (port: null, error: 'CatVod 通信异常: $e');
    }
  }
}
