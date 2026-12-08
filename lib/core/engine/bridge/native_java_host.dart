import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'pc_jvm_reflect_bridge.dart';

/// Root-isolate adapter; Android availability requires a successful host handshake.
class NativeJavaHost {
  static const channel = MethodChannel('deepcloud/native_java');
  static const Duration defaultInvokeTimeout = Duration(seconds: 15);
  static const Duration defaultCloseTimeout = Duration(seconds: 2);

  static Future<Map<String, dynamic>> invoke(
    Map<String, dynamic> payload, {
    required String session,
    required String? filesDirectory,
    bool? androidForTesting,
    Duration timeout = defaultInvokeTimeout,
  }) async {
    if (!(androidForTesting ?? Platform.isAndroid)) {
      if (androidForTesting == null &&
          PcJvmReflectBridge.isDesktopSupported &&
          session.isNotEmpty) {
        return PcJvmReflectBridge.invoke(payload, session: session);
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

  static Future<void> close(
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
