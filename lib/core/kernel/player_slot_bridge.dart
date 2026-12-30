import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'capture_frame_processor.dart';

/// 向 `player.*` 插槽提供的脱敏只读播放上下文快照
///
/// 安全红线：严禁携带 `playUrl`、`headers`、`Cookie` 等私密鉴权信息。
@immutable
class PlayerSlotContextSnapshot {
  final String mediaType;
  final String title;
  final String seriesTitle;
  final String episodeTitle;
  final String year;
  final String coverUrl;
  final String detailUrl;
  final String artist;
  final String album;
  final Map<String, String> externalIds;
  final int positionMs;
  final int durationMs;
  final int? lastSeekFromMs;
  final bool paused;
  final double playbackRate;
  final bool fullscreen;
  final String ruleTitle;
  final String lyricText;
  final String nextLyricText;
  final int lyricIndex;
  final String dominantColor;

  const PlayerSlotContextSnapshot({
    this.mediaType = 'video',
    this.title = '',
    this.seriesTitle = '',
    this.episodeTitle = '',
    this.year = '',
    this.coverUrl = '',
    this.detailUrl = '',
    this.artist = '',
    this.album = '',
    this.externalIds = const {},
    this.positionMs = 0,
    this.durationMs = 0,
    this.lastSeekFromMs,
    this.paused = true,
    this.playbackRate = 1.0,
    this.fullscreen = false,
    this.ruleTitle = '',
    this.lyricText = '',
    this.nextLyricText = '',
    this.lyricIndex = -1,
    this.dominantColor = '',
  });

  /// 媒体身份键：仅在影片/剧集/曲目切换时变化，纯播放进度跳动保持不变。
  String get mediaIdentityKey =>
      '$mediaType|$seriesTitle|$title|$episodeTitle|$artist|$detailUrl';

  Map<String, dynamic> toJson() => {
        'mediaType': mediaType,
        'title': title,
        'seriesTitle': seriesTitle,
        'episodeTitle': episodeTitle,
        'year': year,
        'coverUrl': coverUrl,
        'detailUrl': detailUrl,
        'artist': artist,
        'album': album,
        'externalIds': Map<String, String>.from(externalIds),
        'positionMs': positionMs,
        'durationMs': durationMs,
        if (lastSeekFromMs != null) 'lastSeekFromMs': lastSeekFromMs,
        'paused': paused,
        'playbackRate': playbackRate,
        'fullscreen': fullscreen,
        'ruleTitle': ruleTitle,
        if (lyricText.isNotEmpty) 'lyricText': lyricText,
        if (nextLyricText.isNotEmpty) 'nextLyricText': nextLyricText,
        if (lyricIndex >= 0) 'lyricIndex': lyricIndex,
        if (dominantColor.isNotEmpty) 'dominantColor': dominantColor,
      };
}

typedef PlayerSlotCommandHandler = Future<bool> Function(
  String command,
  Map<String, dynamic> payload,
);

typedef PlayerSlotFrameCapturer = Future<Uint8List?> Function({
  String format,
});

typedef PlayerSlotCapabilitiesProvider = Map<String, dynamic> Function();

typedef PlayerSlotConfigApplier = Future<({
  bool ok,
  String message,
  Map<String, dynamic> applied,
  List<String> rejected,
})> Function(Map<String, dynamic> patch);

/// 播放器插槽受控上下文桥（节流只读脱敏快照 + token 所有权守卫 + 白名单控制命令）
class PlayerSlotBridge {
  PlayerSlotBridge._();
  static final PlayerSlotBridge instance = PlayerSlotBridge._();

  static const Set<String> allowedCommands = {
    'play',
    'pause',
    'seek',
    'seekBack',
    'seekStep',
    'next',
    'previous',
    'sendDanmaku',
    'setSpeed',
  };

  static const Set<String> allowedCaptureFormats = {
    'image/jpeg',
    'image/png',
  };

  static const Set<String> allowedLoopModes = {
    'sequence',
    'listLoop',
    'singleLoop',
    'shuffle',
  };

  static const Set<String> allowedReaderThemes = {
    'parchment',
    'green',
    'white',
    'dark',
  };

  static const Set<String> allowedReadingModes = {
    'scroll',
    'flip',
  };

  static const Set<String> allowedHwdecModes = {
    'auto',
    'auto-copy',
    'mediacodec',
    'mediacodec-copy',
    'd3d11va',
    'videotoolbox',
    'no',
  };

  static const Set<String> allowedConfigureKeys = {
    'hwdec',
    'audioDelayMs',
    'subtitleDelayMs',
    'volume',
    'muted',
    'playbackRate',
    'audioTrack',
    'subtitleTrack',
    'aspectMode',
    'overlayHidden',
    'loopMode',
    'sleepTimerMinutes',
    'stopAfterChapters',
    'eqPreset',
    'pitchRate',
    'lyricOffsetDeltaMs',
    'fontSize',
    'readerTheme',
    'pageFlipMode',
    'readingMode',
  };

  static const int maxCapturedFrameBytes = 1024 * 1024;
  static const int minCaptureIntervalMs = 500;

  final ValueNotifier<PlayerSlotContextSnapshot> snapshotNotifier =
      ValueNotifier<PlayerSlotContextSnapshot>(const PlayerSlotContextSnapshot());

  PlayerSlotCommandHandler? _activeHandler;
  PlayerSlotFrameCapturer? _activeCapturer;
  PlayerSlotCapabilitiesProvider? _activeCapsProvider;
  PlayerSlotConfigApplier? _activeConfigApplier;
  int _nextToken = 1;
  int? _activeToken;
  DateTime _lastPush = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastCaptureAt = DateTime.fromMillisecondsSinceEpoch(0);
  int? _lastSeekFromMs;

  int? get lastSeekFromMs => _lastSeekFromMs;

  void recordSeekFrom(int? fromMs) {
    _lastSeekFromMs = (fromMs != null && fromMs >= 0) ? fromMs : null;
  }

  /// 绑定当前活跃播放器命令处理器与可选能力回调，返回所有权 `token`（防重叠切页误清）
  int attachHandler(
    PlayerSlotCommandHandler handler, {
    PlayerSlotFrameCapturer? frameCapturer,
    PlayerSlotCapabilitiesProvider? capabilitiesProvider,
    PlayerSlotConfigApplier? configApplier,
  }) {
    final token = _nextToken++;
    _activeHandler = handler;
    _activeCapturer = frameCapturer;
    _activeCapsProvider = capabilitiesProvider;
    _activeConfigApplier = configApplier;
    _activeToken = token;
    return token;
  }

  /// 仅当 `token` 与当前活跃句柄一致时才清空处理器，杜绝旧引擎 `dispose` 误清新引擎
  void detachHandler(int? token) {
    if (token == null || _activeToken != token) return;
    _activeHandler = null;
    _activeCapturer = null;
    _activeCapsProvider = null;
    _activeConfigApplier = null;
    _activeToken = null;
  }

  /// 按 ~4Hz 节流广播脱敏播放快照；媒体身份变化或歌词行切换时自动立即推送
  void publishSnapshot(PlayerSlotContextSnapshot snap, {bool force = false}) {
    final prev = snapshotNotifier.value;
    final identityChanged = prev.mediaIdentityKey != snap.mediaIdentityKey;
    if (identityChanged) {
      _lastSeekFromMs = snap.lastSeekFromMs;
    } else if (snap.lastSeekFromMs != null) {
      _lastSeekFromMs = snap.lastSeekFromMs;
    } else if (prev.durationMs > 0 &&
        (snap.positionMs - prev.positionMs).abs() > 3000) {
      _lastSeekFromMs = prev.positionMs;
    }
    final lyricChanged = prev.lyricIndex != snap.lyricIndex || prev.lyricText != snap.lyricText;
    final now = DateTime.now();
    if (!force &&
        !identityChanged &&
        !lyricChanged &&
        now.difference(_lastPush).inMilliseconds < 250) {
      return;
    }
    _lastPush = now;
    snapshotNotifier.value = PlayerSlotContextSnapshot(
      mediaType: snap.mediaType,
      title: snap.title,
      seriesTitle: snap.seriesTitle,
      episodeTitle: snap.episodeTitle,
      year: snap.year,
      coverUrl: snap.coverUrl,
      detailUrl: snap.detailUrl,
      artist: snap.artist,
      album: snap.album,
      externalIds: snap.externalIds,
      positionMs: snap.positionMs,
      durationMs: snap.durationMs,
      lastSeekFromMs: _lastSeekFromMs,
      paused: snap.paused,
      playbackRate: snap.playbackRate,
      fullscreen: snap.fullscreen,
      ruleTitle: snap.ruleTitle,
      lyricText: snap.lyricText,
      nextLyricText: snap.nextLyricText,
      lyricIndex: snap.lyricIndex,
      dominantColor: snap.dominantColor,
    );
  }

  /// 执行来自插槽的受控命令（校验 `player.control` 权限与白名单）
  Future<({bool ok, String message})> dispatchCommand({
    required String command,
    required List<String> grantedPermissions,
    Map<String, dynamic> payload = const {},
  }) async {
    final cleanCmd = command.trim();
    if (!grantedPermissions.contains('player.control')) {
      return (ok: false, message: '未授权 player.control 权限');
    }
    if (!allowedCommands.contains(cleanCmd)) {
      return (ok: false, message: '命令不在白名单内: $cleanCmd');
    }
    final handler = _activeHandler;
    if (handler == null) {
      return (ok: false, message: '当前没有活跃播放器会话');
    }
    final ok = await handler(cleanCmd, payload);
    return (ok: ok, message: ok ? 'ok' : '命令执行被播放器拒绝');
  }

  /// 受控抓取当前活跃视频播放器单帧（需 `player.capture` 权限，支持 `maxWidth`/`quality` 真缩放，上限 1 MiB，不含敏感播放地址）
  Future<({bool ok, String message, Map<String, dynamic>? data})> captureFrame({
    required List<String> grantedPermissions,
    String format = 'image/jpeg',
    int timeoutMs = 3000,
    int? maxWidth,
    int quality = 80,
  }) async {
    if (!grantedPermissions.contains('player.capture')) {
      return (ok: false, message: '未授权 player.capture 权限', data: null);
    }
    final normalized = format.trim().toLowerCase().isEmpty
        ? 'image/jpeg'
        : format.trim().toLowerCase();
    if (!allowedCaptureFormats.contains(normalized)) {
      return (ok: false, message: '不支持的抓帧格式: $normalized', data: null);
    }
    final capturer = _activeCapturer;
    if (capturer == null) {
      return (ok: false, message: '当前没有支持视频抓帧的活跃播放器会话', data: null);
    }
    final now = DateTime.now();
    if (now.difference(_lastCaptureAt).inMilliseconds < minCaptureIntervalMs) {
      return (ok: false, message: '抓帧调用过于频繁（最小间隔 ${minCaptureIntervalMs}ms）', data: null);
    }
    _lastCaptureAt = now;
    try {
      final rawBytes = await capturer(format: normalized).timeout(
        Duration(milliseconds: timeoutMs.clamp(500, 8000)),
      );
      if (rawBytes == null || rawBytes.isEmpty) {
        return (ok: false, message: '抓帧返回为空', data: null);
      }
      var finalBytes = rawBytes;
      var finalMime = normalized;
      int? width;
      int? height;
      var resized = false;
      if (rawBytes.length > maxCapturedFrameBytes || maxWidth != null) {
        final processed = await compute(downscaleCapturedFrame, {
          'bytes': rawBytes,
          'format': normalized,
          'maxWidth': (maxWidth ?? 960).clamp(160, 1920),
          'quality': quality.clamp(30, 95),
          'maxBytes': maxCapturedFrameBytes,
        });
        finalBytes = processed['bytes'] as Uint8List;
        finalMime = processed['mimeType'] as String;
        final w = processed['width'] as int;
        final h = processed['height'] as int;
        if (w > 0) width = w;
        if (h > 0) height = h;
        resized = processed['resized'] == true;
      }
      if (finalBytes.length > maxCapturedFrameBytes) {
        return (ok: false, message: '抓帧结果超过 1MB 安全上限', data: null);
      }
      return (
        ok: true,
        message: 'ok',
        data: {
          'mimeType': finalMime,
          'byteLength': finalBytes.length,
          if (width != null) 'width': width,
          if (height != null) 'height': height,
          'resized': resized,
          'base64': base64Encode(finalBytes),
          'positionMs': snapshotNotifier.value.positionMs,
        },
      );
    } catch (e) {
      return (ok: false, message: '抓帧失败: $e', data: null);
    }
  }

  /// 读取当前活跃播放器脱敏能力清单（需 `player.read` 权限，不含敏感流 URL/Headers）
  ({bool ok, String message, Map<String, dynamic>? data}) getCapabilities({
    required List<String> grantedPermissions,
  }) {
    if (!grantedPermissions.contains('player.read')) {
      return (ok: false, message: '未授权 player.read 权限', data: null);
    }
    final provider = _activeCapsProvider;
    if (provider == null) {
      return (ok: false, message: '当前没有暴露能力探针的活跃播放器会话', data: null);
    }
    return (
      ok: true,
      message: 'ok',
      data: {
        ...provider(),
        'canCaptureFrame': _activeCapturer != null,
        'allowedConfigureKeys': allowedConfigureKeys.toList()..sort(),
        'allowedHwdecModes': allowedHwdecModes.toList()..sort(),
      },
    );
  }

  /// 校验并应用白名单播放器配置补丁（需 `player.configure` 权限，严禁透传任意 mpv 属性）
  Future<({bool ok, String message, Map<String, dynamic> data})> configure({
    required List<String> grantedPermissions,
    required Map<String, dynamic> patch,
  }) async {
    if (!grantedPermissions.contains('player.configure')) {
      return (ok: false, message: '未授权 player.configure 权限', data: const <String, dynamic>{});
    }
    final applier = _activeConfigApplier;
    if (applier == null) {
      return (ok: false, message: '当前没有支持配置的活跃播放器会话', data: const <String, dynamic>{});
    }
    final sanitized = <String, dynamic>{};
    final rejected = <String>[];
    for (final entry in patch.entries) {
      final k = entry.key.trim();
      final v = entry.value;
      if (!allowedConfigureKeys.contains(k)) {
        rejected.add(k);
        continue;
      }
      final valid = _validateConfigValue(k, v);
      if (valid == null) {
        rejected.add(k);
      } else {
        sanitized[k] = valid;
      }
    }
    if (sanitized.isEmpty) {
      return (
        ok: false,
        message: '无合法配置项可应用',
        data: {'applied': const <String, dynamic>{}, 'rejected': rejected},
      );
    }
    final res = await applier(sanitized);
    final mergedRejected = [...rejected, ...res.rejected];
    return (
      ok: res.ok,
      message: res.message,
      data: {'applied': res.applied, 'rejected': mergedRejected},
    );
  }

  static dynamic _validateConfigValue(String key, dynamic val) {
    switch (key) {
      case 'hwdec':
        final s = '${val ?? ''}'.trim().toLowerCase();
        return allowedHwdecModes.contains(s) ? s : null;
      case 'volume':
        final n = double.tryParse('${val ?? ''}');
        return (n != null && n.isFinite && n >= 0 && n <= 100) ? n : null;
      case 'playbackRate':
        final n = double.tryParse('${val ?? ''}');
        return (n != null && n.isFinite && n >= 0.25 && n <= 4.0) ? n : null;
      case 'audioDelayMs':
      case 'subtitleDelayMs':
        final n = int.tryParse('${val ?? ''}');
        return (n != null && n >= -5000 && n <= 5000) ? n : null;
      case 'muted':
      case 'overlayHidden':
      case 'pageFlipMode':
        return val is bool ? val : null;
      case 'fontSize':
        final n = double.tryParse('${val ?? ''}');
        return (n != null && n.isFinite && n >= 12.0 && n <= 36.0) ? n : null;
      case 'readerTheme':
        final s = '${val ?? ''}'.trim();
        return allowedReaderThemes.contains(s) ? s : null;
      case 'readingMode':
        final s = '${val ?? ''}'.trim();
        return allowedReadingModes.contains(s) ? s : null;
      case 'audioTrack':
      case 'subtitleTrack':
      case 'aspectMode':
      case 'eqPreset':
        final s = '${val ?? ''}'.trim();
        return s.isNotEmpty ? s : null;
      case 'loopMode':
        final s = '${val ?? ''}'.trim();
        return allowedLoopModes.contains(s) ? s : null;
      case 'sleepTimerMinutes':
        final n = int.tryParse('${val ?? ''}');
        return (n != null && n >= 0 && n <= 240) ? n : null;
      case 'stopAfterChapters':
        final n = int.tryParse('${val ?? ''}');
        return (n != null && n >= 0 && n <= 20) ? n : null;
      case 'pitchRate':
        final n = double.tryParse('${val ?? ''}');
        return (n != null && n.isFinite && n >= 0.50 && n <= 1.50) ? n : null;
      case 'lyricOffsetDeltaMs':
        final n = int.tryParse('${val ?? ''}');
        return (n != null && n >= -10000 && n <= 10000) ? n : null;
      default:
        return null;
    }
  }

  @visibleForTesting
  void resetForTest() {
    _activeHandler = null;
    _activeCapturer = null;
    _activeCapsProvider = null;
    _activeConfigApplier = null;
    _activeToken = null;
    _lastPush = DateTime.fromMillisecondsSinceEpoch(0);
    _lastCaptureAt = DateTime.fromMillisecondsSinceEpoch(0);
    snapshotNotifier.value = const PlayerSlotContextSnapshot();
  }
}
