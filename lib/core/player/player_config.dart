import 'dart:ffi';
import 'dart:io';
// ignore: depend_on_referenced_packages
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import '../network/http_client.dart';
import 'local_media_proxy_router.dart';
import 'player_lifecycle_guard.dart';
import 'player_picture_config_service.dart';
import 'player_tv_sync_helper.dart';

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

bool _nativeDirectEnvApplied = false;
final Expando<bool> _configuredStaticPlayers = Expando<bool>('dc_mpv_static_cfg');
final Expando<Future<void>> _configuringStaticPlayers = Expando<Future<void>>('dc_mpv_static_cfg_future');
final Expando<String> _lastAppliedPlayerUa = Expando<String>('dc_mpv_last_ua');
final Expando<bool> _hwDecodeDisabledPlayers = Expando<bool>('dc_mpv_hwdec_disabled');
final Expando<bool> _lastPlayerLocalMode = Expando<bool>('dc_mpv_local_mode');

bool isPlayerHardwareDecodeDisabled(Player player) =>
    _hwDecodeDisabledPlayers[player] == true;

/// 针对 Windows / 桌面端通过 FFI 注入无代理直连环境变量，
/// 阻止底层 libmpv / FFmpeg (libavformat) 自动捕获系统代理导致国内 CDN 403 Forbidden。
void applyNativeDirectConnectionEnvironment() {
  if (!Platform.isWindows || _nativeDirectEnvApplied) return;
  // 清空进程环境变量前先快照原始系统代理，确保 LocalMediaProxyService 仍可自适应加速海外节点
  LocalMediaProxyRouter.instance.captureOriginalSystemProxy();
  _nativeDirectEnvApplied = true;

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

bool _isAborted(Player player, bool Function()? isCancelled) =>
    isPlayerDisposed(player) || (isCancelled?.call() ?? false);

/// 针对 [Player] 实例注入倍速音画同步与抗时钟漂移属性 (规范: Variable Playback Speed A/V Sync)
Future<void> configurePlayerAvSync(
  Player player, {
  double rate = 1.0,
  bool? isTv,
  double? audioDelaySeconds,
  bool Function()? isCancelled,
}) async {
  if (_isAborted(player, isCancelled)) return;
  final tv = isTv ?? PlayerTvSyncHelper.isCurrentDeviceTv();
  final props = PlayerTvSyncHelper.buildAvSyncProperties(
    isTv: tv,
    rate: rate,
    audioDelaySeconds: audioDelaySeconds,
  );
  try {
    final platform = player.platform as dynamic;
    for (final e in props.entries) {
      if (_isAborted(player, isCancelled)) return;
      await platform.setProperty(e.key, e.value);
    }
  } catch (e) {
    if (!_isAborted(player, isCancelled)) {
      debugPrint('[PlayerConfig] 设置 mpv 音画同步属性失败: $e');
    }
  }
}

/// 统一倍速切换入口：先同步音画时钟与自适应丢帧策略，再应用目标播放速率
Future<void> applyPlaybackRateWithAvSync(
  Player player,
  double rate,
) async {
  final safeRate = (rate.isFinite && rate > 0) ? rate : 1.0;
  final framedropMode = safeRate > 1.05 ? 'decoder+vo' : 'vo';
  try {
    final platform = player.platform as dynamic;
    await platform.setProperty('video-sync', 'audio');
    await platform.setProperty('audio-pitch-correction', 'yes');
    await platform.setProperty('framedrop', framedropMode);
  } catch (e) {
    debugPrint('[PlayerConfig] 切换倍速同步属性失败: $e');
  }
  await player.setRate(safeRate);
}

/// 构建面向秒播起播、抗弱网断流与大预读蓄水池的 libmpv 流媒体调优参数表
Map<String, String> buildDeepCloudStreamingProperties({
  required bool isMobile,
  bool? isTv,
  String? tvHwdecMode,
  bool? isWindows,
  int networkTimeoutSeconds = 15,
  bool isLocalFile = false,
}) {
  final tv = isTv ?? PlayerTvSyncHelper.isCurrentDeviceTv();
  final tvOverrides = PlayerTvSyncHelper.buildStreamingSyncOverrides(isTv: tv, tvHwdecMode: tvHwdecMode);
  if (isLocalFile) {
    return <String, String>{
      'cache': 'auto',
      'vd-lavc-fast': 'yes',
      'vd-lavc-threads': '0',
      'video-align-x': '0',
      'video-align-y': '0',
      'keepaspect': 'yes',
      ...tvOverrides,
    };
  }
  // 严禁设置 reconnect_at_eof=1：FFmpeg 读完 M3U8 正常 EOF 会被误判为断流，触发无限重连循环永不解码出帧
  // Windows 下 2023 版 libmpv 内置 mbedtls 在 http_persistent+multiple_requests+reconnect 时易出现并发临界区崩溃，改用单次重连
  final winDesktop = isWindows ?? (!kIsWeb && Platform.isWindows);
  final lavfReconnectOpts = winDesktop
      ? 'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=2'
      : 'http_persistent=1,multiple_requests=1,reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=2';
  return <String, String>{
    'cache': 'yes',
    'cache-secs': isMobile ? '60' : '120',
    'demuxer-readahead-secs': isMobile ? '45' : '90',
    'demuxer-max-bytes': isMobile ? '64MiB' : '160MiB',
    'demuxer-max-back-bytes': isMobile ? '16MiB' : '48MiB',
    'cache-pause': 'yes',
    'hls-bitrate': 'max',
    'vd-lavc-fast': 'yes',
    'vd-lavc-threads': '0',
    'network-timeout': '$networkTimeoutSeconds',
    'tls-verify': 'no',
    'demuxer-lavf-o': lavfReconnectOpts,
    'stream-lavf-o': 'reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=2',
    'video-align-x': '0',
    'video-align-y': '0',
    'keepaspect': 'yes',
    ...tvOverrides,
  };
}

/// 针对 [Player] 实例逐项安全注入流媒体缓存、起播探测与弱网重连优化属性
Future<void> configurePlayerStreamingPerformance(
  Player player, {
  bool? isMobile,
  int networkTimeoutSeconds = 15,
  bool isLocalFile = false,
  bool Function()? isCancelled,
}) async {
  if (_isAborted(player, isCancelled)) return;
  final mobile = isMobile ?? (!kIsWeb && (Platform.isAndroid || Platform.isIOS));
  final props = buildDeepCloudStreamingProperties(
    isMobile: mobile,
    networkTimeoutSeconds: networkTimeoutSeconds,
    isLocalFile: isLocalFile,
  );
  final platform = player.platform as dynamic;
  for (final entry in props.entries) {
    if (_isAborted(player, isCancelled)) return;
    try {
      await platform.setProperty(entry.key, entry.value);
    } catch (_) {}
  }
}

/// 生成 libmpv 外挂音轨命令序列：先 `clr` 再单条 `append`，避免 Unix `:` / Windows `;` 分隔符切割 URL
List<List<String>> buildExternalAudioMpvCommands(String? audioUrl) {
  final clean = audioUrl?.trim() ?? '';
  return <List<String>>[
    ['change-list', 'audio-files', 'clr', ''],
    if (clean.isNotEmpty) ['change-list', 'audio-files', 'append', clean],
  ];
}

/// 在 open() 前原子设置或清空 libmpv 外挂音轨（用于 DASH 音视频分离流如 B 站 m4s）
Future<void> configurePlayerExternalAudio(
  Player player, {
  String? audioUrl,
  bool Function()? isCancelled,
}) async {
  if (_isAborted(player, isCancelled)) return;
  try {
    final platform = player.platform as dynamic;
    final cmds = buildExternalAudioMpvCommands(audioUrl);
    for (final cmd in cmds) {
      if (_isAborted(player, isCancelled)) return;
      await platform.command(cmd);
    }
    if ((audioUrl?.trim() ?? '').isNotEmpty && !_isAborted(player, isCancelled)) {
      await platform.setProperty('aid', 'auto');
    }
  } catch (e) {
    if (!_isAborted(player, isCancelled)) {
      debugPrint('[PlayerConfig] 配置 mpv 外挂音轨失败: $e');
    }
  }
}

/// 针对 [Player] 实例注入直连属性、防盗链桌面 User-Agent、流媒体性能调优与音画同步基线
Future<void> configurePlayerDirectAndUa(
  Player player, {
  String? userAgent,
  double playbackRate = 1.0,
  int networkTimeoutSeconds = 15,
  bool isLocalFile = false,
  bool Function()? isCancelled,
}) async {
  if (_isAborted(player, isCancelled)) return;
  applyNativeDirectConnectionEnvironment();

  final effectiveUa = (userAgent != null && userAgent.isNotEmpty)
      ? userAgent
      : AppHttpClient.platformDefaultUa;

  try {
    final platform = player.platform as dynamic;
    await platform.setProperty('network-timeout', '$networkTimeoutSeconds');
    if (_lastAppliedPlayerUa[player] != effectiveUa && !_isAborted(player, isCancelled)) {
      await platform.setProperty('user-agent', effectiveUa);
      if (_configuredStaticPlayers[player] != true && !_isAborted(player, isCancelled)) {
        await platform.setProperty('http-proxy', '');
      }
      _lastAppliedPlayerUa[player] = effectiveUa;
    }
  } catch (e) {
    if (!_isAborted(player, isCancelled)) {
      debugPrint('[PlayerConfig] 设置 mpv user-agent / network-timeout 失败: $e');
    }
  }

  if (_isAborted(player, isCancelled)) return;
  if (_configuredStaticPlayers[player] != true || _lastPlayerLocalMode[player] != isLocalFile) {
    final inFlight = _configuringStaticPlayers[player] ??= Future.wait([
      configurePlayerStreamingPerformance(
        player,
        networkTimeoutSeconds: networkTimeoutSeconds,
        isLocalFile: isLocalFile,
        isCancelled: isCancelled,
      ),
      configurePlayerAvSync(player, rate: playbackRate, isCancelled: isCancelled),
      if (!_isAborted(player, isCancelled))
        PlayerPictureConfigService.applyStoredToPlayer(player),
    ]).whenComplete(() {
      _configuringStaticPlayers[player] = null;
      if (!_isAborted(player, isCancelled)) {
        _configuredStaticPlayers[player] = true;
        _lastPlayerLocalMode[player] = isLocalFile;
      }
    });
    await inFlight;
    if (!_isAborted(player, isCancelled)) {
      try {
        final platform = player.platform as dynamic;
        await platform.setProperty('network-timeout', '$networkTimeoutSeconds');
        if (isPlayerHardwareDecodeDisabled(player)) {
          await platform.setProperty('hwdec', 'no');
        }
      } catch (_) {}
    }
  } else if (isPlayerHardwareDecodeDisabled(player)) {
    try {
      await (player.platform as dynamic).setProperty('hwdec', 'no');
    } catch (_) {}
  }
}

/// 运行时实时应用音频延迟偏移与解码模式
Future<void> applyAudioDelayAndHwdec(
  Player player, {
  double? audioDelaySeconds,
  String? hwdecMode,
  bool? isTv,
}) async {
  try {
    final platform = player.platform as dynamic;
    if (audioDelaySeconds != null) {
      await platform.setProperty('audio-delay', audioDelaySeconds.clamp(-2.0, 2.0).toStringAsFixed(2));
    }
    if (hwdecMode != null) {
      final resolved = PlayerTvSyncHelper.resolveEffectiveHwdec(
        isTv: isTv ?? PlayerTvSyncHelper.isCurrentDeviceTv(),
        preferredMode: hwdecMode,
      );
      _hwDecodeDisabledPlayers[player] = resolved == 'no';
      await platform.setProperty('hwdec', resolved);
    }
  } catch (e) {
    debugPrint('[PlayerConfig] 实时应用音画同步参数失败: $e');
  }
}

/// 硬解异常时自动切换至软解兜底 (`hwdec=no`)，新剧集切换时可恢复默认稳态硬解
Future<void> setPlayerHardwareDecodeEnabled(
  Player player, {
  required bool enabled,
}) async {
  try {
    final platform = player.platform as dynamic;
    final targetHwdec = enabled
        ? PlayerTvSyncHelper.resolveEffectiveHwdec(isTv: PlayerTvSyncHelper.isCurrentDeviceTv())
        : 'no';
    _hwDecodeDisabledPlayers[player] = targetHwdec == 'no';
    await platform.setProperty('hwdec', targetHwdec);
  } catch (e) {
    debugPrint('[PlayerConfig] 切换 hwdec 失败: $e');
  }
}

/// Builds a [PlayerConfiguration] with proxy-safe HLS/FFmpeg protocol whitelist
/// and platform-aware streaming buffer for instant playback.
PlayerConfiguration buildDeepCloudPlayerConfiguration({
  String title = 'DeepCloud Player',
  int? bufferSize,
  MPVLogLevel logLevel = MPVLogLevel.error,
  bool muted = false,
}) {
  applyNativeDirectConnectionEnvironment();
  final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  final effectiveBufferSize = bufferSize ?? (isMobile ? 64 * 1024 * 1024 : 128 * 1024 * 1024);
  return PlayerConfiguration(
    title: title,
    bufferSize: effectiveBufferSize,
    logLevel: logLevel,
    muted: muted,
    protocolWhitelist: kDeepCloudProtocolWhitelist,
  );
}
