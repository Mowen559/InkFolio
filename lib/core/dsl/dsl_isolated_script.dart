import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'package:dio/dio.dart';
import 'package:flutter_js/flutter_js.dart';

/// A native QuickJS heap with an interrupt deadline and memory limit, off the UI isolate.
class DslIsolatedScript {
  static const maxBytes = 1024 * 1024;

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

  static bool get supported => _openBridgeLibrary()?.providesSymbol('jsNewRuntime') ?? false;

  static bool get hasMemoryLimit => _openBridgeLibrary()?.providesSymbol('jsSetMemoryLimit') ?? false;

  static void checkSize(dynamic value) {
    if (utf8.encode(jsonEncode(value)).length > maxBytes) {
      throw StateError('SCRIPT_BUDGET_EXCEEDED');
    }
  }

  static Future<dynamic> execute(String code, Map<String, dynamic> params, dynamic input,
      {int timeoutMs = 3000, CancelToken? cancelToken}) async {
    checkSize([code, params, input]);
    if (!supported) {
      throw StateError('SCRIPT_RUNTIME_UNAVAILABLE');
    }
    if (cancelToken?.isCancelled == true) throw StateError('ABORT_ERR');
    final port = ReceivePort();
    final budget = timeoutMs.clamp(1, 30000);
    Isolate? worker;
    final withMemoryLimit = hasMemoryLimit;
    try {
      worker = await Isolate.spawn(_run, [port.sendPort, code, params, input, budget, withMemoryLimit],
          onError: port.sendPort, onExit: port.sendPort, errorsAreFatal: true);
      final result = await Future.any([
        port.first,
        if (cancelToken != null) cancelToken.whenCancel.then((_) => throw StateError('ABORT_ERR')),
      ]).timeout(Duration(milliseconds: budget + 1000));
      if (result is! Map || result['ok'] != true) {
        final detail = result is Map ? '${result['detail'] ?? ''}'.trim() : '';
        final code = result is Map ? '${result['error']}:${result['phase']}' : 'SCRIPT_RUNTIME_UNAVAILABLE';
        throw StateError(detail.isNotEmpty ? '$code ($detail)' : code);
      }
      checkSize(result['value']);
      return result['value'];
    } on TimeoutException {
      throw StateError('SCRIPT_TIMEOUT');
    } finally {
      worker?.kill(priority: Isolate.immediate);
      port.close();
    }
  }

  static Future<void> _run(List<dynamic> message) async {
    final send = message[0] as SendPort;
    final useMemoryLimit = message.length > 5 && message[5] == true;
    final runtime = QuickJsRuntime2(
      timeout: message[4] as int,
      memoryLimit: useMemoryLimit ? 32 * 1024 * 1024 : null,
      stackSize: 256 * 1024,
    );
    var phase = 'initialize';
    var detail = '';
    try {
      runtime.enableHandlePromises();
      final script = [
        '(async function(params,input) { "use strict";',
        message[1] as String,
        '})(${jsonEncode(message[2])},${jsonEncode(message[3])}).then(value => JSON.stringify(value === undefined ? null : value))',
      ].join(String.fromCharCode(10));
      phase = 'evaluate';
      final evaluated = runtime.evaluate(script);
      if (evaluated.isError) {
        detail = evaluated.stringResult;
        throw StateError('SCRIPT_FAILED');
      }
      phase = 'promise';
      final result = await runtime.handlePromise(evaluated,
          timeout: Duration(milliseconds: message[4] as int));
      if (result.isError) {
        detail = result.stringResult;
        throw StateError('SCRIPT_FAILED');
      }
      phase = 'decode';
      final value = jsonDecode(result.stringResult);
      checkSize(value);
      send.send({'ok': true, 'value': value});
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
