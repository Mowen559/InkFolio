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
  final int thrashCountThreshold;
  final Duration switchCooldown;
  final Duration startupTimeout;
  final Duration cloudStartupTimeout;
  final Duration p2pStartupTimeout;
  final Duration p2pHardStallThreshold;

  bool _isP2pStream = false;
  bool _isCloudStream = false;
  DateTime? _bufferingStartedAt;
  DateTime? _startupStallStartedAt;
  Duration _positionAtBufferStart = Duration.zero;
  Duration _positionAtStartupStart = Duration.zero;
  final List<DateTime> _recentStallOnsets = [];
  DateTime? _episodeStartedAt;
  DateTime? _lastRecoveryAt;
  bool _wasBuffering = false;

  PlayerStallWatchdog({
    this.hardStallThreshold = const Duration(milliseconds: 6500),
    this.thrashWindow = const Duration(seconds: 25),
    this.thrashCountThreshold = 3,
    this.switchCooldown = const Duration(seconds: 8),
    this.startupTimeout = const Duration(seconds: 18),
    this.cloudStartupTimeout = const Duration(seconds: 45),
    this.p2pStartupTimeout = const Duration(seconds: 90),
    this.p2pHardStallThreshold = const Duration(seconds: 30),
  });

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

  void setStreamMode({required bool isP2pStream, bool isCloudStream = false}) {
    _isP2pStream = isP2pStream;
    _isCloudStream = isCloudStream;
  }

  Duration get _effectiveStartupTimeout =>
      _isP2pStream ? p2pStartupTimeout : (_isCloudStream ? cloudStartupTimeout : startupTimeout);
  Duration get _effectiveHardStallThreshold =>
      _isP2pStream ? p2pHardStallThreshold : (_isCloudStream ? const Duration(seconds: 15) : hardStallThreshold);

  void resetForNewEpisode([DateTime? now]) {
    _bufferingStartedAt = null;
    _startupStallStartedAt = null;
    _positionAtBufferStart = Duration.zero;
    _positionAtStartupStart = Duration.zero;
    _recentStallOnsets.clear();
    _episodeStartedAt = now ?? DateTime.now();
    _lastRecoveryAt = null;
    _wasBuffering = false;
  }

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
    DateTime? now,
  }) {
    final ts = now ?? DateTime.now();
    _episodeStartedAt ??= ts;

    if (hasRenderedFirstFrame) {
      _startupStallStartedAt = null;
    }

    if (_lastRecoveryAt != null && ts.difference(_lastRecoveryAt!) < switchCooldown) {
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

    if (!isInitialized || !isPlaying || isResolving || isRecovering || isSeeking) {
      _bufferingStartedAt = null;
      _wasBuffering = false;
      return StallRecoveryAction.none;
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
      if (hasRenderedFirstFrame && ts.difference(_episodeStartedAt!) >= const Duration(seconds: 3)) {
        _recentStallOnsets.removeWhere((t) => ts.difference(t) > thrashWindow);
        _recentStallOnsets.add(ts);
        if (_recentStallOnsets.length >= thrashCountThreshold) {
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
