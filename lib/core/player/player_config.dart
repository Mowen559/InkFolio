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
import 'player_stall_watchdog.dart';
import 'player_tv_sync_helper.dart';
export 'player_adaptive_decode_governor.dart';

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
final Expando<bool> _lastPlayerHttpPersistent = Expando<bool>('dc_mpv_http_persistent');
final Expando<bool> _lastPlayerLiveMode = Expando<bool>('dc_mpv_live_mode');
final Expando<bool> _hasAttachedExternalAudio = Expando<bool>('dc_mpv_ext_audio');
final Expando<bool> _speedDownshiftedScalers = Expando<bool>('dc_mpv_speed_scaler');

/// Windows 下仅对非 HTTPS 直连（如 `http://127.0.0.1` 本地代理或明文 HTTP）启用持久连接复用，
/// 严格规避 2023 版 libmpv 内置 mbedTLS 在 HTTPS `http_persistent+multiple_requests` 下的并发崩溃（#693）。
bool shouldAllowMpvHttpPersistent(String? targetUrl, {bool? isWindows}) {
  final winDesktop = isWindows ?? (!kIsWeb && Platform.isWindows);
  if (!winDesktop) return true;
  final trimmed = targetUrl?.trim().toLowerCase() ?? '';
  if (trimmed.isEmpty) return false;
  return !trimmed.startsWith('https://');
}

bool isPlayerHardwareDecodeDisabled(Player player) =>
    _hwDecodeDisabledPlayers[player] == true;

/// 针对 Windows / 桌面端通过 FFI 注入无代理直连环境变量，
/// 阻止底层 libmpv / FFmpeg (libavformat) 自动捕获系统代理导致国内 CDN 403 Forbidden。
void applyNativeDirectConnectionEnvironment() {
  if (kIsWeb || !Platform.isWindows || _nativeDirectEnvApplied) return;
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

Future<void> _applyPropertiesBatched(
  Player player,
  dynamic platform,
  Map<String, String> props,
  bool Function()? isCancelled, {
  int batchSize = 6,
}) async {
  final entries = props.entries.toList(growable: false);
  for (var i = 0; i < entries.length; i += batchSize) {
    if (_isAborted(player, isCancelled)) return;
    final end = (i + batchSize) <= entries.length ? (i + batchSize) : entries.length;
    await Future.wait(entries.sublist(i, end).map((e) async {
      try {
        await platform.setProperty(e.key, e.value);
      } catch (_) {}
    }));
  }
}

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
    await _applyPropertiesBatched(player, player.platform as dynamic, props, isCancelled);
  } catch (e) {
    if (!_isAborted(player, isCancelled)) {
      debugPrint('[PlayerConfig] 设置 mpv 音画同步属性失败: $e');
    }
  }
}

/// 统一倍速切换入口：先同步音画时钟与自适应丢帧策略，再应用目标播放速率
/// 倍速 (>1.15x) 时自动将 `framedrop` 切为仅显示层丢帧 (`vo`) 并将高开销 Jinc 缩放退至 `bilinear`，
/// 防止超分开启下高倍速导致 GPU/解码管线拥塞与参考帧撕裂卡顿；降回常速时无感恢复画质增强。
Future<void> applyPlaybackRateWithAvSync(
  Player player,
  double rate,
) async {
  if (isPlayerDisposed(player)) return;
  final safeRate = (rate.isFinite && rate > 0) ? rate : 1.0;
  const framedropMode = 'vo';
  final isFastSpeed = safeRate > 1.15;
  final effectiveFramedrop = isFastSpeed ? 'vo' : framedropMode;
  try {
    final platform = player.platform as dynamic;
    await platform.setProperty('video-sync', 'audio');
    await platform.setProperty('audio-pitch-correction', 'yes');
    await platform.setProperty('framedrop', effectiveFramedrop);
    if (isFastSpeed) {
      _speedDownshiftedScalers[player] = true;
      await platform.setProperty('scale', 'bilinear');
      await platform.setProperty('cscale', 'bilinear');
      await platform.setProperty('dscale', 'bilinear');
      if (safeRate >= 2.5) {
        await platform.setProperty('glsl-shaders', '');
      }
    } else if (_speedDownshiftedScalers[player] == true) {
      _speedDownshiftedScalers[player] = false;
      await PlayerPictureConfigService.applyStoredToPlayer(player);
    }
    if (!isPlayerDisposed(player)) {
      await player.setRate(safeRate);
    }
  } catch (e) {
    debugPrint('[PlayerConfig] 切换倍速同步属性失败: $e');
  }
}

/// 构建面向秒播起播、抗弱网断流与大预读蓄水池的 libmpv 流媒体调优参数表
Map<String, String> buildDeepCloudStreamingProperties({
  required bool isMobile,
  bool? isTv,
  String? tvHwdecMode,
  bool? isWindows,
  bool? allowHttpPersistent,
  int networkTimeoutSeconds = 15,
  bool isLocalFile = false,
  bool isLiveStream = false,
}) {
  final tv = isTv ?? PlayerTvSyncHelper.isCurrentDeviceTv();
  final winDesktop = isWindows ?? (!isMobile && !kIsWeb && Platform.isWindows);
  final tvOverrides = PlayerTvSyncHelper.buildStreamingSyncOverrides(isTv: tv, tvHwdecMode: tvHwdecMode, isWindows: winDesktop);
  if (!tv && isLiveStream) {
    tvOverrides['cache-pause-wait'] = '0.4';
    tvOverrides['demuxer-lavf-probesize'] = '524288';
    tvOverrides['demuxer-lavf-analyzeduration'] = '0.6';
  }
  if (isLocalFile) {
    return <String, String>{
      'cache': 'auto',
      'demuxer-lavf-o': '',
      'stream-lavf-o': '',
      'vd-lavc-fast': 'yes',
      'vd-lavc-threads': isMobile ? '2' : '0',
      'video-align-x': '0',
      'video-align-y': '0',
      'keepaspect': 'yes',
      ...tvOverrides,
    };
  }
  // 严禁设置 reconnect_at_eof=1：FFmpeg 读完 M3U8 正常 EOF 会被误判为断流，触发无限重连循环永不解码出帧
  // Windows 下 2023 版 libmpv 内置 mbedtls 在 HTTPS http_persistent+multiple_requests+reconnect 时易崩溃，
  // 默认仅在非 Windows 或显式允许（如 http://127.0.0.1 本地回环代理）时启用长连接复用，并完整保留协议白名单。
  final enablePersistent = allowHttpPersistent ?? !winDesktop;
  final whitelist = kDeepCloudProtocolWhitelist.join(',');
  final lavfOpts = <String>[
    'seg_max_retry=5',
    'strict=experimental',
    'allowed_extensions=ALL',
    'protocol_whitelist=[$whitelist]',
    if (enablePersistent) ...['http_persistent=1', 'multiple_requests=1'],
    'reconnect=1',
    'reconnect_streamed=1',
    'reconnect_on_network_error=1',
    'reconnect_delay_max=2',
  ].join(',');
  return <String, String>{
    'cache': 'yes',
    'cache-on-disk': 'no',
    'cache-secs': isLiveStream ? (isMobile ? '20' : '30') : (isMobile ? '60' : '120'),
    'demuxer-readahead-secs': isLiveStream ? (isMobile ? '15' : '25') : (isMobile ? '45' : '90'),
    'demuxer-max-bytes': isMobile ? '64MiB' : '160MiB',
    'demuxer-max-back-bytes': isMobile ? '16MiB' : '48MiB',
    'cache-pause': 'yes',
    'hls-bitrate': isLiveStream ? 'auto' : 'max',
    'vd-lavc-fast': 'yes',
    'vd-lavc-threads': isMobile ? '2' : '0',
    'network-timeout': '$networkTimeoutSeconds',
    'tls-verify': 'no',
    'demuxer-lavf-o': lavfOpts,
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
  bool? allowHttpPersistent,
  int networkTimeoutSeconds = 15,
  bool isLocalFile = false,
  bool isLiveStream = false,
  bool Function()? isCancelled,
}) async {
  if (_isAborted(player, isCancelled)) return;
  final mobile = isMobile ?? (!kIsWeb && (Platform.isAndroid || Platform.isIOS));
  final props = buildDeepCloudStreamingProperties(
    isMobile: mobile,
    allowHttpPersistent: allowHttpPersistent,
    networkTimeoutSeconds: networkTimeoutSeconds,
    isLocalFile: isLocalFile,
    isLiveStream: isLiveStream,
  );
  await _applyPropertiesBatched(player, player.platform as dynamic, props, isCancelled);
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
  final clean = audioUrl?.trim() ?? '';
  if (clean.isEmpty && _hasAttachedExternalAudio[player] != true) return;
  try {
    final platform = player.platform as dynamic;
    final cmds = buildExternalAudioMpvCommands(audioUrl);
    for (final cmd in cmds) {
      if (_isAborted(player, isCancelled)) return;
      await platform.command(cmd);
    }
    _hasAttachedExternalAudio[player] = clean.isNotEmpty;
    if (clean.isNotEmpty && !_isAborted(player, isCancelled)) {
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
  String? targetUrl,
  bool? allowHttpPersistent,
  double playbackRate = 1.0,
  int networkTimeoutSeconds = 15,
  bool isLocalFile = false,
  bool? isLiveStream,
  bool applyPictureConfig = true,
  bool Function()? isCancelled,
}) async {
  if (_isAborted(player, isCancelled)) return;
  applyNativeDirectConnectionEnvironment();

  final effectiveUa = (userAgent != null && userAgent.isNotEmpty)
      ? userAgent
      : AppHttpClient.platformDefaultUa;
  final effectivePersistent =
      allowHttpPersistent ?? shouldAllowMpvHttpPersistent(targetUrl);
  final effectiveLive = isLiveStream ?? PlayerStallWatchdog.isLikelyLiveUrl(targetUrl);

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

  if (_configuringStaticPlayers[player] != null) {
    try { await _configuringStaticPlayers[player]; } catch (_) {}
  }
  if (_isAborted(player, isCancelled)) return;
  if (_configuredStaticPlayers[player] != true ||
      _lastPlayerLocalMode[player] != isLocalFile ||
      _lastPlayerHttpPersistent[player] != effectivePersistent ||
      _lastPlayerLiveMode[player] != effectiveLive) {
    late final Future<void> cfgFuture;
    cfgFuture = () async {
      var succeeded = false;
      try {
        await Future.wait([
          configurePlayerStreamingPerformance(
            player, allowHttpPersistent: effectivePersistent, networkTimeoutSeconds: networkTimeoutSeconds,
            isLocalFile: isLocalFile, isLiveStream: effectiveLive, isCancelled: isCancelled,
          ),
          configurePlayerAvSync(player, rate: playbackRate, isCancelled: isCancelled),
        ]);
        if (applyPictureConfig && !_isAborted(player, isCancelled)) {
          await PlayerPictureConfigService.applyStoredToPlayer(player);
        }
        succeeded = !_isAborted(player, isCancelled);
      } finally {
        if (identical(_configuringStaticPlayers[player], cfgFuture)) _configuringStaticPlayers[player] = null;
        if (succeeded) {
          _configuredStaticPlayers[player] = true;
          _lastPlayerLocalMode[player] = isLocalFile;
          _lastPlayerHttpPersistent[player] = effectivePersistent;
          _lastPlayerLiveMode[player] = effectiveLive;
        }
      }
    }();
    _configuringStaticPlayers[player] = cfgFuture;
    await cfgFuture;
    if (!_isAborted(player, isCancelled)) {
      try {
        final platform = player.platform as dynamic;
        await platform.setProperty('network-timeout', '$networkTimeoutSeconds');
        if (isPlayerHardwareDecodeDisabled(player)) {
          await _reapplySoftwareDecodeOverrides(platform);
        }
      } catch (_) {}
    }
  } else if (isPlayerHardwareDecodeDisabled(player)) {
    try {
      await _reapplySoftwareDecodeOverrides(player.platform as dynamic);
    } catch (_) {}
  }
}

Future<void> _reapplySoftwareDecodeOverrides(dynamic platform) async {
  await platform.setProperty('hwdec', 'no');
  await platform.setProperty('vd-lavc-dr', 'no');
  final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
  await platform.setProperty(
    'vd-lavc-threads',
    PlayerTvSyncHelper.resolveSoftwareDecodeThreads(isMobile: isMobile),
  );
  await platform.setProperty('demuxer-lavf-probesize', '4194304');
  await platform.setProperty('demuxer-lavf-analyzeduration', '2.5');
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
      final isSw = resolved == 'no';
      _hwDecodeDisabledPlayers[player] = isSw;
      final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
      await platform.setProperty(
        'vd-lavc-threads',
        isSw ? PlayerTvSyncHelper.resolveSoftwareDecodeThreads(isMobile: isMobile) : (isMobile ? '2' : '0'),
      );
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
    if (targetHwdec == 'no') {
      await _reapplySoftwareDecodeOverrides(platform);
    } else {
      final isMobile = !kIsWeb && (Platform.isAndroid || Platform.isIOS);
      await platform.setProperty('vd-lavc-threads', isMobile ? '2' : '0');
      await platform.setProperty('hwdec', targetHwdec);
    }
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
