import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'pc_jvm_reflect_bridge.dart';

/// Root-isolate adapter; Android availability requires a successful host handshake.
class NativeJavaHost {
  static const channel = MethodChannel('deepcloud/native_java');
  static final Map<String, Future<void>> _closing = {};
  static const Duration defaultInvokeTimeout = Duration(seconds: 15);
  static const Duration defaultCloseTimeout = Duration(seconds: 2);

  static Future<Map<String, dynamic>> invoke(
    Map<String, dynamic> payload, {
    required String session,
    required String? filesDirectory,
    bool? androidForTesting,
    Duration timeout = defaultInvokeTimeout,
    bool enhanced = false,
  }) async {
    await _closing[session];
    if (!(androidForTesting ?? Platform.isAndroid)) {
      if (androidForTesting == null &&
          PcJvmReflectBridge.isDesktopSupported &&
          session.isNotEmpty) {
        return PcJvmReflectBridge.invoke(payload, session: session, enhanced: enhanced);
      }
      return {
        'ok': false,
        'error':
            'Native Android Java is unavailable on ${Platform.operatingSystem}'
      };
    }
    if (session.isEmpty) {
      return {'ok': false, 'error': 'Native Java session is unavailable'};
    }
    try {
      final response = await channel.invokeMapMethod<String, dynamic>('invoke', {
        'session': session,
        'enhanced': enhanced,
        'root': filesDirectory,
        'request': payload,
      }).timeout(timeout);
      return response ??
          {'ok': false, 'error': 'Native Java host returned no response'};
    } on TimeoutException {
      return {
        'ok': false,
        'error': 'Native Java host timed out after ${timeout.inSeconds}s'
      };
    } catch (error) {
      return {'ok': false, 'error': error.toString()};
    }
  }

  static Future<void> close(String? session, {bool? androidForTesting, Duration timeout = defaultCloseTimeout}) {
    if (session == null) return Future.value();
    final previous = _closing[session] ?? Future<void>.value();
    late final Future<void> pending;
    pending = previous.then((_) => _close(session, androidForTesting: androidForTesting, timeout: timeout))
        .whenComplete(() { if (identical(_closing[session], pending)) _closing.remove(session); });
    _closing[session] = pending;
    return pending;
  }

  static Future<void> _close(
    String? session, {
    bool? androidForTesting,
    Duration timeout = defaultCloseTimeout,
  }) async {
    if (session == null) return;
    if (!(androidForTesting ?? Platform.isAndroid)) {
      if (PcJvmReflectBridge.isDesktopSupported) {
        await PcJvmReflectBridge.close(session);
      }
      return;
    }
    try {
      await channel
          .invokeMethod<void>('close', {'session': session})
          .timeout(timeout);
    } catch (_) {
      /* A detached Flutter engine has already released native references. */
    }
  }
}
