import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

/// 播放曲目实体
class AudioTrack {
  final String id;
  final String title;
  final String artist;
  final String url;
  final String? coverUrl;
  final String? album;

  const AudioTrack({
    required this.id,
    required this.title,
    required this.artist,
    required this.url,
    this.coverUrl,
    this.album,
  });
}

/// 全局常驻音频与听书播放调度中枢 (GlobalAudioService)
class GlobalAudioService extends ChangeNotifier {
  static final GlobalAudioService instance = GlobalAudioService._internal();
  factory GlobalAudioService() => instance;
  GlobalAudioService._internal();

  Player? _player;
  List<AudioTrack> _playlist = [];
  int _currentIndex = 0;

  bool _isPlaying = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  // 定时停止听书倒计时 (分)
  int _sleepTimerMinutes = 0;
  Timer? _sleepTimer;

  bool get isPlaying => _isPlaying;
  Duration get position => _position;
  Duration get duration => _duration;
  AudioTrack? get currentTrack =>
      _playlist.isNotEmpty && _currentIndex < _playlist.length
          ? _playlist[_currentIndex]
          : null;
  List<AudioTrack> get playlist => _playlist;
  int get sleepTimerMinutes => _sleepTimerMinutes;

  /// 初始化音频播放内核
  void init() {
    if (_player != null) return;
    _player = Player();

    _player!.stream.playing.listen((playing) {
      _isPlaying = playing;
      notifyListeners();
    });

    _player!.stream.position.listen((pos) {
      _position = pos;
      notifyListeners();
    });

    _player!.stream.duration.listen((dur) {
      _duration = dur;
      notifyListeners();
    });

    _player!.stream.completed.listen((completed) {
      if (completed) {
        next();
      }
    });
  }

  /// 播放指定曲目并载入播放列表
  Future<void> playTrack(AudioTrack track, {List<AudioTrack>? playlist}) async {
    init();
    if (playlist != null && playlist.isNotEmpty) {
      _playlist = List.from(playlist);
      _currentIndex = _playlist.indexWhere((t) => t.id == track.id);
      if (_currentIndex < 0) _currentIndex = 0;
    } else {
      _playlist = [track];
      _currentIndex = 0;
    }

    notifyListeners();
    await _player?.open(Media(track.url));
  }

  /// 暂停或继续
  Future<void> togglePlay() async {
    if (_player == null) return;
    await _player!.playOrPause();
  }

  /// 下一曲
  Future<void> next() async {
    if (_playlist.isEmpty) return;
    _currentIndex = (_currentIndex + 1) % _playlist.length;
    final track = _playlist[_currentIndex];
    notifyListeners();
    await _player?.open(Media(track.url));
  }

  /// 上一曲
  Future<void> previous() async {
    if (_playlist.isEmpty) return;
    _currentIndex = (_currentIndex - 1 + _playlist.length) % _playlist.length;
    final track = _playlist[_currentIndex];
    notifyListeners();
    await _player?.open(Media(track.url));
  }

  /// 跳转指定位置
  Future<void> seek(Duration position) async {
    await _player?.seek(position);
  }

  /// 设置睡眠定时关闭 (0 为取消)
  void setSleepTimer(int minutes) {
    _sleepTimer?.cancel();
    _sleepTimerMinutes = minutes;
    notifyListeners();

    if (minutes > 0) {
      _sleepTimer = Timer(Duration(minutes: minutes), () {
        _player?.pause();
        _sleepTimerMinutes = 0;
        notifyListeners();
      });
    }
  }

  /// 停止并退出音频底栏
  Future<void> stop() async {
    _sleepTimer?.cancel();
    _sleepTimerMinutes = 0;
    await _player?.stop();
    _playlist.clear();
    notifyListeners();
  }
}
