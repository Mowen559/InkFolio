import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' hide AudioTrack;
import '../database/app_database.dart';
import 'player_config.dart';
import 'models/music_track.dart';
import 'models/lyric_line.dart';
import 'models/lrc_parser.dart';
import 'models/audio_metadata_cleaner.dart';
import 'active_media_coordinator.dart';
import 'audio_error_breaker.dart';
import 'audio_lyric_loader_helper.dart';
import 'audio_queue_ops_helper.dart';
import 'audio_queue_preloader.dart';
import 'audio_sound_effect_service.dart';
import 'audio_stream_resilience_helper.dart';
import 'audiobook_playback_policy.dart';
import 'audiobook_prefs_helper.dart';
import 'lyrics/audiobook_transcript_helper.dart';
import 'sleep_timer_service.dart';

export 'models/music_track.dart';
export 'models/lyric_line.dart';
export 'models/lrc_parser.dart';

/// 全局常驻后台音频与听书播放中枢服务 (AudioService)
class AudioService extends ChangeNotifier {
  static final AudioService instance = AudioService._internal();
  factory AudioService() => instance;
  AudioService._internal();
  AudioService.withPlayer(Player player) : _player = player;

  static const List<double> supportedPlaybackRates = [
    0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0,
  ];

  Player? _player;
  bool _isInitialized = false;

  AudioTrack? _currentTrack;
  List<AudioTrack> _playlist = [];
  int _currentIndex = -1;
  int _playRequest = 0;
  int? _openedRequest;
  Completer<void>? _cancelResolution;

  bool _isPlaying = false;
  bool _isBuffering = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  AudioLoopMode _loopMode = AudioLoopMode.sequence;
  double _playbackRate = 1.0;
  final AudioErrorBreaker _errorBreaker = AudioErrorBreaker();

  // 歌词流状态
  List<LyricLine> _parsedLyrics = [];
  int _currentLyricIndex = -1;
  String _currentLyricLine = '';
  String _nextLyricLine = '';
  int _lyricOffsetMs = 0;

  // 听书与定时器特化状态 (睡眠定时委托至全端统一 SleepTimerService)
  final AudiobookPlaybackPolicy _audiobookPolicy = AudiobookPlaybackPolicy();
  AudiobookPrefs _bookPrefs = const AudiobookPrefs();
  bool _audiobookAscOrder = true;
  bool _isUserSeeking = false;
  int _liveReconnectAttempt = 0;
  bool _triedNoCleanAudioFallback = false;
  String? _lastPlaybackError;
  Timer? _liveReconnectTimer;
  Timer? _breakpointDebounceTimer;
  DateTime _lastHistorySyncAt = DateTime.fromMillisecondsSinceEpoch(0);
  VoidCallback? _sleepSyncListener;

  /// 大舞台全屏页面打开状态通知器 (用于通知全局悬浮小条自动隐匿，避免重叠)
  final ValueNotifier<bool> isStageOpenNotifier = ValueNotifier<bool>(false);

  final List<StreamSubscription> _subscriptions = [];

  // Getters
  bool get isInitialized => _isInitialized;
  AudioTrack? get currentTrack => _currentTrack;
  List<AudioTrack> get playlist => _playlist;
  int get currentIndex => _currentIndex;
  bool get isPlaying => _isPlaying;
  bool get isBuffering => _isBuffering;
  Duration get position => _position;
  Duration get duration => _duration;
  AudioLoopMode get loopMode => _loopMode;
  double get playbackRate => _playbackRate;
  List<LyricLine> get parsedLyrics => _parsedLyrics;
  int get currentLyricIndex => _currentLyricIndex;
  String get currentLyricLine => _currentLyricLine;
  String get nextLyricLine => _nextLyricLine;
  int get lyricOffsetMs => _lyricOffsetMs;
  bool get audiobookAscOrder => _audiobookAscOrder;
  AudioMode get currentAudioMode => _currentTrack?.effectiveAudioMode ?? AudioMode.music;
  bool get isSpokenContent => currentAudioMode.isSpokenContent;
  bool get isLiveRadio => _currentTrack?.isLive ?? false;
  AudiobookPrefs get currentAudiobookPrefs => _bookPrefs;
  int get activeSkipIntroSec => isSpokenContent ? (_bookPrefs.skipIntroSec > 0 ? _bookPrefs.skipIntroSec : (_currentTrack?.skipIntroSec ?? 0)) : 0;
  int get activeSkipOutroSec => isSpokenContent ? (_bookPrefs.skipOutroSec > 0 ? _bookPrefs.skipOutroSec : (_currentTrack?.skipOutroSec ?? 0)) : 0;
  int get stopAfterChapters => SleepTimerService.instance.stopAfterChapters;
  bool get stopAfterCurrent => SleepTimerService.instance.stopAfterCurrent;
  bool get isStageOpen => isStageOpenNotifier.value;
  set isStageOpen(bool val) => isStageOpenNotifier.value = val;
  String? get lastPlaybackError => _lastPlaybackError;
  void clearPlaybackError() { if (_lastPlaybackError != null) { _lastPlaybackError = null; notifyListeners(); } }
  int get sleepMinutesRemaining => SleepTimerService.instance.remainingMinutes;
  int get sleepTimerMinutes => SleepTimerService.instance.remainingMinutes;

  Future<void> togglePlay() => togglePlayPause();

  /// 初始化底层 media_kit 音频播放引擎
  void init() {
    if (_isInitialized) return;
    try {
    _player ??= Player(configuration: buildDeepCloudPlayerConfiguration(title: 'DeepCloud Audio Engine', bufferSize: 32 * 1024 * 1024));
    ActiveMediaCoordinator.instance.registerAudioPauseHandler(() => pause());

      _subscriptions.add(_player!.stream.playing.listen((v) { _isPlaying = v; notifyListeners(); }));
      _subscriptions.add(_player!.stream.buffering.listen((v) { _isBuffering = v; notifyListeners(); }));

      _subscriptions.add(_player!.stream.position.listen((pos) {
        _position = pos;
        _errorBreaker.resetIfProgressed(pos);
        _updateCurrentLyric();
        _evaluateAudiobookSkipPolicy(pos);
        _debounceSaveBreakpoint();
        notifyListeners();
      }));

      _subscriptions.add(_player!.stream.duration.listen((dur) {
        _duration = dur;
        notifyListeners();
      }));

      _subscriptions.add(_player!.stream.completed.listen((c) { if (c) _handleTrackCompleted(); }));
      _subscriptions.add(_player!.stream.error.listen((err) => _handlePlaybackError(err)));

      final sleep = SleepTimerService.instance;
      sleep.registerAudioPauseHandler(() => unawaited(pause()));
      _sleepSyncListener ??= notifyListeners;
      sleep.removeListener(_sleepSyncListener!);
      sleep.addListener(_sleepSyncListener!);

      _isInitialized = true; AudioSoundEffectService.instance.bindPlayer(_player, basePlaybackRate: _playbackRate);
    } catch (e) {
      debugPrint('[AudioService] 初始化底层播放引擎异常: $e');
    }
  }

  /// 播放指定曲目 (支持单曲与批量替换列表)
  Future<void> playTrack(AudioTrack track, {List<AudioTrack>? playlist, Duration? initialPosition, bool resetErrorBreaker = true}) async {
    if (_currentTrack != null && _position.inSeconds > 3) unawaited(_flushPlaybackProgress(force: true));
    init();
    ActiveMediaCoordinator.instance.claimAudioSlot();
    if (resetErrorBreaker) _errorBreaker.reset();
    _lastPlaybackError = null;
    final cleanTitle = AudioMetadataCleaner.cleanTitle(track.title, fallbackTitle: track.artist != '未知歌手' ? track.artist : track.ruleTitle);
    final cleanArtist = AudioMetadataCleaner.cleanArtist(track.artist, fallbackArtist: track.ruleTitle ?? '未知歌手');
    final cleanTrack = track.copyWith(title: cleanTitle, artist: cleanArtist);

    if (playlist != null && playlist.isNotEmpty) {
      _playlist = playlist.map((t) {
        return t.copyWith(
          title: AudioMetadataCleaner.cleanTitle(t.title, fallbackTitle: t.artist),
          artist: AudioMetadataCleaner.cleanArtist(t.artist, fallbackArtist: t.ruleTitle),
        );
      }).toList();
      _currentIndex = _playlist.indexWhere((t) => t.id == cleanTrack.id);
      if (_currentIndex == -1) {
        _playlist.insert(0, cleanTrack);
        _currentIndex = 0;
      }
    } else {
      if (!_playlist.any((t) => t.id == cleanTrack.id)) {
        _playlist.add(cleanTrack);
      }
      _currentIndex = _playlist.indexWhere((t) => t.id == cleanTrack.id);
    }

    final request = ++_playRequest;
    _cancelResolution?.complete();
    _liveReconnectTimer?.cancel();
    _liveReconnectAttempt = 0;
    _triedNoCleanAudioFallback = false;
    final cancellation = _cancelResolution = Completer<void>();
    _currentTrack = cleanTrack;
    _position = Duration.zero;
    _duration = Duration.zero;
    _lyricOffsetMs = 0;
    await _syncModeAndBookPrefsOnOpen(cleanTrack);
    _updateLyrics(cleanTrack.lyric);
    notifyListeners();

    try {
      final resolved = await AudioQueuePreloader.instance.resolvePreferCached(
        track: cleanTrack, position: _currentIndex, cancelled: cancellation.future,
      );
      if (request != _playRequest) return;
      if (resolved == null || resolved.url.isEmpty) {
        debugPrint('[AudioService] resolve 返回空: title="${cleanTrack.title}" url="${cleanTrack.url}" ruleTitle="${cleanTrack.ruleTitle}" detailUrl="${cleanTrack.detailUrl}"');
        _lastPlaybackError = '未能解析「${cleanTrack.title}」的可用音频直链';
        notifyListeners();
        return;
      }
      final prepared = await AudioStreamResilienceHelper.prepareAudioTarget(resolved.url, track: cleanTrack, headers: resolved.headers);
      if (request != _playRequest) return;
      _currentTrack = cleanTrack.copyWith(url: prepared.url);
      if (_currentIndex >= 0 && _currentIndex < _playlist.length) _playlist[_currentIndex] = _currentTrack!;
      notifyListeners();
      await AudioStreamResilienceHelper.applyAudioOnlyDriverProperties(_player, extractAudioOnly: cleanTrack.extractAudioOnly, isLive: cleanTrack.isLive);
      await _player!.open(Media(prepared.url, httpHeaders: prepared.headers.isNotEmpty ? prepared.headers : null)).timeout(const Duration(seconds: 12));
      if (request != _playRequest) return;
      _openedRequest = request; if ((_playbackRate - 1.0).abs() >= 0.005 || AudioSoundEffectService.instance.config.hasAnyActive) unawaited(AudioSoundEffectService.instance.applyToPlayer(_player, force: true, basePlaybackRate: _playbackRate));

      if (resolved.lyric != null && resolved.lyric!.trim().isNotEmpty) {
        unawaited(AudioLyricLoaderHelper.loadLyricSource(
          resolved.lyric!, resolved.headers,
          isStillActive: () => request == _playRequest && _currentTrack?.id == cleanTrack.id,
          onLoaded: (t, {sourceLabel}) => setLyric(t, sourceLabel: sourceLabel),
        ));
      } else if (cleanTrack.lyric == null || cleanTrack.lyric!.isEmpty) {
        unawaited(AudioLyricLoaderHelper.fetchOnlineLyricFallback(
          cleanTrack, resolvedUrl: resolved.url, currentDuration: _duration,
          isStillActive: () => request == _playRequest && _currentTrack?.id == cleanTrack.id,
          onLoaded: (t, {sourceLabel}) => setLyric(t, sourceLabel: sourceLabel),
        ));
      }

      await _recordHistory(cleanTrack);
      if (!cleanTrack.isLive) {
        if (initialPosition != null && initialPosition.inSeconds > 3) {
          if (initialPosition.inSeconds > activeSkipIntroSec) _audiobookPolicy.suppressIntroForCurrentSession();
          await seek(initialPosition);
        } else {
          await _restoreAudiobookBreakpoint(cleanTrack);
        }
      }
      if (!cleanTrack.isLive) {
        AudioQueuePreloader.instance.scheduleNextTrack(
          playlist: _playlist, currentIndex: _currentIndex, loopMode: _loopMode,
          isStillCurrent: () => request == _playRequest && _currentTrack?.id == cleanTrack.id,
        );
      }
    } catch (e) {
      if (request == _playRequest) debugPrint('[AudioService] 播放音轨失败: $e');
    } finally {
      if (identical(_cancelResolution, cancellation)) _cancelResolution = null;
    }
  }

  /// 插队播放 (设置为下一首播放)
  void playNext(AudioTrack track) {
    if (_playlist.isEmpty) { playTrack(track); return; }
    _currentIndex = AudioQueueOpsHelper.insertPlayNext(_playlist, _currentIndex, track);
    notifyListeners();
  }

  /// 添加到播放队列尾部
  void addToQueue(AudioTrack track) {
    if (!_playlist.any((t) => t.id == track.id)) { _playlist.add(track); notifyListeners(); }
  }

  /// 从播放队列中移除曲目
  void removeFromQueue(String trackId) {
    final idx = _playlist.indexWhere((t) => t.id == trackId);
    if (idx == -1) return;
    final isCurrent = _currentTrack?.id == trackId;
    _playlist.removeAt(idx);
    if (_playlist.isEmpty) { stop(); return; }
      if (idx < _currentIndex) { _currentIndex--; } else if (isCurrent) { playTrack(_playlist[idx >= _playlist.length ? 0 : idx]); }
    notifyListeners();
  }
  void clearQueue() { _playlist.clear(); stop(); }
  void reorderQueue(int oldIndex, int newIndex) {
    final nextIdx = AudioQueueOpsHelper.reorder(_playlist, _currentTrack, _currentIndex, oldIndex, newIndex);
    if (nextIdx != _currentIndex || oldIndex != newIndex) { _currentIndex = nextIdx; notifyListeners(); }
  }
  Future<void> resume() async { ActiveMediaCoordinator.instance.claimAudioSlot(); await _player?.play().timeout(const Duration(seconds: 3), onTimeout: () {}); }
  Future<void> pause() async { unawaited(_flushPlaybackProgress(force: true)); await _player?.pause().timeout(const Duration(seconds: 3), onTimeout: () {}); }
  Future<void> stop() async {
    unawaited(_flushPlaybackProgress(force: true));
    ++_playRequest; _cancelResolution?.complete(); _cancelResolution = null;
    _currentTrack = null; _currentIndex = -1; _parsedLyrics = []; _currentLyricLine = ''; _nextLyricLine = '';
    notifyListeners(); await _player?.stop().timeout(const Duration(seconds: 4), onTimeout: () {});
  }
  Future<void> togglePlayPause() async => _isPlaying ? await pause() : await resume();
  Future<void> seek(Duration target) async {
    if (_currentTrack?.isLive ?? false) return;
    _isUserSeeking = true;
    try {
      if (_player != null) await _player!.seek(target).timeout(const Duration(seconds: 5), onTimeout: () {});
    } finally {
      _isUserSeeking = false;
    }
  }

  /// 听书/播客精确步进跳转（支持 `-15s` 回听与 `+30s` 快进，自动夹紧边界）
  Future<void> seekStepSeconds(int deltaSeconds) async {
    if (_currentTrack == null || _currentTrack!.isLive) return;
    await seek(AudiobookPlaybackPolicy.clampStepSeek(current: _position, duration: _duration, deltaSeconds: deltaSeconds));
  }

  /// 手动切换下一首
  Future<void> next({bool resetErrorBreaker = true}) async {
    if (_playlist.isEmpty) return;
    if (_playlist.length == 1) { await seek(Duration.zero); await resume(); return; }
    final idx = AudioQueueOpsHelper.pickAdjacentIndex(_playlist.length, _currentIndex, _loopMode, forward: true);
    await playTrack(_playlist[idx], resetErrorBreaker: resetErrorBreaker);
  }

  /// 手动切换上一首
  Future<void> previous() async {
    if (_playlist.isEmpty) return;
    if (_position.inSeconds > 3 || _playlist.length == 1) { await seek(Duration.zero); return; }
    final idx = AudioQueueOpsHelper.pickAdjacentIndex(_playlist.length, _currentIndex, _loopMode, forward: false);
    await playTrack(_playlist[idx]);
  }

  /// 循环切换模式: sequence -> listLoop -> singleLoop -> shuffle
  void cycleLoopMode() {
    _loopMode = switch (_loopMode) {
      AudioLoopMode.sequence => AudioLoopMode.listLoop,
      AudioLoopMode.listLoop => AudioLoopMode.singleLoop,
      AudioLoopMode.singleLoop => AudioLoopMode.shuffle,
      AudioLoopMode.shuffle => AudioLoopMode.sequence,
    };
    notifyListeners();
  }

  void setLoopMode(AudioLoopMode mode) { _loopMode = mode; notifyListeners(); }
  double _masterVolume = 100.0; double get volume => _player?.state.volume ?? _masterVolume;
  Future<void> setMasterVolume(double ratio) async { _masterVolume = (ratio.clamp(0.0, 1.0) * 100.0).toDouble(); if (_player != null) await _player!.setVolume(_masterVolume); }
  Future<void> setPlaybackRate(double rate) async {
    _playbackRate = (rate.clamp(0.25, 3.0) * 100).round() / 100;
    await AudioSoundEffectService.instance.setBasePlaybackRate(_playbackRate);
    final track = _currentTrack;
    if (track != null && track.effectiveAudioMode.isSpokenContent) {
      final key = AudiobookPrefsHelper.resolveBookKey(track);
      _bookPrefs = _bookPrefs.copyWith(playbackRate: _playbackRate);
      await AudiobookPrefsHelper.saveBookPrefs(key, _bookPrefs);
    } else if (track == null || track.effectiveAudioMode == AudioMode.music) {
      await AudiobookPrefsHelper.setMusicBaseRate(_playbackRate);
    }
    notifyListeners();
  }

  Future<void> updateCurrentBookPrefs({double? playbackRate, int? skipIntroSec, int? skipOutroSec}) async {
    final next = _bookPrefs.copyWith(playbackRate: playbackRate, skipIntroSec: skipIntroSec, skipOutroSec: skipOutroSec);
    _bookPrefs = next;
    final track = _currentTrack;
    if (track != null && track.effectiveAudioMode.isSpokenContent) {
      await AudiobookPrefsHelper.saveBookPrefs(AudiobookPrefsHelper.resolveBookKey(track), next);
    }
    if (playbackRate != null) {
      _playbackRate = next.playbackRate;
      await AudioSoundEffectService.instance.setBasePlaybackRate(_playbackRate);
    }
    notifyListeners();
  }

  void applySyncTranscriptText(String rawText) {
    final lrc = AudiobookTranscriptHelper.convertTextToSyncedTranscript(rawText, _duration.inSeconds);
    if (lrc.isNotEmpty) setLyric(lrc, sourceLabel: '听书同步文稿');
  }

  void setLyric(String lrcText, {String? sourceLabel}) {
    if (_currentTrack != null && sourceLabel != null) _currentTrack = _currentTrack!.copyWith(lyricSource: sourceLabel);
    _updateLyrics(lrcText);
    _updateCurrentLyric();
    notifyListeners();
  }
  void adjustLyricOffset(int deltaMs) { _lyricOffsetMs += deltaMs; _updateCurrentLyric(); notifyListeners(); }
  void resetLyricOffset() { _lyricOffsetMs = 0; _updateCurrentLyric(); notifyListeners(); }
  void seekToLyric(LyricLine line) => seek(Duration(milliseconds: (line.timeMs - _lyricOffsetMs).clamp(0, 0x7fffffff)));
  void setAudiobookAscOrder(bool asc) {
    _audiobookAscOrder = asc;
    final track = _currentTrack;
    if (track != null && track.effectiveAudioMode.isSpokenContent) {
      _bookPrefs = _bookPrefs.copyWith(ascOrder: asc);
      unawaited(AudiobookPrefsHelper.saveBookPrefs(AudiobookPrefsHelper.resolveBookKey(track), _bookPrefs));
    }
    notifyListeners();
  }
  void setStopAfterChapters(int chapters) => SleepTimerService.instance.setStopAfterChapters(chapters);
  void setStopAfterCurrent(bool enable) => SleepTimerService.instance.setStopAfterCurrent(enable);

  void setSleepTimer(int minutes) {
    final sleep = SleepTimerService.instance..registerAudioPauseHandler(() => unawaited(pause()));
    _sleepSyncListener ??= notifyListeners;
    sleep..removeListener(_sleepSyncListener!)..addListener(_sleepSyncListener!);
    sleep.startTimer(minutes);
  }
  void _handleTrackCompleted() {
    if (_currentTrack == null || _openedRequest != _playRequest) return;
    if (_duration <= Duration.zero && _position <= Duration.zero) return;
    if (_position.inSeconds < 3 && _duration.inSeconds > 10) return;
    if (SleepTimerService.instance.consumeStopAfterCurrent()) { pause(); return; }
    if (_loopMode == AudioLoopMode.singleLoop) { seek(Duration.zero); resume(); return; }
    if (_loopMode == AudioLoopMode.sequence && _currentIndex >= _playlist.length - 1) { pause(); return; }
    next();
  }

  void updateLiveProgramTitle(String rawTitle) {
    final cleaned = AudioStreamResilienceHelper.parseLiveProgramTitle(rawTitle);
    if (cleaned.isNotEmpty && cleaned != _currentLyricLine) {
      _currentLyricLine = cleaned;
      notifyListeners();
    }
  }

  void _handlePlaybackError(String err) {
    if (_currentTrack == null || _openedRequest != _playRequest || AudioSoundEffectService.instance.shouldIgnorePlaybackError(err)) return;
    final cur = _currentTrack!;
    if (!_triedNoCleanAudioFallback) {
      final noCleanUrl = AudioStreamResilienceHelper.buildNoCleanFallbackUrl(cur.url);
      if (noCleanUrl != null) {
        _triedNoCleanAudioFallback = true;
        unawaited(_player?.open(Media(noCleanUrl)).catchError((_) {}));
        return;
      }
    }
    if (cur.isLive) {
      final delay = AudioStreamResilienceHelper.computeLiveReconnectDelay(_liveReconnectAttempt++);
      if (delay != null) {
        _liveReconnectTimer?.cancel();
        _liveReconnectTimer = Timer(delay, () {
          if (_currentTrack?.id == cur.id) unawaited(_player?.open(Media(cur.url)).catchError((_) {}));
        });
        return;
      }
    }
    AudioQueuePreloader.instance.invalidate(cur, _currentIndex);
    debugPrint('[AudioService] 播放异常: $err');
    if (_playlist.length > 1 && _errorBreaker.recordFailureAndShouldAutoAdvance()) {
      _lastPlaybackError = '「${cur.title}」播放失败，已自动切换下一首';
      notifyListeners();
      unawaited(next(resetErrorBreaker: false));
    } else {
      _lastPlaybackError = _playlist.length > 1 ? '连续多首曲目无法播放，已暂停切歌' : '「${cur.title}」播放失败';
      notifyListeners();
      unawaited(pause());
    }
  }

  void _updateLyrics(String? lrc) {
    _parsedLyrics = LrcParser.parse(lrc);
    _currentLyricIndex = -1;
    _currentLyricLine = _currentTrack != null ? '🎵 ${_currentTrack!.title} - ${_currentTrack!.artist}' : '';
    _nextLyricLine = '';
  }

  void _updateCurrentLyric() {
    if (_parsedLyrics.isEmpty) return;
    final idx = LrcParser.findIndexAt(_parsedLyrics, _position, offsetMs: _lyricOffsetMs);
    if (idx != _currentLyricIndex) {
      _currentLyricIndex = idx;
      final active = (idx >= 0 && idx < _parsedLyrics.length) ? idx : 0;
      _currentLyricLine = _parsedLyrics[active].text;
      _nextLyricLine = active + 1 < _parsedLyrics.length ? _parsedLyrics[active + 1].text : '';
    }
  }

  void _debounceSaveBreakpoint() {
    final track = _currentTrack;
    if (track == null) return;
    _breakpointDebounceTimer?.cancel();
    _breakpointDebounceTimer = Timer(const Duration(seconds: 3), () => unawaited(_flushPlaybackProgress()));
  }

  Future<void> _syncModeAndBookPrefsOnOpen(AudioTrack track) async {
    final mode = track.effectiveAudioMode;
    if (mode.isSpokenContent) {
      final key = AudiobookPrefsHelper.resolveBookKey(track);
      _bookPrefs = await AudiobookPrefsHelper.loadBookPrefs(
        key,
        defaultSkipIntroSec: track.skipIntroSec,
        defaultSkipOutroSec: track.skipOutroSec,
      );
      _audiobookAscOrder = _bookPrefs.ascOrder;
      _playbackRate = _bookPrefs.playbackRate;
    } else {
      _bookPrefs = const AudiobookPrefs();
      _playbackRate = mode == AudioMode.music ? await AudiobookPrefsHelper.getMusicBaseRate() : 1.0;
    }
    await AudioSoundEffectService.instance.setBasePlaybackRate(_playbackRate);
  }

  void _evaluateAudiobookSkipPolicy(Duration pos) {
    final track = _currentTrack;
    if (track == null || _openedRequest != _playRequest) return;
    final introTarget = _audiobookPolicy.checkIntroSkip(
      track: track, position: pos, requestSeq: _playRequest, skipIntroSec: activeSkipIntroSec,
    );
    if (introTarget != null) {
      unawaited(seek(introTarget));
      return;
    }
    if (_audiobookPolicy.checkOutroTrigger(
      track: track, position: pos, duration: _duration, requestSeq: _playRequest,
      skipOutroSec: activeSkipOutroSec, isUserSeeking: _isUserSeeking,
    )) {
      _handleTrackCompleted();
    }
  }

  Future<void> _flushPlaybackProgress({bool force = false}) async {
    _lastHistorySyncAt = await AudioQueueOpsHelper.flushProgress(
      track: _currentTrack, currentIndex: _currentIndex, position: _position,
      duration: _duration, lastHistorySyncAt: _lastHistorySyncAt, force: force,
    );
  }

  Future<void> _restoreAudiobookBreakpoint(AudioTrack track) async {
    if (!track.effectiveIsAudiobook || track.isLive || track.bookId == null) return;
    final savedMs = await AppDatabase.instance.getAudiobookProgress(track.bookId!, track.chapterIndex ?? _currentIndex);
    if (savedMs > 2000) {
      if (savedMs > activeSkipIntroSec * 1000) _audiobookPolicy.suppressIntroForCurrentSession();
      await seek(Duration(milliseconds: savedMs));
    }
  }

  @visibleForTesting
  void seedStateForTest({AudioTrack? track, List<AudioTrack>? playlist, int currentIndex = 0, Duration position = Duration.zero, Duration duration = Duration.zero, double playbackRate = 1.0, AudiobookPrefs? bookPrefs}) {
    _currentTrack = track;
    if (playlist != null) _playlist = playlist;
    _currentIndex = playlist != null && playlist.isNotEmpty ? currentIndex.clamp(0, playlist.length - 1) : -1;
    _position = position; _duration = duration; _playbackRate = playbackRate;
    if (bookPrefs != null) _bookPrefs = bookPrefs;
    notifyListeners();
  }

  void syncOnResume() {
    if (_player != null && _currentTrack != null) {
      _isPlaying = _player!.state.playing; _position = _player!.state.position; _duration = _player!.state.duration;
      _updateCurrentLyric(); notifyListeners();
    }
  }

  Future<void> _recordHistory(AudioTrack track) => AudioQueueOpsHelper.recordHistory(
        track: track, playlist: _playlist, currentIndex: _currentIndex, position: _position, duration: _duration,
      );

  @override
  void dispose() {
    ++_playRequest; _cancelResolution?.complete(); _cancelResolution = null;
    if (_sleepSyncListener != null) SleepTimerService.instance.removeListener(_sleepSyncListener!);
    _breakpointDebounceTimer?.cancel(); _liveReconnectTimer?.cancel(); isStageOpenNotifier.dispose();
    for (final s in _subscriptions) { s.cancel(); }
    _player?.dispose(); super.dispose();
  }
}
