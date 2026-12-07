import 'dart:io';
import 'package:flutter/services.dart';
import 'pc_jvm_reflect_bridge.dart';

/// Root-isolate adapter; Android availability requires a successful host handshake.
class NativeJavaHost {
  static const channel = MethodChannel('deepcloud/native_java');

  static Future<Map<String, dynamic>> invoke(
    Map<String, dynamic> payload, {
    required String session,
    required String? filesDirectory,
    bool? androidForTesting,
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
      final response =
          await channel.invokeMapMethod<String, dynamic>('invoke', {
        'session': session,
        'root': filesDirectory,
        'request': payload,
      });
      return response ??
          {'ok': false, 'error': 'Native Java host returned no response'};
    } catch (error) {
      return {'ok': false, 'error': error.toString()};
    }
  }

  static Future<void> close(String? session) async {
    if (session == null) return;
    if (!Platform.isAndroid) {
      if (PcJvmReflectBridge.isDesktopSupported) {
        await PcJvmReflectBridge.close(session);
      }
      return;
    }
    try {
      await channel.invokeMethod<void>('close', {'session': session});
    } catch (_) {
      /* A detached Flutter engine has already released native references. */
    }
  }
}
