import 'dart:async';
import 'hiker_java_resources.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart' show rootBundle;

/// 桌面端按需懒启动本地 JVM 反射守护进程桥接器（支持发布态资产释放与长连接复用，无 JRE 时静默不可用）
class PcJvmReflectBridge {
  PcJvmReflectBridge._();

  static Process? _proc;
  static int? _port;
  static Socket? _socket;
  static StreamIterator<String>? _lineIterator;
  static bool _unavailable = false;
  static Future<int?>? _starting;
  static Future<void> _rpcQueue = Future<void>.value();

  static bool get isDesktopSupported =>
      Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  static Future<String?> _materializeJavaSource(Directory cacheDir) async {
    final candidates = [
      '${Directory.current.path}${Platform.pathSeparator}packages${Platform.pathSeparator}hiker-shims${Platform.pathSeparator}jvm${Platform.pathSeparator}PcJavaReflectHost.java',
      '${Directory.current.parent.path}${Platform.pathSeparator}packages${Platform.pathSeparator}hiker-shims${Platform.pathSeparator}jvm${Platform.pathSeparator}PcJavaReflectHost.java',
      '${Directory.current.path}${Platform.pathSeparator}assets${Platform.pathSeparator}shims${Platform.pathSeparator}PcJavaReflectHost.java',
    ];
    for (final p in candidates) {
      if (File(p).existsSync()) return p;
    }
    try {
      final content = await rootBundle.loadString('assets/shims/PcJavaReflectHost.java');
      if (content.isNotEmpty) {
        final target = File('${cacheDir.path}${Platform.pathSeparator}PcJavaReflectHost.java');
        if (!target.existsSync() || target.readAsStringSync() != content) {
          target.writeAsStringSync(content);
        }
        return target.path;
      }
    } catch (_) {}
    return null;
  }

  static Future<int?> _ensureStarted() async {
    if (!isDesktopSupported || _unavailable) return null;
    if (_port != null && _proc != null) return _port;
    if (_starting != null) return _starting;

    _starting = () async {
      try {
        final cacheDir = Directory(
          '${Directory.systemTemp.path}${Platform.pathSeparator}deepcloud_jvm_host',
        );
        if (!cacheDir.existsSync()) cacheDir.createSync(recursive: true);
        await HikerJavaResources.materialize(cacheDir);
        final srcPath = await _materializeJavaSource(cacheDir);
        if (srcPath == null) {
          _unavailable = true;
          return null;
        }
        final javaHome = await HikerJavaResources.javaHome();
        final exeName = Platform.isWindows ? 'java.exe' : 'java';
        final javaExe = (javaHome != null && javaHome.isNotEmpty)
            ? '$javaHome${Platform.pathSeparator}bin${Platform.pathSeparator}$exeName'
            : exeName;

        final classFile = File('${cacheDir.path}${Platform.pathSeparator}PcJavaReflectHost.class');
        List<String> runArgs;
        if (classFile.existsSync() &&
            classFile.lastModifiedSync().isAfter(File(srcPath).lastModifiedSync())) {
          runArgs = ['-cp', cacheDir.path, 'PcJavaReflectHost'];
        } else {
          final javacName = Platform.isWindows ? 'javac.exe' : 'javac';
          final javacExe = (javaHome != null && javaHome.isNotEmpty)
              ? '$javaHome${Platform.pathSeparator}bin${Platform.pathSeparator}$javacName'
              : javacName;
          ProcessResult? comp;
          try { comp = await Process.run(javacExe, ['-d', cacheDir.path, srcPath]).timeout(const Duration(seconds: 10)); } catch (_) {}
          if (comp?.exitCode == 0 && classFile.existsSync()) {
            runArgs = ['-cp', cacheDir.path, 'PcJavaReflectHost'];
          } else {
            runArgs = ['--class-path', cacheDir.path, srcPath];
          }
        }

        final proc = await Process.start(javaExe, runArgs);
        _proc = proc;
        proc.exitCode.then((_) {
          _proc = null;
          _port = null;
          _resetSocket();
        });

        final completer = Completer<int?>();
        proc.stdout
            .transform(utf8.decoder)
            .transform(const LineSplitter())
            .listen((line) {
          if (line.startsWith('READY ') && !completer.isCompleted) {
            final p = int.tryParse(line.substring(6).trim());
            _port = p;
            completer.complete(p);
          }
        }, onError: (_) {
          if (!completer.isCompleted) completer.complete(null);
        }, onDone: () {
          if (!completer.isCompleted) completer.complete(null);
        });

        final port = await completer.future.timeout(
          const Duration(seconds: 6),
          onTimeout: () => null,
        );
        if (port == null) {
          _unavailable = true;
          proc.kill();
          _proc = null;
        }
        return port;
      } catch (_) {
        _unavailable = true;
        return null;
      } finally {
        _starting = null;
      }
    }();
    return _starting;
  }

  static void _resetSocket() {
    try { _lineIterator?.cancel(); } catch (_) {}
    try { _socket?.destroy(); } catch (_) {}
    _lineIterator = null;
    _socket = null;
  }

  static Future<bool> _ensureSocketConnected(int port) async {
    if (_socket != null && _lineIterator != null) return true;
    try {
      final sock = await Socket.connect(InternetAddress.loopbackIPv4, port)
          .timeout(const Duration(seconds: 3));
      sock.setOption(SocketOption.tcpNoDelay, true);
      _socket = sock;
      _lineIterator = StreamIterator<String>(
        sock.cast<List<int>>().transform(utf8.decoder).transform(const LineSplitter()),
      );
      return true;
    } catch (_) {
      _resetSocket();
      return false;
    }
  }

  static Future<Map<String, dynamic>> invoke(
    Map<String, dynamic> payload, {
    required String session,
    bool enhanced = false,
  }) {
    final completer = Completer<Map<String, dynamic>>();
    _rpcQueue = _rpcQueue.then((_) async {
      try {
        final res = await _sendRpc({
          'method': 'invoke',
          'enhanced': enhanced,
          'session': session,
          'request': payload,
        });
        completer.complete(res);
      } catch (e) {
        completer.complete({'ok': false, 'error': e.toString()});
      }
    });
    return completer.future;
  }

  static Future<void> close(String session) async {
    if (_port == null) return;
    final close = _rpcQueue.then((_) => _sendRpc({'method': 'close', 'session': session}));
    _rpcQueue = close.then((_) {});
    await close;
  }

  static Future<Map<String, dynamic>> _sendRpc(Map<String, dynamic> msg) async {
    final port = await _ensureStarted();
    if (port == null) {
      return {'ok': false, 'error': 'Local PC JVM is unavailable'};
    }
    for (int attempt = 0; attempt < (msg['enhanced'] == true ? 1 : 2); attempt++) {
      if (!await _ensureSocketConnected(port)) {
        continue;
      }
      try {
        _socket!.writeln(jsonEncode(msg));
        await _socket!.flush();
        final hasNext = await _lineIterator!.moveNext().timeout(const Duration(seconds: 15));
        if (!hasNext) {
          _resetSocket();
          continue;
        }
        final decoded = jsonDecode(_lineIterator!.current);
        return decoded is Map<String, dynamic>
            ? decoded
            : {'ok': false, 'error': 'Invalid JVM response'};
      } catch (e) {
        _resetSocket();
        if (attempt == 1) return {'ok': false, 'error': e.toString()};
      }
    }
    return {'ok': false, 'error': 'JVM socket connection failed'};
  }

  static void dispose() {
    _resetSocket();
    _proc?.kill();
    _proc = null;
    _port = null;
  }
}
