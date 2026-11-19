import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';
import '../../domain/models/rule.dart';
import '../database/app_database.dart';
import 'hiker_media_action.dart';
import 'player_config.dart';

/// 音频曲目实体
class AudioTrack {
  final String id;
  final String title;
  final String artist;
  final String url;
  final String? coverUrl;
  final String? ruleTitle;
  final String? detailUrl;
  final HikerRule? rule;
  final Map<String, dynamic>? pageParams;

  const AudioTrack({
    required this.id,
    required this.title,
    this.artist = '未知歌手',
    required this.url,
    this.coverUrl,
    this.ruleTitle,
    this.detailUrl,
    this.rule,
    this.pageParams,
  });

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'artist': artist,
      'url': url,
      'coverUrl': coverUrl,
      'ruleTitle': ruleTitle,
      'detailUrl': detailUrl,
    };
  }
}

/// 播放模式
enum AudioLoopMode {
  sequence, // 列表顺序
  single, // 单曲循环
  shuffle, // 随机播放
}

/// 全局常驻后台音频播放中枢服务 (AudioService)
class AudioService extends ChangeNotifier {
  static final AudioService instance = AudioService._internal();
  factory AudioService() => instance;
  AudioService._internal();
  AudioService.withPlayer(Player player) : _player = player;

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

  Timer? _sleepTimer;
  int _sleepMinutesRemaining = 0;

  // Stream 订阅管理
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
  int get sleepMinutesRemaining => _sleepMinutesRemaining;
  int get sleepTimerMinutes => _sleepMinutesRemaining;

  /// 兼容旧版调用别名
  Future<void> togglePlay() => togglePlayPause();

  /// 初始化底层 media_kit 独立音频播放引擎 (带安全静默容错，杜绝无驱动设备启动崩溃)
  void init() {
    if (_isInitialized) return;
    try {
      _player ??= Player(
        configuration: buildDeepCloudPlayerConfiguration(
          title: 'DeepCloud Audio Engine',
          bufferSize: 32 * 1024 * 1024, // 32MB 缓存保障脱网平稳收听
        ),
      );

      _subscriptions.add(_player!.stream.playing.listen((playing) {
        _isPlaying = playing;
        notifyListeners();
      }));

      _subscriptions.add(_player!.stream.buffering.listen((buffering) {
        _isBuffering = buffering;
        notifyListeners();
      }));

      _subscriptions.add(_player!.stream.position.listen((pos) {
        _position = pos;
        notifyListeners();
      }));

      _subscriptions.add(_player!.stream.duration.listen((dur) {
        _duration = dur;
        notifyListeners();
      }));

      _subscriptions.add(_player!.stream.completed.listen((completed) {
        if (completed) {
          _handleTrackCompleted();
        }
      }));

      _isInitialized = true;
    } catch (e) {
      debugPrint('[AudioService] 初始化底层播放引擎异常 (安全降级): $e');
    }
  }

  /// 播放指定曲目 (支持单曲与注入播放队列)
  Future<void> playTrack(AudioTrack track, {List<AudioTrack>? playlist}) async {
    init();
    init();

    if (playlist != null && playlist.isNotEmpty) {
      _playlist = List.from(playlist);
      _currentIndex = _playlist.indexWhere((t) => t.id == track.id);
      if (_currentIndex == -1) {
        _playlist.insert(0, track);
        _currentIndex = 0;
      }
    } else {
      if (!_playlist.any((t) => t.id == track.id)) {
        _playlist.add(track);
      }
      _currentIndex = _playlist.indexWhere((t) => t.id == track.id);
    }

    final request = ++_playRequest;
    _cancelResolution?.complete();
    final cancellation = _cancelResolution = Completer<void>();
    _currentTrack = track;
    _position = Duration.zero;
    _duration = Duration.zero;
    notifyListeners();

    try {
      final source = await resolveHikerAudioSource(
        track.url,
        ruleTitle: track.ruleTitle,
        rule: track.rule,
        detailUrl: track.detailUrl,
        position: _currentIndex,
        pageParams: track.pageParams,
        cancelled: cancellation.future,
      );
      if (request != _playRequest || source == null) return;
      await _player!.open(Media(source.url, httpHeaders: source.headers));
      if (request != _playRequest) return;
      _openedRequest = request;
      await _recordHistory(track);
    } catch (e) {
      if (request == _playRequest) debugPrint('[AudioService] 播放音轨失败: $e');
    } finally {
      if (identical(_cancelResolution, cancellation)) _cancelResolution = null;
    }
  }

  /// 恢复播放
  Future<void> resume() async {
    if (_player != null) {
      await _player!.play();
    }
  }

  /// 暂停播放
  /// 停止音频播放并清空当前轨道
  Future<void> stop() async {
    ++_playRequest;
    _cancelResolution?.complete();
    _cancelResolution = null;
    _currentTrack = null;
    notifyListeners();
    await _player?.stop();
  }

  Future<void> pause() async {
    if (_player != null) {
      await _player!.pause();
    }
  }

  /// 切换播放/暂停
  Future<void> togglePlayPause() async {
    if (_isPlaying) {
      await pause();
    } else {
      await resume();
    }
  }

  /// 进度 Seek
  Future<void> seek(Duration position) async {
    if (_player != null) {
      await _player!.seek(position);
    }
  }

  /// 切换下一曲
  Future<void> next() async {
    if (_playlist.isEmpty) return;
    int nextIdx;
    if (_loopMode == AudioLoopMode.shuffle) {
      nextIdx = (DateTime.now().millisecondsSinceEpoch) % _playlist.length;
    } else {
      nextIdx = (_currentIndex + 1) % _playlist.length;
    }
    await playTrack(_playlist[nextIdx]);
  }

  /// 切换上一曲
  Future<void> previous() async {
    if (_playlist.isEmpty) return;
    int prevIdx = (_currentIndex - 1 + _playlist.length) % _playlist.length;
    await playTrack(_playlist[prevIdx]);
  }

  /// 切换播放模式
  void cycleLoopMode() {
    switch (_loopMode) {
      case AudioLoopMode.sequence:
        _loopMode = AudioLoopMode.single;
        break;
      case AudioLoopMode.single:
        _loopMode = AudioLoopMode.shuffle;
        break;
      case AudioLoopMode.shuffle:
        _loopMode = AudioLoopMode.sequence;
        break;
    }
    notifyListeners();
  }

  /// 设置倍速 (0.75x ~ 2.0x)
  Future<void> setPlaybackRate(double rate) async {
    _playbackRate = rate;
    if (_player != null) {
      await _player!.setRate(rate);
    }
    notifyListeners();
  }

  /// 设置睡眠定时器 (分)
  void setSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    if (minutes <= 0) {
      _sleepMinutesRemaining = 0;
      notifyListeners();
      return;
    }

    _sleepMinutesRemaining = minutes;
    notifyListeners();

    _sleepTimer = Timer.periodic(const Duration(minutes: 1), (timer) {
      _sleepMinutesRemaining--;
      if (_sleepMinutesRemaining <= 0) {
        pause();
        timer.cancel();
        _sleepMinutesRemaining = 0;
      }
      notifyListeners();
    });
  }

  void _handleTrackCompleted() {
    if (_currentTrack == null || _openedRequest != _playRequest) return;
    // 保护：若当前位置尚在起播前 3 秒且总时长大于 10 秒，过滤切后台网络抖动引起的假完成
    if (_position.inSeconds < 3 && _duration.inSeconds > 10) {
      debugPrint('[AudioService] 过滤后台网络抖动误上报的伪完成事件');
      return;
    }
    if (_loopMode == AudioLoopMode.single) {
      seek(Duration.zero);
      resume();
    } else {
      next();
    }
  }

  /// 从桌面返回前台时校准引擎状态
  void syncOnResume() {
    if (_player != null && _currentTrack != null) {
      _isPlaying = _player!.state.playing;
      _position = _player!.state.position;
      _duration = _player!.state.duration;
      notifyListeners();
    }
  }

  Future<void> _recordHistory(AudioTrack track) {
    return AppDatabase.instance.addHistory(
      ruleTitle: track.ruleTitle ?? '音频',
      seriesTitle: track.artist,
      episodeTitle: track.title,
      detailUrl: track.detailUrl ?? '',
      videoUrl: track.url,
      progress: 0,
      duration: _duration.inSeconds,
    );
  }

  @override
  void dispose() {
    ++_playRequest;
    _cancelResolution?.complete();
    _cancelResolution = null;
    _sleepTimer?.cancel();
    for (final s in _subscriptions) {
      s.cancel();
    }
    _player?.dispose();
    super.dispose();
  }
}
