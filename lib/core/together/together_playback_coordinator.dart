import 'dart:async';
import 'package:flutter/foundation.dart';
import '../player/audio_service.dart';
import 'together_models.dart';
import 'together_room_service.dart';

enum DriftCalibrationAction {
  none,
  rateCatchUp,
  seek,
}

class DriftCalibrationPlan {
  final DriftCalibrationAction action;
  final double playbackRate;
  final int? seekToMs;
  final bool? togglePlaying;

  const DriftCalibrationPlan({
    required this.action,
    this.playbackRate = 1.0,
    this.seekToMs,
    this.togglePlaying,
  });
}

class TogetherVideoStageHandle {
  final int token;
  final bool Function() isPlaying;
  final int Function() currentPositionMs;
  final Future<void> Function(Duration position) seek;
  final Future<void> Function() play;
  final Future<void> Function() pause;
  final Future<void> Function(double rate) setRate;
  final Future<void> Function(TogetherMediaItem media, Duration initialPosition) replaceInPlace;

  const TogetherVideoStageHandle({
    required this.token,
    required this.isPlaying,
    required this.currentPositionMs,
    required this.seek,
    required this.play,
    required this.pause,
    required this.setRate,
    required this.replaceInPlace,
  });
}

/// 端侧一起听/看中立播控同步协调器：维护防回跳窗口、分级漂移校准、音视频舞台联动与非房主只读拦截
class TogetherPlaybackCoordinator extends ChangeNotifier {
  static final TogetherPlaybackCoordinator instance = TogetherPlaybackCoordinator._internal();

  static const int seekHoldWindowMs = 2500;
  static const int ignoreDriftMs = 1500;
  static const int smoothDriftMaxMs = 4000;
  static const int hostHeartbeatMs = 1200;

  final TogetherRoomService? _customService;
  Timer? _syncTimer;
  TogetherVideoStageHandle? _videoHandle;
  bool _audioAttached = false;
  int _nextVideoToken = 1;

  int _appliedMediaSeq = 0;
  int _seekHoldUntilMs = 0;
  int _lastHostSyncSentAtMs = 0;
  bool _isSyncingRemote = false;

  String _lastAudioTrackUrl = '';
  bool _lastAudioPlaying = false;
  int _lastAudioPosMs = 0;

  void Function(TogetherMediaItem media, Duration initialPosition)? onOpenVideoStage;
  void Function()? onOpenAudioStage;

  TogetherPlaybackCoordinator._internal() : _customService = null;

  @visibleForTesting
  TogetherPlaybackCoordinator.forTesting({
    TogetherRoomService? roomService,
    this.onOpenVideoStage,
    this.onOpenAudioStage,
  }) : _customService = roomService;

  TogetherRoomService get _room => _customService ?? TogetherRoomService.instance;

  bool get isMemberControlLocked => _room.isMemberReadOnly && _room.followHost;
  String? get lastRoomNotice => _room.lastError;

  @visibleForTesting
  static DriftCalibrationPlan computeCalibration({
    required int targetPosMs,
    required int currentPosMs,
    required bool targetPlaying,
    required bool currentPlaying,
    required int nowMs,
    required int seekHoldUntilMs,
  }) {
    final playToggle = targetPlaying != currentPlaying ? targetPlaying : null;
    if (nowMs < seekHoldUntilMs) {
      return DriftCalibrationPlan(
        action: DriftCalibrationAction.none,
        playbackRate: 1.0,
        togglePlaying: playToggle,
      );
    }
    final drift = targetPosMs - currentPosMs;
    final absDrift = drift.abs();
    if (absDrift < ignoreDriftMs) {
      return DriftCalibrationPlan(
        action: DriftCalibrationAction.none,
        playbackRate: 1.0,
        togglePlaying: playToggle,
      );
    }
    if (absDrift < smoothDriftMaxMs && targetPlaying) {
      return DriftCalibrationPlan(
        action: DriftCalibrationAction.rateCatchUp,
        playbackRate: drift > 0 ? 1.15 : 0.85,
        togglePlaying: playToggle,
      );
    }
    return DriftCalibrationPlan(
      action: DriftCalibrationAction.seek,
      playbackRate: 1.0,
      seekToMs: targetPosMs < 0 ? 0 : targetPosMs,
      togglePlaying: playToggle,
    );
  }

  /// 选择非本地回环的共享直链（若主地址为 127.0.0.1 代理则回退备选上游源）
  static String pickShareableMediaUrl(List<String?> candidates) {
    String fallback = '';
    for (final raw in candidates) {
      final url = raw?.trim() ?? '';
      if (url.isEmpty) continue;
      if (fallback.isEmpty) fallback = url;
      if (!isLocalRelayUrl(url)) return url;
    }
    return fallback;
  }

  void ensureStarted() {
    _room.removeListener(_onRoomChanged);
    _room.addListener(_onRoomChanged);
    if (!_audioAttached && _customService == null) {
      _audioAttached = true;
      AudioService.instance.addListener(_onAudioServiceChanged);
    }
    if (_room.isInRoom) {
      _syncTimer ??= Timer.periodic(const Duration(milliseconds: 1000), (_) {
        unawaited(_onTick());
      });
    }
  }

  /// 同步当前音频快照到 TogetherRoomService，供就地一键建房自动携带，无需启动常驻定时器
  void syncAudioSnapshot([AudioService? audioService]) {
    final audio = audioService ?? AudioService.instance;
    final track = audio.currentTrack;
    if (track == null) return;
    _room.updateActiveRuleMedia(
      TogetherActiveRuleMedia(
        title: track.title,
        artist: track.artist,
        coverUrl: track.coverUrl,
        playUrl: track.url,
        mediaKind: 'AUDIO',
        headers: const {},
        ruleTitle: track.ruleTitle,
        seriesTitle: track.album,
        positionMs: audio.position.inMilliseconds,
        durationMs: audio.duration.inMilliseconds,
        isPlaying: audio.isPlaying,
      ),
    );
  }

  int registerVideoStage({
    required bool Function() isPlaying,
    required int Function() currentPositionMs,
    required Future<void> Function(Duration position) seek,
    required Future<void> Function() play,
    required Future<void> Function() pause,
    required Future<void> Function(double rate) setRate,
    required Future<void> Function(TogetherMediaItem media, Duration initialPosition) replaceInPlace,
  }) {
    ensureStarted();
    final token = _nextVideoToken++;
    _videoHandle = TogetherVideoStageHandle(
      token: token,
      isPlaying: isPlaying,
      currentPositionMs: currentPositionMs,
      seek: seek,
      play: play,
      pause: pause,
      setRate: setRate,
      replaceInPlace: replaceInPlace,
    );
    return token;
  }

  void unregisterVideoStage(int? token) {
    if (token == null) return;
    if (_videoHandle?.token == token) {
      _videoHandle = null;
      _room.updateActiveRuleMedia(null);
    }
  }

  void updateActiveVideoSnapshot({
    required String title,
    required String artist,
    required String playUrl,
    String? coverUrl,
    String? episodeTitle,
    int? episodeIndex,
    Map<String, String> headers = const {},
    String? ruleId,
    String? ruleTitle,
    String? seriesTitle,
    String? danmakuQuery,
    int positionMs = 0,
    int durationMs = 0,
    bool isPlaying = false,
  }) {
    if (playUrl.trim().isEmpty) return;
    final cleanSeries = (seriesTitle?.trim().isNotEmpty == true) ? seriesTitle!.trim() : artist.trim();
    final locator = ((ruleId?.trim().isNotEmpty == true || ruleTitle?.trim().isNotEmpty == true) && cleanSeries.isNotEmpty)
        ? RuleLocator(
            ruleId: ruleId?.trim() ?? '',
            ruleTitle: ruleTitle?.trim() ?? '',
            seriesTitle: cleanSeries,
            episodeIndex: episodeIndex,
            episodeTitle: episodeTitle,
            mediaKind: 'VIDEO',
          )
        : null;
    _room.updateActiveRuleMedia(
      TogetherActiveRuleMedia(
        title: title,
        artist: artist,
        coverUrl: coverUrl,
        playUrl: playUrl.trim(),
        mediaKind: 'VIDEO',
        episodeTitle: episodeTitle,
        episodeIndex: episodeIndex,
        headers: headers,
        ruleTitle: ruleTitle,
        seriesTitle: seriesTitle,
        danmakuQuery: danmakuQuery,
        positionMs: positionMs,
        durationMs: durationMs,
        isPlaying: isPlaying,
        ruleLocator: locator,
      ),
    );
  }

  void onHostLocalVideoEvent({
    required String action,
    required int positionMs,
    required bool playing,
  }) {
    if (!_room.isHost || _isSyncingRemote) return;
    final room = _room.currentRoom;
    if (room == null || room.roomType != TogetherRoomType.video) return;
    if (action == 'SEEK') {
      _seekHoldUntilMs = DateTime.now().millisecondsSinceEpoch + seekHoldWindowMs;
    }
    _lastHostSyncSentAtMs = DateTime.now().millisecondsSinceEpoch;
    unawaited(_room.hostPlayback(action: action, positionMs: positionMs, playing: playing));
  }

  void _onAudioServiceChanged() {
    final audio = AudioService.instance;
    final track = audio.currentTrack;
    syncAudioSnapshot(audio);

    if (!_room.isHost || _isSyncingRemote || _room.currentRoom?.roomType != TogetherRoomType.audio) {
      _lastAudioTrackUrl = track?.url ?? '';
      _lastAudioPlaying = audio.isPlaying;
      _lastAudioPosMs = audio.position.inMilliseconds;
      return;
    }

    final url = track?.url ?? '';
    final posMs = audio.position.inMilliseconds;
    final playing = audio.isPlaying;
    if (url.isNotEmpty && url != _lastAudioTrackUrl && !isLocalRelayUrl(url)) {
      _lastAudioTrackUrl = url;
      unawaited(_room.syncActiveMediaToRoom());
    } else if (playing != _lastAudioPlaying) {
      _lastAudioPlaying = playing;
      unawaited(_room.hostPlayback(
        action: playing ? 'PLAY' : 'PAUSE',
        positionMs: posMs,
        playing: playing,
      ));
    } else if ((posMs - _lastAudioPosMs).abs() >= 2500) {
      _seekHoldUntilMs = DateTime.now().millisecondsSinceEpoch + seekHoldWindowMs;
      unawaited(_room.hostPlayback(action: 'SEEK', positionMs: posMs, playing: playing));
    }
    _lastAudioPosMs = posMs;
  }

  void _onRoomChanged() {
    if (!_room.isInRoom) {
      _appliedMediaSeq = 0;
      _seekHoldUntilMs = 0;
      _syncTimer?.cancel();
      _syncTimer = null;
      notifyListeners();
      return;
    }
    _syncTimer ??= Timer.periodic(const Duration(milliseconds: 1000), (_) {
      unawaited(_onTick());
    });
    if (_room.followHost && (_room.isMemberReadOnly || _room.currentMedia?.sourceMode == 'LOCATOR_RESOLVED')) {
      unawaited(_applyMemberMediaSwitchIfNeeded());
    }
    notifyListeners();
  }

  /// 成员端直链失效（401/403/过期等）时自动触发本机同名规则二阶段解析并同步对齐房主进度
  Future<bool> handleMemberPlaybackError(String errorText) async {
    if (!_room.isMemberReadOnly || !_room.followHost) return false;
    final ok = await _room.tryResolveCurrentMediaViaRuleLocator(errorText: errorText);
    if (ok) {
      await _applyMemberMediaSwitchIfNeeded();
    }
    return ok;
  }

  Future<bool> openCurrentRoomMedia() async {
    final media = _room.currentMedia;
    if (media == null || (media.playUrl?.trim().isEmpty ?? true)) return false;
    await _launchOrReplaceMedia(media, Duration(milliseconds: _room.syncedPositionMs));
    return true;
  }

  Future<void> _applyMemberMediaSwitchIfNeeded() async {
    final media = _room.currentMedia;
    if (media == null || (media.playUrl?.trim().isEmpty ?? true)) return;
    if (_room.mediaSeq <= _appliedMediaSeq) return;
    _appliedMediaSeq = _room.mediaSeq;
    _seekHoldUntilMs = DateTime.now().millisecondsSinceEpoch + seekHoldWindowMs;
    await _launchOrReplaceMedia(media, Duration(milliseconds: _room.syncedPositionMs));
  }

  Future<void> _launchOrReplaceMedia(TogetherMediaItem media, Duration initialPos) async {
    final url = media.playUrl?.trim() ?? '';
    if (url.isEmpty) return;
    _isSyncingRemote = true;
    try {
      if (media.mediaKind == 'VIDEO' || _room.currentRoom?.roomType == TogetherRoomType.video) {
        if (_videoHandle != null) {
          await _videoHandle!.replaceInPlace(media, initialPos);
        } else {
          onOpenVideoStage?.call(media, initialPos);
        }
        return;
      }
      final track = AudioTrack(
        id: media.trackId.isNotEmpty ? media.trackId : url,
        title: media.title,
        artist: media.artist.isNotEmpty ? media.artist : (media.ruleTitle ?? '一起听'),
        album: media.seriesTitle,
        url: url,
        coverUrl: media.coverUrl,
        duration: media.duration > 0 ? Duration(seconds: media.duration) : null,
        ruleTitle: media.ruleTitle,
      );
      if (_customService == null) {
        await AudioService.instance.playTrack(track, initialPosition: initialPos);
        if (!_room.isPlaying) {
          await AudioService.instance.pause();
        }
        if (!AudioService.instance.isStageOpen) {
          onOpenAudioStage?.call();
        }
      }
    } finally {
      _isSyncingRemote = false;
    }
  }

  Future<void> _onTick() async {
    if (!_room.isInRoom) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (_room.isHost) {
      if (_room.currentRoom?.roomType == TogetherRoomType.video && _videoHandle != null) {
        if (_videoHandle!.isPlaying() && nowMs - _lastHostSyncSentAtMs >= hostHeartbeatMs) {
          _lastHostSyncSentAtMs = nowMs;
          await _room.hostPlayback(
            action: 'SYNC',
            positionMs: _videoHandle!.currentPositionMs(),
            playing: true,
          );
        }
      } else if (_room.currentRoom?.roomType == TogetherRoomType.audio && _customService == null) {
        final audio = AudioService.instance;
        if (audio.isPlaying && nowMs - _lastHostSyncSentAtMs >= hostHeartbeatMs) {
          _lastHostSyncSentAtMs = nowMs;
          await _room.hostPlayback(
            action: 'SYNC',
            positionMs: audio.position.inMilliseconds,
            playing: true,
          );
        }
      }
      return;
    }
    if (!_room.followHost) return;
    await reconcileMemberPlayback(nowMs: nowMs);
  }

  @visibleForTesting
  Future<void> reconcileMemberPlayback({int? nowMs}) async {
    if (!_room.isMemberReadOnly || !_room.followHost) return;
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final elapsedSinceSync = (_room.isPlaying && _room.lastStateSyncAtMs > 0)
        ? (now - _room.lastStateSyncAtMs).clamp(0, 5000)
        : 0;
    final targetPosMs = _room.syncedPositionMs + elapsedSinceSync;

    if (_room.currentRoom?.roomType == TogetherRoomType.video) {
      final handle = _videoHandle;
      if (handle == null) return;
      final plan = computeCalibration(
        targetPosMs: targetPosMs,
        currentPosMs: handle.currentPositionMs(),
        targetPlaying: _room.isPlaying,
        currentPlaying: handle.isPlaying(),
        nowMs: now,
        seekHoldUntilMs: _seekHoldUntilMs,
      );
      await _executeVideoPlan(handle, plan, now);
      return;
    }

    if (_customService != null) return;
    final audio = AudioService.instance;
    if (audio.currentTrack == null) return;
    final plan = computeCalibration(
      targetPosMs: targetPosMs,
      currentPosMs: audio.position.inMilliseconds,
      targetPlaying: _room.isPlaying,
      currentPlaying: audio.isPlaying,
      nowMs: now,
      seekHoldUntilMs: _seekHoldUntilMs,
    );
    _isSyncingRemote = true;
    try {
      if (plan.togglePlaying == true) {
        await audio.resume();
      } else if (plan.togglePlaying == false) {
        await audio.pause();
      }
      if ((audio.playbackRate - plan.playbackRate).abs() > 0.02) {
        await audio.setPlaybackRate(plan.playbackRate);
      }
      if (plan.seekToMs != null) {
        _seekHoldUntilMs = now + seekHoldWindowMs;
        await audio.seek(Duration(milliseconds: plan.seekToMs!));
      }
    } finally {
      _isSyncingRemote = false;
    }
  }

  Future<void> _executeVideoPlan(
    TogetherVideoStageHandle handle,
    DriftCalibrationPlan plan,
    int nowMs,
  ) async {
    _isSyncingRemote = true;
    try {
      if (plan.togglePlaying == true) {
        await handle.play();
      } else if (plan.togglePlaying == false) {
        await handle.pause();
      }
      await handle.setRate(plan.playbackRate);
      if (plan.seekToMs != null) {
        _seekHoldUntilMs = nowMs + seekHoldWindowMs;
        await handle.seek(Duration(milliseconds: plan.seekToMs!));
      }
    } finally {
      _isSyncingRemote = false;
    }
  }
}
