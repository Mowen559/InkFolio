import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'package:flutter_js/flutter_js.dart';

class _WarmJsWorker {
  final Isolate isolate;
  final SendPort cmdPort;
  final ReceivePort replyPort;
  final StreamIterator<dynamic> replies;
  bool busy = false;
  bool disposed = false;

  _WarmJsWorker._({
    required this.isolate,
    required this.cmdPort,
    required this.replyPort,
  }) : replies = StreamIterator<dynamic>(replyPort);

  void kill() {
    if (disposed) return;
    disposed = true;
    unawaited(replies.cancel().catchError((_) {}));
    replyPort.close();
    isolate.kill(priority: Isolate.immediate);
  }
}

/// A native QuickJS heap with an interrupt deadline and memory limit, off the UI isolate.
class DslIsolatedScript {
  static const maxBytes = 1024 * 1024;
  static const int _maxWarmWorkers = 2;

  static bool? _supportedCache;
  static bool? _hasMemoryLimitCache;
  static final List<_WarmJsWorker> _pool = [];
  static final List<Completer<_WarmJsWorker>> _waiters = [];

  static DynamicLibrary? _openBridgeLibrary() {
    if (!(Platform.isWindows || Platform.isAndroid || Platform.isLinux)) return null;
    try {
      return DynamicLibrary.open(Platform.isWindows
          ? 'quickjs_c_bridge.dll'
          : Platform.isAndroid
              ? 'libfastdev_quickjs_runtime.so'
              : 'libquickjs_c_bridge_plugin.so');
    } catch (_) {
      return null;
    }
  }

  static bool get supported => _supportedCache ??= _openBridgeLibrary()?.providesSymbol('jsNewRuntime') ?? false;

  static bool get hasMemoryLimit =>
      _hasMemoryLimitCache ??= _openBridgeLibrary()?.providesSymbol('jsSetMemoryLimit') ?? false;

  static void checkSize(dynamic value) {
    if (utf8.encode(jsonEncode(value)).length > maxBytes) {
      throw StateError('SCRIPT_BUDGET_EXCEEDED');
    }
  }

  static void _checkUtf8Budget(String text) {
    if (utf8.encode(text).length > maxBytes) {
      throw StateError('SCRIPT_BUDGET_EXCEEDED');
    }
  }

  static Future<_WarmJsWorker> _spawnWarmWorker() async {
    final initPort = ReceivePort();
    final isolate = await Isolate.spawn(_workerLoop, initPort.sendPort, errorsAreFatal: true);
    try {
      final cmdPort = await initPort.first.timeout(const Duration(seconds: 5)) as SendPort;
      final replyPort = ReceivePort();
      return _WarmJsWorker._(isolate: isolate, cmdPort: cmdPort, replyPort: replyPort);
    } catch (_) {
      isolate.kill(priority: Isolate.immediate);
      rethrow;
    } finally {
      initPort.close();
    }
  }

  static Future<_WarmJsWorker> _acquireWorker() async {
    for (final w in _pool) {
      if (!w.busy && !w.disposed) {
        w.busy = true;
        return w;
      }
    }
    if (_pool.length < _maxWarmWorkers) {
      final w = await _spawnWarmWorker();
      w.busy = true;
      _pool.add(w);
      return w;
    }
    final c = Completer<_WarmJsWorker>();
    _waiters.add(c);
    return c.future;
  }

  static void _releaseWorker(_WarmJsWorker w, {required bool healthy}) {
    if (!healthy || w.disposed) {
      _pool.remove(w);
      w.kill();
      if (_waiters.isNotEmpty) {
        final waiter = _waiters.removeAt(0);
        unawaited(_acquireWorker().then(waiter.complete, onError: waiter.completeError));
      }
      return;
    }
    if (_waiters.isNotEmpty) {
      final waiter = _waiters.removeAt(0);
      waiter.complete(w);
    } else {
      w.busy = false;
    }
  }

  static Future<dynamic> execute(String code, Map<String, dynamic> params, dynamic input,
      {int timeoutMs = 3000, CancelToken? cancelToken, int maxBudgetBytes = maxBytes}) async {
    final paramsJson = jsonEncode(params);
    final inputJson = jsonEncode(input);
    _checkUtf8Budget(code);
    if (utf8.encode(code).length + utf8.encode(paramsJson).length + utf8.encode(inputJson).length + 64 > maxBudgetBytes) {
      throw StateError('SCRIPT_BUDGET_EXCEEDED');
    }
    if (!supported) {
      throw StateError('SCRIPT_RUNTIME_UNAVAILABLE');
    }
    if (cancelToken?.isCancelled == true) throw StateError('ABORT_ERR');

    final budget = timeoutMs.clamp(1, 30000);
    final withMemoryLimit = hasMemoryLimit;
    final worker = await _acquireWorker();
    var healthy = false;
    try {
      worker.cmdPort.send([
        worker.replyPort.sendPort,
        code,
        paramsJson,
        inputJson,
        budget,
        withMemoryLimit,
      ]);
      final hasReply = await Future.any([
        worker.replies.moveNext(),
        if (cancelToken != null) cancelToken.whenCancel.then((_) => throw StateError('ABORT_ERR')),
      ]).timeout(Duration(milliseconds: budget + 1000));
      if (!hasReply) {
        throw StateError('SCRIPT_RUNTIME_UNAVAILABLE');
      }
      final result = worker.replies.current;
      healthy = true;
      if (result is! Map || result['ok'] != true) {
        final detail = result is Map ? '${result['detail'] ?? ''}'.trim() : '';
        final codeStr = result is Map ? '${result['error']}:${result['phase']}' : 'SCRIPT_RUNTIME_UNAVAILABLE';
        throw StateError(detail.isNotEmpty ? '$codeStr ($detail)' : codeStr);
      }
      final valueJson = result['valueJson'] as String? ?? 'null';
      _checkUtf8Budget(valueJson);
      return jsonDecode(valueJson);
    } on TimeoutException {
      throw StateError('SCRIPT_TIMEOUT');
    } finally {
      _releaseWorker(worker, healthy: healthy);
    }
  }

  static Future<void> _workerLoop(SendPort initSendPort) async {
    final cmdPort = ReceivePort();
    initSendPort.send(cmdPort.sendPort);
    await for (final msg in cmdPort) {
      if (msg is! List || msg.length < 6) continue;
      final send = msg[0] as SendPort;
      final code = msg[1] as String;
      final paramsJson = msg[2] as String;
      final inputJson = msg[3] as String;
      final timeoutMs = msg[4] as int;
      final useMemoryLimit = msg[5] == true;

      final runtime = QuickJsRuntime2(
        timeout: timeoutMs,
        memoryLimit: useMemoryLimit ? 32 * 1024 * 1024 : null,
        stackSize: 256 * 1024,
      );
      var phase = 'initialize';
      var detail = '';
      try {
        runtime.enableHandlePromises();
        final script = [
          '(async function(params,input) { "use strict";',
          code,
          '})($paramsJson,$inputJson).then(value => JSON.stringify(value === undefined ? null : value))',
        ].join(String.fromCharCode(10));
        phase = 'evaluate';
        final evaluated = runtime.evaluate(script);
        if (evaluated.isError) {
          detail = evaluated.stringResult;
          throw StateError('SCRIPT_FAILED');
        }
        phase = 'promise';
        final result = await runtime.handlePromise(evaluated, timeout: Duration(milliseconds: timeoutMs));
        if (result.isError) {
          detail = result.stringResult;
          throw StateError('SCRIPT_FAILED');
        }
        phase = 'decode';
        final rawJson = result.stringResult;
        _checkUtf8Budget(rawJson);
        send.send({'ok': true, 'valueJson': rawJson});
      } catch (e) {
        send.send({
          'ok': false,
          'error': 'SCRIPT_FAILED',
          'phase': phase,
          'detail': detail.isNotEmpty ? detail : '$e',
        });
      } finally {
        runtime.dispose();
      }
    }
  }
}
