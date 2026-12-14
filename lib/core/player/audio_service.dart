import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' hide AudioTrack;
import '../database/app_database.dart';
import '../history/history_replay_service.dart';
import 'player_config.dart';
import 'models/music_track.dart';
import 'models/lyric_line.dart';
import 'models/lrc_parser.dart';
import 'models/audio_metadata_cleaner.dart';
import 'lyric_plugin_provider.dart';
import 'lyrics/lyric_match_engine.dart';
import 'active_media_coordinator.dart';
import 'audio_error_breaker.dart';
import 'audio_queue_preloader.dart';
import 'audio_sound_effect_service.dart';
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
  bool _audiobookAscOrder = true;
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
  bool get stopAfterCurrent => SleepTimerService.instance.stopAfterCurrent;
  bool get isStageOpen => isStageOpenNotifier.value;
  set isStageOpen(bool val) => isStageOpenNotifier.value = val;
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
    final cancellation = _cancelResolution = Completer<void>();
    _currentTrack = cleanTrack;
    _position = Duration.zero;
    _duration = Duration.zero;
    _lyricOffsetMs = 0;
    _updateLyrics(cleanTrack.lyric);
    notifyListeners();

    try {
      final resolved = await AudioQueuePreloader.instance.resolvePreferCached(
        track: cleanTrack, position: _currentIndex, cancelled: cancellation.future,
      );
      if (request != _playRequest || resolved == null || resolved.url.isEmpty) return;
      _currentTrack = cleanTrack.copyWith(url: resolved.url);
      if (_currentIndex >= 0 && _currentIndex < _playlist.length) {
        _playlist[_currentIndex] = _currentTrack!;
      }
      notifyListeners();
      await _player!.open(Media(resolved.url, httpHeaders: resolved.headers.isNotEmpty ? resolved.headers : null)).timeout(const Duration(seconds: 12));
      if (request != _playRequest) return;
      _openedRequest = request; if ((_playbackRate - 1.0).abs() >= 0.005 || AudioSoundEffectService.instance.config.hasAnyActive) unawaited(AudioSoundEffectService.instance.applyToPlayer(_player, force: true, basePlaybackRate: _playbackRate));

      if (resolved.lyric != null && resolved.lyric!.trim().isNotEmpty) {
        unawaited(_loadLyricSource(resolved.lyric!, resolved.headers, request: request, trackId: cleanTrack.id));
      } else if (cleanTrack.lyric == null || cleanTrack.lyric!.isEmpty) {
        unawaited(_fetchOnlineLyricFallback(cleanTrack, resolvedUrl: resolved.url, request: request));
      }

      await _recordHistory(cleanTrack);
      if (initialPosition != null && initialPosition.inSeconds > 3) {
        await seek(initialPosition);
      } else {
        await _restoreAudiobookBreakpoint(cleanTrack);
      }
      AudioQueuePreloader.instance.scheduleNextTrack(
        playlist: _playlist, currentIndex: _currentIndex, loopMode: _loopMode,
        isStillCurrent: () => request == _playRequest && _currentTrack?.id == cleanTrack.id,
      );
    } catch (e) {
      if (request == _playRequest) debugPrint('[AudioService] 播放音轨失败: $e');
    } finally {
      if (identical(_cancelResolution, cancellation)) _cancelResolution = null;
    }
  }

  /// 异步拉取海阔规则附带的歌词（支持 HTTP/HTTPS URL、本地文件与纯 LRC 文本）
  Future<void> _loadLyricSource(String lyricRaw, Map<String, String>? headers, {required int request, required String trackId}) async {
    final trimmed = lyricRaw.trim();
    if (trimmed.isEmpty) return;
    bool isStillActive() => request == _playRequest && _currentTrack?.id == trackId;

    if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
      HttpClient? client;
      try {
        client = HttpClient()..connectionTimeout = const Duration(seconds: 4);
        final req = await client.getUrl(Uri.parse(trimmed)).timeout(const Duration(seconds: 4));
        headers?.forEach((k, v) => req.headers.set(k, v));
        final res = await req.close().timeout(const Duration(seconds: 5));
        if (res.statusCode == 200) {
          final lrcText = await res.transform(utf8.decoder).join().timeout(const Duration(seconds: 6));
          if (isStillActive()) setLyric(lrcText, sourceLabel: '源站附带歌词');
        }
      } catch (_) {} finally { client?.close(force: true); }
      return;
    }

    if (trimmed.startsWith('hiker://files/') || trimmed.startsWith('file://') || trimmed.startsWith('/')) {
      final lrcText = trimmed.startsWith('hiker://files/')
          ? await LyricPluginProvider.readLocalLyricFile(trimmed)
          : await LyricMatchEngine.readLrcFileWithEncodingFallback(trimmed);
      if (lrcText != null && isStillActive()) setLyric(lrcText, sourceLabel: '本地歌词');
      return;
    }

    if (isStillActive()) setLyric(trimmed, sourceLabel: '源站歌词');
  }

  /// 全链路自动歌词识别流水线（伴生 LRC -> 缓存 -> 本地插件 -> 五源并发时长门控精配）
  Future<void> _fetchOnlineLyricFallback(
    AudioTrack track, {
    required String resolvedUrl,
    required int request,
  }) async {
    if (track.title.isEmpty || track.title == '未知音频') return;
    bool isStillActive() => request == _playRequest && _currentTrack?.id == track.id;

    // 短暂等待解码器上报真实时长，供时长门控精准排除 Live/伴奏错配
    if ((track.duration?.inSeconds ?? 0) <= 0 && _duration.inSeconds <= 0) {
      await Future.delayed(const Duration(milliseconds: 350));
      if (!isStillActive()) return;
    }
    final durationSec = _duration.inSeconds > 0
        ? _duration.inSeconds
        : ((track.duration?.inSeconds ?? 0) > 0 ? track.duration!.inSeconds : null);

    try {
      final outcome = await LyricMatchEngine.instance.autoMatch(
        title: track.title, artist: track.artist, album: track.album,
        durationSec: durationSec, mediaUrl: resolvedUrl, isAudiobook: track.isAudiobook,
      );
      if (isStillActive() && outcome.matched && outcome.lyric.isNotEmpty) {
        setLyric(outcome.lyric, sourceLabel: outcome.sourceLabel);
      }
    } catch (_) {}
  }

  /// 插队播放 (设置为下一首播放)
  void playNext(AudioTrack track) {
    if (_playlist.isEmpty) {
      playTrack(track);
      return;
    }
    final existingIndex = _playlist.indexWhere((AudioTrack t) => t.id == track.id);
    final baseIndex = _currentIndex < 0 ? 0 : _currentIndex;
    final insertIndex = (baseIndex + 1).clamp(0, _playlist.length);

    if (existingIndex != -1) {
      final item = _playlist.removeAt(existingIndex);
      if (existingIndex < _currentIndex) _currentIndex--;
      final finalIndex = insertIndex > _playlist.length ? _playlist.length : insertIndex;
      _playlist.insert(finalIndex, item);
    } else {
      _playlist.insert(insertIndex, track);
    }
    notifyListeners();
  }

  /// 添加到播放队列尾部
  void addToQueue(AudioTrack track) {
    if (!_playlist.any((t) => t.id == track.id)) {
      _playlist.add(track);
      notifyListeners();
    }
  }

  /// 从播放队列中移除曲目
  void removeFromQueue(String trackId) {
    final idx = _playlist.indexWhere((t) => t.id == trackId);
    if (idx == -1) return;
    final isCurrent = _currentTrack?.id == trackId;
    _playlist.removeAt(idx);
    if (_playlist.isEmpty) {
      stop();
      return;
    }
    if (idx < _currentIndex) {
      _currentIndex--;
    } else if (isCurrent) {
      final nextIdx = idx >= _playlist.length ? 0 : idx;
      playTrack(_playlist[nextIdx]);
    }
    notifyListeners();
  }

  /// 清空播放队列
  void clearQueue() {
    _playlist.clear();
    stop();
  }

  /// 重新排列队列曲目
  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _playlist.length || newIndex < 0 || newIndex > _playlist.length || oldIndex == newIndex) return;
    final targetIndex = oldIndex < newIndex ? newIndex - 1 : newIndex;
    final item = _playlist.removeAt(oldIndex);
    _playlist.insert(targetIndex, item);
    if (_currentTrack != null) _currentIndex = _playlist.indexWhere((t) => t.id == _currentTrack!.id);
    notifyListeners();
  }

  Future<void> resume() async { ActiveMediaCoordinator.instance.claimAudioSlot(); await _player?.play().timeout(const Duration(seconds: 3), onTimeout: () {}); }
  Future<void> pause() async { unawaited(_flushPlaybackProgress(force: true)); await _player?.pause().timeout(const Duration(seconds: 3), onTimeout: () {}); }

  Future<void> stop() async {
    unawaited(_flushPlaybackProgress(force: true));
    ++_playRequest; _cancelResolution?.complete(); _cancelResolution = null;
    _currentTrack = null; _currentIndex = -1;
    _parsedLyrics = []; _currentLyricLine = ''; _nextLyricLine = '';
    notifyListeners();
    await _player?.stop().timeout(const Duration(seconds: 4), onTimeout: () {});
  }

  Future<void> togglePlayPause() async => _isPlaying ? await pause() : await resume();
  Future<void> seek(Duration target) async { if (_player != null) await _player!.seek(target).timeout(const Duration(seconds: 5), onTimeout: () {}); }

  /// 手动切换下一首
  Future<void> next({bool resetErrorBreaker = true}) async {
    if (_playlist.isEmpty) return;
    if (_playlist.length == 1) {
      await seek(Duration.zero);
      await resume();
      return;
    }
    int nextIdx;
    if (_loopMode == AudioLoopMode.shuffle) {
      final candidates = List.generate(_playlist.length, (i) => i)..remove(_currentIndex);
      nextIdx = candidates[Random().nextInt(candidates.length)];
    } else {
      nextIdx = (_currentIndex + 1) % _playlist.length;
    }
    await playTrack(_playlist[nextIdx], resetErrorBreaker: resetErrorBreaker);
  }

  /// 手动切换上一首
  Future<void> previous() async {
    if (_playlist.isEmpty) return;
    if (_position.inSeconds > 3) {
      await seek(Duration.zero);
      return;
    }
    if (_playlist.length == 1) {
      await seek(Duration.zero);
      return;
    }
    int prevIdx;
    if (_loopMode == AudioLoopMode.shuffle) {
      final candidates = List.generate(_playlist.length, (i) => i)..remove(_currentIndex);
      prevIdx = candidates[Random().nextInt(candidates.length)];
    } else {
      prevIdx = (_currentIndex - 1 + _playlist.length) % _playlist.length;
    }
    await playTrack(_playlist[prevIdx]);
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
  Future<void> setPlaybackRate(double rate) async {
    _playbackRate = (rate.clamp(0.25, 3.0) * 100).round() / 100;
    await AudioSoundEffectService.instance.setBasePlaybackRate(_playbackRate);
    notifyListeners();
  }
  void setLyric(String lrcText, {String? sourceLabel}) {
    if (_currentTrack != null && sourceLabel != null) _currentTrack = _currentTrack!.copyWith(lyricSource: sourceLabel);
    _updateLyrics(lrcText);
    _updateCurrentLyric();
    notifyListeners();
  }
  void adjustLyricOffset(int deltaMs) { _lyricOffsetMs += deltaMs; _updateCurrentLyric(); notifyListeners(); }
  void resetLyricOffset() { _lyricOffsetMs = 0; _updateCurrentLyric(); notifyListeners(); }
  void seekToLyric(LyricLine line) => seek(Duration(milliseconds: max(0, line.timeMs - _lyricOffsetMs)));
  void setAudiobookAscOrder(bool asc) { _audiobookAscOrder = asc; notifyListeners(); }
  void setStopAfterCurrent(bool enable) => SleepTimerService.instance.setStopAfterCurrent(enable);

  void setSleepTimer(int minutes) {
    final sleep = SleepTimerService.instance;
    sleep.registerAudioPauseHandler(() => unawaited(pause()));
    _sleepSyncListener ??= notifyListeners;
    sleep..removeListener(_sleepSyncListener!)..addListener(_sleepSyncListener!);
    sleep.startTimer(minutes);
  }

  void _handleTrackCompleted() {
    if (_currentTrack == null || _openedRequest != _playRequest) return;
    if (_position.inSeconds < 3 && _duration.inSeconds > 10) return;

    if (SleepTimerService.instance.consumeStopAfterCurrent()) {
      pause();
      return;
    }

    if (_loopMode == AudioLoopMode.singleLoop) {
      seek(Duration.zero);
      resume();
      return;
    }

    if (_loopMode == AudioLoopMode.sequence && _currentIndex >= _playlist.length - 1) {
      pause();
      return;
    }

    next();
  }

  void _handlePlaybackError(String err) {
    if (_currentTrack == null || _openedRequest != _playRequest || AudioSoundEffectService.instance.shouldIgnorePlaybackError(err)) return;
    AudioQueuePreloader.instance.invalidate(_currentTrack!, _currentIndex);
    debugPrint('[AudioService] 播放异常: $err');
    if (_playlist.length > 1 && _errorBreaker.recordFailureAndShouldAutoAdvance()) {
      unawaited(next(resetErrorBreaker: false));
    } else {
      unawaited(pause());
    }
  }

  void _updateLyrics(String? lrc) {
    _parsedLyrics = LrcParser.parse(lrc);
    _currentLyricIndex = -1;
    _currentLyricLine = _currentTrack != null
        ? '🎵 ${_currentTrack!.title} - ${_currentTrack!.artist}'
        : '';
    _nextLyricLine = '';
  }

  void _updateCurrentLyric() {
    if (_parsedLyrics.isEmpty) return;
    final idx = LrcParser.findIndexAt(
      _parsedLyrics,
      _position,
      offsetMs: _lyricOffsetMs,
    );

    if (idx != _currentLyricIndex) {
      _currentLyricIndex = idx;
      if (idx >= 0 && idx < _parsedLyrics.length) {
        _currentLyricLine = _parsedLyrics[idx].text;
        _nextLyricLine = idx + 1 < _parsedLyrics.length ? _parsedLyrics[idx + 1].text : '';
      } else {
        _currentLyricLine = _parsedLyrics.first.text;
        _nextLyricLine = _parsedLyrics.length > 1 ? _parsedLyrics[1].text : '';
      }
    }
  }

  void _debounceSaveBreakpoint() {
    final track = _currentTrack;
    if (track == null) return;
    _breakpointDebounceTimer?.cancel();
    _breakpointDebounceTimer = Timer(const Duration(seconds: 3), () => unawaited(_flushPlaybackProgress()));
  }

  Future<void> _flushPlaybackProgress({bool force = false}) async {
    final track = _currentTrack;
    if (track == null || _position.inMilliseconds <= 1000) return;
    if (track.isAudiobook && track.bookId != null) {
      await AppDatabase.instance.saveAudiobookProgress(track.bookId!, track.chapterIndex ?? _currentIndex, _position.inMilliseconds);
    }
    final now = DateTime.now();
    if (_position.inSeconds > 3 && (force || now.difference(_lastHistorySyncAt).inSeconds >= 5)) {
      _lastHistorySyncAt = now;
      final series = (track.album != null && track.album!.isNotEmpty) ? track.album! : track.artist;
      await AppDatabase.instance.updateHistoryProgress(
        ruleTitle: track.ruleTitle ?? '音频', seriesTitle: series, episodeTitle: track.title,
        detailUrl: track.detailUrl ?? '', progress: _position.inSeconds, duration: _duration.inSeconds,
      );
    }
  }

  Future<void> _restoreAudiobookBreakpoint(AudioTrack track) async {
    if (!track.isAudiobook || track.bookId == null) return;
    final chIdx = track.chapterIndex ?? _currentIndex;
    final savedMs = await AppDatabase.instance.getAudiobookProgress(track.bookId!, chIdx);
    if (savedMs > 2000) {
      await seek(Duration(milliseconds: savedMs));
    }
  }

  void syncOnResume() {
    if (_player != null && _currentTrack != null) {
      _isPlaying = _player!.state.playing;
      _position = _player!.state.position;
      _duration = _player!.state.duration;
      _updateCurrentLyric();
      notifyListeners();
    }
  }

  Future<void> _recordHistory(AudioTrack track) {
    final m = HistoryReplayService.buildAudioHistoryMetadata(track, playlist: _playlist, currentIndex: _currentIndex);
    final series = (track.album != null && track.album!.isNotEmpty) ? track.album! : track.artist;
    return AppDatabase.instance.addHistory(
      ruleTitle: track.ruleTitle ?? '音频', seriesTitle: series,
      episodeTitle: track.title, detailUrl: track.detailUrl ?? '',
      videoUrl: track.url, picUrl: track.coverUrl, mediaType: m.mediaType,
      sourceUrl: m.sourceUrl, extraJson: m.extraJson,
      progress: _position.inSeconds, duration: _duration.inSeconds,
    );
  }

  @override
  void dispose() {
    ++_playRequest;
    _cancelResolution?.complete();
    _cancelResolution = null;
    if (_sleepSyncListener != null) {
      SleepTimerService.instance.removeListener(_sleepSyncListener!);
    }
    _breakpointDebounceTimer?.cancel();
    isStageOpenNotifier.dispose();
    for (final s in _subscriptions) { s.cancel(); }
    _player?.dispose();
    super.dispose();
  }
}
