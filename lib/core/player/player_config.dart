import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import '../network/http_client.dart';

// FFI bindings for Windows Environment Variables
typedef _SetEnvNative = Int32 Function(Pointer<Utf16> lpName, Pointer<Utf16> lpValue);
typedef _SetEnvDart = int Function(Pointer<Utf16> lpName, Pointer<Utf16> lpValue);

typedef _PutEnvNative = Int32 Function(Pointer<Utf8> envString);
typedef _PutEnvDart = int Function(Pointer<Utf8> envString);

/// Default libmpv/FFmpeg `protocol_whitelist` for DeepCloud players.
///
/// Includes `httpproxy` alongside `http`/`https` so FFmpeg's `hls` demuxer
/// does not fail with `Protocol 'httpproxy' not on whitelist` and fall back to
/// mpv's flat playlist demuxer (which truncates duration to the first `.ts` segment)
/// when an HTTP/HTTPS proxy (`http_proxy` / `https_proxy`) is active in the environment.
const List<String> kDeepCloudProtocolWhitelist = [
  'udp',
  'rtp',
  'tcp',
  'tls',
  'data',
  'file',
  'http',
  'https',
  'crypto',
  'httpproxy',
  'httpsproxy',
  'hls',
  'applehttp',
  'subfile',
  'concat',
];

/// 针对 Windows / 桌面端通过 FFI 注入无代理直连环境变量，
/// 阻止底层 libmpv / FFmpeg (libavformat) 自动捕获系统代理导致国内 CDN 403 Forbidden。
void applyNativeDirectConnectionEnvironment() {
  if (!Platform.isWindows) return;

  void setEnvVar(String name, String? value) {
    // 1. 设置 Windows 进程环境块 (PEB)
    try {
      final kernel32 = DynamicLibrary.open('kernel32.dll');
      final fn = kernel32.lookupFunction<_SetEnvNative, _SetEnvDart>('SetEnvironmentVariableW');
      final namePtr = name.toNativeUtf16();
      final valPtr = value != null ? value.toNativeUtf16() : nullptr;
      fn(namePtr, valPtr);
      calloc.free(namePtr);
      if (valPtr != nullptr) calloc.free(valPtr);
    } catch (_) {}

    // 2. 同步更新 C 运行时 (UCRT / MSVCRT) 的 getenv 内部缓存
    for (final dll in ['ucrtbase.dll', 'msvcrt.dll']) {
      try {
        final crt = DynamicLibrary.open(dll);
        final fn = crt.lookupFunction<_PutEnvNative, _PutEnvDart>('_putenv');
        final envStr = value != null ? '$name=$value' : '$name=';
        final envPtr = envStr.toNativeUtf8();
        fn(envPtr);
        calloc.free(envPtr);
      } catch (_) {}
    }
  }

  // FFmpeg 原生检查 NO_PROXY / no_proxy 通配符
  setEnvVar('NO_PROXY', '*');
  setEnvVar('no_proxy', '*');
  setEnvVar('http_proxy', null);
  setEnvVar('https_proxy', null);
  setEnvVar('HTTP_PROXY', null);
  setEnvVar('HTTPS_PROXY', null);
}

/// 针对 [Player] 实例注入直连属性与防盗链桌面 User-Agent
Future<void> configurePlayerDirectAndUa(
  Player player, {
  String? userAgent,
}) async {
  applyNativeDirectConnectionEnvironment();

  final effectiveUa = (userAgent != null && userAgent.isNotEmpty)
      ? userAgent
      : AppHttpClient.platformDefaultUa;

  try {
    final platform = player.platform as dynamic;
    await platform.setProperty('user-agent', effectiveUa);
    await platform.setProperty('http-proxy', '');
  } catch (e) {
    debugPrint('[PlayerConfig] 设置 mpv user-agent / http-proxy 失败: $e');
  }
}

/// Builds a [PlayerConfiguration] with proxy-safe HLS/FFmpeg protocol whitelist
/// and optimized streaming buffer for instant playback.
PlayerConfiguration buildDeepCloudPlayerConfiguration({
  String title = 'DeepCloud Player',
  int bufferSize = 64 * 1024 * 1024,
  MPVLogLevel logLevel = MPVLogLevel.error,
  bool muted = false,
}) {
  applyNativeDirectConnectionEnvironment();
  return PlayerConfiguration(
    title: title,
    bufferSize: bufferSize,
    logLevel: logLevel,
    muted: muted,
    protocolWhitelist: kDeepCloudProtocolWhitelist,
  );
}
