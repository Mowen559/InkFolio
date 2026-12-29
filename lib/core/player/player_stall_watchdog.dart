import 'dart:collection';
import 'package:flutter/foundation.dart';
import '../router/hiker_action_parser.dart';
import 'm3u8_quality_service.dart';

enum StallRecoveryAction {
  none,
  hardStallFailover,
  thrashFailover,
}

/// 播放器弱网波动抗卡顿看门狗 (PlayerStallWatchdog)
///
/// 监测三类由上游 CDN 限速或起播建连死等引发的卡顿并驱动无感切线/降码率自愈：
/// 1. 起播首帧超时（等待首帧阶段超时即强切备用源，避免无限「正在加载...」）；
/// 2. 持续死卡缓冲（单次缓冲停滞 >= 6.5s 且播放进度未推进）；
/// 3. 频繁抽搐卡顿（起播稳态后 25s 滑动窗口内发生 >= 3 次缓冲中断）。
class PlayerStallWatchdog {
  final Duration hardStallThreshold;
  final Duration thrashWindow;
  final Duration thrashProgressResetThreshold;
  final int thrashCountThreshold;
  final Duration switchCooldown;
  final Duration startupTimeout;
  final Duration cloudStartupTimeout;
  final Duration p2pStartupTimeout;
  final Duration p2pHardStallThreshold;
  final Duration liveStartupTimeout;
  final Duration liveHardStallThreshold;
  final Duration liveThrashWindow;
  final int liveThrashCountThreshold;
  final Duration surfaceRebindGrace;

  static const int _maxConfirmedLiveUrls = 64;
  static final LinkedHashSet<String> _confirmedLiveUrls = LinkedHashSet<String>();

  bool _isP2pStream = false;
  bool _isCloudStream = false;
  bool _isLiveStream = false;
  DateTime? _bufferingStartedAt;
  DateTime? _startupStallStartedAt;
  DateTime? _surfaceRebindGraceUntil;
  DateTime? _lastSyncedRebindAt;
  Duration _positionAtThrashStart = Duration.zero;
  Duration _positionAtBufferStart = Duration.zero;
  Duration _positionAtStartupStart = Duration.zero;
  final List<DateTime> _recentStallOnsets = [];
  DateTime? _episodeStartedAt;
  DateTime? _firstFrameRenderedAt;
  DateTime? _lastRecoveryAt;
  bool _wasBuffering = false;
  bool _recoveryExhausted = false;

  PlayerStallWatchdog({
    this.hardStallThreshold = const Duration(milliseconds: 6500),
    this.thrashWindow = const Duration(seconds: 25),
    this.thrashProgressResetThreshold = const Duration(milliseconds: 2500),
    this.thrashCountThreshold = 3,
    this.switchCooldown = const Duration(seconds: 8),
    this.startupTimeout = const Duration(seconds: 18),
    this.cloudStartupTimeout = const Duration(seconds: 45),
    this.p2pStartupTimeout = const Duration(seconds: 90),
    this.p2pHardStallThreshold = const Duration(seconds: 30),
    this.liveStartupTimeout = const Duration(seconds: 22),
    this.liveHardStallThreshold = const Duration(seconds: 12),
    this.liveThrashWindow = const Duration(seconds: 35),
    this.liveThrashCountThreshold = 5,
    this.surfaceRebindGrace = const Duration(seconds: 4),
  });

  static String _normalizeLiveKey(String rawUrl) {
    final clean = HikerActionParser.extractUrlAndHeaders(rawUrl).url.trim();
    final uri = Uri.tryParse(clean);
    if (uri != null &&
        (uri.host == '127.0.0.1' || uri.host == 'localhost') &&
        uri.path == '/proxy') {
      final inner = uri.queryParameters['url']?.trim();
      if (inner != null && inner.isNotEmpty) return inner;
    }
    return clean;
  }

  /// 登记经由代理/解复用确认的直播流（如无 #EXT-X-ENDLIST 的 M3U8）
  static void markConfirmedLiveUrl(String rawUrl) {
    final key = _normalizeLiveKey(rawUrl);
    if (key.isEmpty) return;
    _confirmedLiveUrls.remove(key);
    _confirmedLiveUrls.add(key);
    while (_confirmedLiveUrls.length > _maxConfirmedLiveUrls) {
      _confirmedLiveUrls.remove(_confirmedLiveUrls.first);
    }
  }

  static bool isConfirmedLiveUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return false;
    return _confirmedLiveUrls.contains(_normalizeLiveKey(rawUrl));
  }

  @visibleForTesting
  static void clearConfirmedLiveUrlsForTesting() => _confirmedLiveUrls.clear();

  /// 基于通用协议与路径特征识别直播流（不绑定任何特定规则名称）
  static bool isLikelyLiveUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return false;
    if (isConfirmedLiveUrl(rawUrl)) return true;
    final clean = _normalizeLiveKey(rawUrl).toLowerCase();
    if (clean.startsWith('rtmp://') ||
        clean.startsWith('rtsp://') ||
        clean.startsWith('udp://') ||
        clean.startsWith('rtp://') ||
        clean.startsWith('srt://') ||
        clean.startsWith('mms://')) {
      return true;
    }
    if (clean.contains('#live#')) return true;
    final uri = Uri.tryParse(clean);
    final path = uri?.path.toLowerCase() ?? clean;
    final query = uri?.query.toLowerCase() ?? '';
    if (path.contains('/live/') ||
        path.contains('/pltv/') ||
        path.contains('/tvod/') ||
        query.contains('live=1') ||
        query.contains('is_live=1')) {
      return true;
    }
    return false;
  }

  /// 识别本地 Torrest / rqbit P2P 边下边播流，放宽首帧与中途分片拉取等待阈值
  static bool isLocalTorrentStreamUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl.trim());
    if (uri == null) return false;
    final host = uri.host.trim().toLowerCase();
    final isLocalHost = host == '127.0.0.1' ||
        host == 'localhost' ||
        host == '::1' ||
        host.startsWith('192.168.') ||
        host.startsWith('10.');
    final path = uri.path.toLowerCase();
    return isLocalHost && path.contains('/torrents/') && (path.contains('/serve') || path.contains('/stream'));
  }

  bool get isLiveStream => _isLiveStream;

  void setStreamMode({
    required bool isP2pStream,
    bool isCloudStream = false,
    bool isLiveStream = false,
  }) {
    _isP2pStream = isP2pStream;
    _isCloudStream = isCloudStream;
    _isLiveStream = isLiveStream;
  }

  void markLiveStream([bool isLive = true]) => _isLiveStream = isLive;

  Duration get _effectiveStartupTimeout => _isP2pStream
      ? p2pStartupTimeout
      : (_isCloudStream ? cloudStartupTimeout : (_isLiveStream ? liveStartupTimeout : startupTimeout));
  Duration get _effectiveHardStallThreshold => _isP2pStream
      ? p2pHardStallThreshold
      : (_isCloudStream
          ? const Duration(seconds: 15)
          : (_isLiveStream ? liveHardStallThreshold : hardStallThreshold));
  Duration get _effectiveThrashWindow => _isLiveStream ? liveThrashWindow : thrashWindow;
  int get _effectiveThrashCountThreshold =>
      _isLiveStream ? liveThrashCountThreshold : thrashCountThreshold;

  void resetForNewEpisode([DateTime? now]) {
    _isP2pStream = false;
    _isCloudStream = false;
    _isLiveStream = false;
    _bufferingStartedAt = null;
    _startupStallStartedAt = null;
    _surfaceRebindGraceUntil = null;
    _lastSyncedRebindAt = null;
    _positionAtBufferStart = Duration.zero;
    _positionAtStartupStart = Duration.zero;
    _recentStallOnsets.clear();
    _episodeStartedAt = now ?? DateTime.now();
    _firstFrameRenderedAt = null;
    _lastRecoveryAt = null;
    _wasBuffering = false;
    _recoveryExhausted = false;
  }

  void clearBufferingEvidence() {
    _bufferingStartedAt = null;
    _startupStallStartedAt = null;
    _recentStallOnsets.clear();
    _wasBuffering = false;
  }

  void notifySurfaceRebind([DateTime? now]) {
    final ts = now ?? DateTime.now();
    _surfaceRebindGraceUntil = ts.add(surfaceRebindGrace);
    clearBufferingEvidence();
  }

  void syncExternalRebindTimestamp(DateTime? rebindAt, {DateTime? now}) {
    if (rebindAt == null || rebindAt == _lastSyncedRebindAt) return;
    _lastSyncedRebindAt = rebindAt;
    final ts = now ?? DateTime.now();
    final until = rebindAt.add(surfaceRebindGrace);
    if (until.isAfter(ts)) {
      _surfaceRebindGraceUntil = until;
      clearBufferingEvidence();
    }
  }

  bool isInSurfaceRebindGrace([DateTime? now]) {
    final until = _surfaceRebindGraceUntil;
    if (until == null) return false;
    final ts = now ?? DateTime.now();
    if (ts.isBefore(until)) return true;
    _surfaceRebindGraceUntil = null;
    return false;
  }

  void markRecoveryExhausted() => _recoveryExhausted = true;
  void resetRecoveryExhausted() => _recoveryExhausted = false;

  void markRecoveryTriggered([DateTime? now]) {
    final ts = now ?? DateTime.now();
    _lastRecoveryAt = ts;
    _bufferingStartedAt = null;
    _startupStallStartedAt = null;
    _recentStallOnsets.clear();
    _wasBuffering = false;
  }

  StallRecoveryAction evaluate({
    required bool isBuffering,
    required bool isPlaying,
    required bool isInitialized,
    required bool hasRenderedFirstFrame,
    required bool isResolving,
    required bool isRecovering,
    required bool isSeeking,
    required Duration position,
    bool? isLiveStream,
    DateTime? now,
  }) {
    if (isLiveStream == true) _isLiveStream = true;
    final ts = now ?? DateTime.now();
    _episodeStartedAt ??= ts;

    if (hasRenderedFirstFrame) {
      _startupStallStartedAt = null;
      _firstFrameRenderedAt ??= ts;
    }

    if (_lastRecoveryAt != null && ts.difference(_lastRecoveryAt!) < switchCooldown) {
      return StallRecoveryAction.none;
    }

    if (isInSurfaceRebindGrace(ts)) {
      clearBufferingEvidence();
      return StallRecoveryAction.none;
    }

    if (!hasRenderedFirstFrame) {
      _bufferingStartedAt = null;
      _wasBuffering = false;
      if (isResolving || isRecovering || isSeeking) {
        if (isResolving) _startupStallStartedAt = null;
        return StallRecoveryAction.none;
      }
      if (_startupStallStartedAt == null) {
        _startupStallStartedAt = ts;
        _positionAtStartupStart = position;
      } else if ((position - _positionAtStartupStart).inMilliseconds.abs() > 600) {
        _startupStallStartedAt = ts;
        _positionAtStartupStart = position;
      } else if (ts.difference(_startupStallStartedAt!) >= _effectiveStartupTimeout) {
        return StallRecoveryAction.hardStallFailover;
      }
      return StallRecoveryAction.none;
    }
    _startupStallStartedAt = null;

    if (_recoveryExhausted && hasRenderedFirstFrame) {
      _bufferingStartedAt = null;
      _wasBuffering = false;
      return StallRecoveryAction.none;
    }

    if (!isInitialized || !isPlaying || isResolving || isRecovering || isSeeking) {
      clearBufferingEvidence();
      return StallRecoveryAction.none;
    }

    if (_recentStallOnsets.isNotEmpty) {
      final netAdvance = position - _positionAtThrashStart;
      // 仅当净推进达到健康流畅步长 (>=2.5s) 或发生回跳 Seek 时才清空抽搐窗口；
      // 防止弱网“播 300ms → 卡 2s → 播 300ms → 卡 2s”微步推进把窗口反复归零
      if (netAdvance.isNegative || netAdvance >= thrashProgressResetThreshold) {
        _recentStallOnsets.clear();
      }
    }
    if (!isBuffering) {
      _bufferingStartedAt = null;
      _wasBuffering = false;
      return StallRecoveryAction.none;
    }

    if (!_wasBuffering) {
      _wasBuffering = true;
      _bufferingStartedAt = ts;
      _positionAtBufferStart = position;

      // 首帧解码满 3s 后的中途再缓冲计入抽搐窗口
      final firstFrameAnchor = _firstFrameRenderedAt ?? _episodeStartedAt!;
      if (hasRenderedFirstFrame && ts.difference(firstFrameAnchor) >= const Duration(seconds: 3)) {
        final window = _effectiveThrashWindow;
        _recentStallOnsets.removeWhere((t) => ts.difference(t) > window);
        if (_recentStallOnsets.isEmpty) _positionAtThrashStart = position;
        _recentStallOnsets.add(ts);
        if (_recentStallOnsets.length >= _effectiveThrashCountThreshold &&
            ts.difference(_recentStallOnsets.first) >= _effectiveHardStallThreshold) {
          return StallRecoveryAction.thrashFailover;
        }
      }
      return StallRecoveryAction.none;
    }

    // 若底层进度已实质推进 (> 600ms)，刷新缓冲计时起点
    if ((position - _positionAtBufferStart).inMilliseconds.abs() > 600) {
      _bufferingStartedAt = ts;
      _positionAtBufferStart = position;
      return StallRecoveryAction.none;
    }

    if (_bufferingStartedAt != null && ts.difference(_bufferingStartedAt!) >= _effectiveHardStallThreshold) {
      return StallRecoveryAction.hardStallFailover;
    }
    return StallRecoveryAction.none;
  }

  /// 在同源多清晰度轨道池中挑选比当前轨道低一档码率/清晰度的平滑降级轨（如 4K -> 1080P -> 720P）
  static M3u8Track? pickLowerBitrateTrack({
    required List<M3u8Track> tracks,
    required M3u8Track? currentTrack,
    Set<String> failedUrls = const {},
  }) {
    if (tracks.length < 2 || currentTrack == null) return null;
    String norm(String u) => HikerActionParser.extractUrlAndHeaders(u).url.trim();
    final curUrl = norm(currentTrack.url);
    final curTier = PlayerQualityMemory.qualityTierRank(PlayerQualityMemory.detectTrackQuality(currentTrack));
    final normalizedFails = failedUrls.map(norm).toSet();

    final candidates = tracks.where((t) {
      final u = norm(t.url);
      if (u.isEmpty || u == curUrl || failedUrls.contains(t.url) || normalizedFails.contains(u)) {
        return false;
      }
      final tier = PlayerQualityMemory.qualityTierRank(PlayerQualityMemory.detectTrackQuality(t));
      if (curTier > 1 && tier > 0 && tier < curTier) return true;
      if (currentTrack.bandwidth > 0 && t.bandwidth > 0 && t.bandwidth < currentTrack.bandwidth) return true;
      return false;
    }).toList();

    if (candidates.isEmpty) return null;
    candidates.sort((a, b) {
      final tb = PlayerQualityMemory.qualityTierRank(PlayerQualityMemory.detectTrackQuality(b));
      final ta = PlayerQualityMemory.qualityTierRank(PlayerQualityMemory.detectTrackQuality(a));
      return tb != ta ? tb.compareTo(ta) : b.bandwidth.compareTo(a.bandwidth);
    });
    return candidates.first;
  }
}
