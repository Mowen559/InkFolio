import 'dart:async';
import 'package:media_kit/media_kit.dart' hide AudioTrack;
import '../../player/audio_service.dart';
import 'headless_media_primitives.dart';

/// 将 Flutter media_kit Player 适配为无 UI VideoSurfaceController 原语
class MediaKitVideoSurfaceAdapter implements VideoSurfaceController {
  final Player player;
  final bool ownsPlayer;
  final _ctrl = StreamController<PlaybackSurfaceState>.broadcast();
  final List<StreamSubscription<dynamic>> _subs = [];
  PlaybackSurfaceState _state = const PlaybackSurfaceState();

  MediaKitVideoSurfaceAdapter({Player? player})
      : player = player ?? Player(),
        ownsPlayer = player == null {
    _subs.add(this.player.stream.playing.listen((v) => _emit(playing: v)));
    _subs.add(this.player.stream.buffering.listen((v) => _emit(buffering: v)));
    _subs.add(this.player.stream.position.listen((v) => _emit(position: v)));
    _subs.add(this.player.stream.duration.listen((v) => _emit(duration: v)));
    _subs.add(this.player.stream.rate.listen((v) => _emit(rate: v)));
    _subs.add(this.player.stream.completed.listen((v) => _emit(completed: v)));
    _subs.add(this.player.stream.error.listen((v) => _emit(error: v)));
  }

  void _emit({
    bool? playing,
    bool? buffering,
    Duration? position,
    Duration? duration,
    double? rate,
    String? error,
    bool? completed,
  }) {
    _state = PlaybackSurfaceState(
      isPlaying: playing ?? _state.isPlaying,
      isBuffering: buffering ?? _state.isBuffering,
      position: position ?? _state.position,
      duration: duration ?? _state.duration,
      rate: rate ?? _state.rate,
      error: error,
      completed: completed ?? _state.completed,
    );
    if (!_ctrl.isClosed) _ctrl.add(_state);
  }

  @override
  Stream<PlaybackSurfaceState> get stateStream => _ctrl.stream;

  @override
  PlaybackSurfaceState get currentState => _state;

  @override
  Future<void> open(String url, {Map<String, String> headers = const {}, Duration? startAt}) =>
      player.open(Media(url, httpHeaders: headers, start: startAt), play: true);

  @override
  Future<void> play() => player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> seek(Duration position) => player.seek(position);

  @override
  Future<void> setRate(double rate) => player.setRate(rate);

  @override
  Future<void> setVolume(double volume) => player.setVolume(volume.clamp(0, 100));

  @override
  Future<void> dispose() async {
    for (final s in _subs) {
      await s.cancel();
    }
    await _ctrl.close();
    if (ownsPlayer) await player.dispose();
  }
}

/// 将全局 AudioService 适配为无 UI AudioEngineController 原语
class AudioServiceEngineAdapter implements AudioEngineController {
  final AudioService service;
  final _ctrl = StreamController<PlaybackSurfaceState>.broadcast();
  late final void Function() _listener;

  AudioServiceEngineAdapter({AudioService? service}) : service = service ?? AudioService.instance {
    _listener = () {
      if (!_ctrl.isClosed) _ctrl.add(currentState);
    };
    this.service.addListener(_listener);
  }

  @override
  PlaybackSurfaceState get currentState => PlaybackSurfaceState(
        isPlaying: service.isPlaying,
        isBuffering: service.isBuffering,
        position: service.position,
        duration: service.duration,
        rate: service.playbackRate,
      );

  @override
  Stream<PlaybackSurfaceState> get stateStream => _ctrl.stream;

  @override
  Future<void> openTrack(String url, {String title = '', Map<String, String> headers = const {}}) async {
    await service.playTrack(AudioTrack(
      id: url,
      title: title.isNotEmpty ? title : '音频',
      artist: '音频',
      url: url,
      pageParams: headers.isNotEmpty ? {'headers': headers} : null,
    ));
  }

  @override
  Future<void> play() => service.resume();

  @override
  Future<void> pause() => service.pause();

  @override
  Future<void> seek(Duration position) => service.seek(position);

  @override
  Future<void> setRate(double rate) => service.setPlaybackRate(rate);

  @override
  Future<void> dispose() async {
    service.removeListener(_listener);
    await _ctrl.close();
  }
}
