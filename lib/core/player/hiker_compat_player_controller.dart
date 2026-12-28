import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 海阔兼容内核（Android Media3 ExoPlayer）Flutter 侧控制器。
class HikerCompatPlayerController extends ChangeNotifier {
  static const MethodChannel _method =
      MethodChannel('deepcloud/hiker_compat_player');
  static const EventChannel _events =
      EventChannel('deepcloud/hiker_compat_player/events');

  int? textureId;
  StreamSubscription<dynamic>? _subscription;
  bool _disposed = false;
  bool _failedForEpoch = false;

  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  Duration buffered = Duration.zero;
  bool isPlaying = false;
  bool isBuffering = true;
  bool isInitialized = false;
  bool completed = false;
  double speed = 1.0;
  int videoWidth = 0;
  int videoHeight = 0;

  String? error;
  String? errorCode;
  int? httpStatus;

  Future<void>? _initFuture;

  Future<void> initialize() {
    if (textureId != null) return Future<void>.value();
    return _initFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    _subscription ??= _events.receiveBroadcastStream().listen(
      _onEvent,
      onError: (Object error) {
        if (_disposed) return;
        this.error = '内核事件流错误: $error';
        notifyListeners();
      },
    );
    final id = await _method.invokeMethod<int>('create');
    textureId = id;
    if (!_disposed) notifyListeners();
  }

  void _onEvent(dynamic raw) {
    if (_disposed || raw is! Map) return;
    final map = Map<String, dynamic>.from(raw);
    final type = map['type']?.toString() ?? 'state';
    if (type == 'error') {
      if (_failedForEpoch) return;
      _failedForEpoch = true;
      error = map['message']?.toString() ?? '播放失败';
      errorCode = map['code']?.toString();
      httpStatus = (map['httpStatus'] as num?)?.toInt();
      isBuffering = false;
      notifyListeners();
      return;
    }
    if (type != 'state') return;
    final posMs = (map['positionMs'] as num?)?.toInt() ?? 0;
    final durMs = (map['durationMs'] as num?)?.toInt() ?? 0;
    final bufMs = (map['bufferedMs'] as num?)?.toInt() ?? 0;
    final completedNow = map['completed'] == true;
    position = Duration(milliseconds: posMs < 0 ? 0 : posMs);
    duration = Duration(milliseconds: durMs < 0 ? 0 : durMs);
    buffered = Duration(milliseconds: bufMs < 0 ? 0 : bufMs);
    isPlaying = map['isPlaying'] == true;
    isBuffering = map['isBuffering'] == true;
    completed = completedNow;
    speed = (map['speed'] as num?)?.toDouble() ?? speed;
    videoWidth = (map['videoWidth'] as num?)?.toInt() ?? videoWidth;
    videoHeight = (map['videoHeight'] as num?)?.toInt() ?? videoHeight;
    if (duration > Duration.zero || videoWidth > 0 || position > Duration.zero) {
      isInitialized = true;
    }
    notifyListeners();
  }

  Future<void> open(
    String url,
    Map<String, String> headers, {
    Duration startPosition = Duration.zero,
    bool autoPlay = true,
  }) async {
    await initialize();
    _failedForEpoch = false;
    error = null;
    errorCode = null;
    httpStatus = null;
    isInitialized = false;
    completed = false;
    isBuffering = true;
    position = startPosition;
    duration = Duration.zero;
    buffered = Duration.zero;
    notifyListeners();
    await _method.invokeMethod('open', <String, dynamic>{
      'url': url,
      'headers': headers,
      'startPositionMs': startPosition.inMilliseconds,
      'autoPlay': autoPlay,
    });
  }

  Future<void> play() async {
    if (_disposed) return;
    await _method.invokeMethod('play');
  }

  Future<void> pause() async {
    if (_disposed) return;
    await _method.invokeMethod('pause');
  }

  Future<void> seek(Duration target) async {
    if (_disposed) return;
    final safe = target < Duration.zero ? Duration.zero : target;
    position = safe;
    notifyListeners();
    await _method.invokeMethod('seek', <String, dynamic>{
      'positionMs': safe.inMilliseconds,
    });
  }

  Future<void> setSpeed(double value) async {
    if (_disposed) return;
    speed = value;
    notifyListeners();
    await _method.invokeMethod('setSpeed', <String, dynamic>{'speed': value});
  }

  Future<void> setVolume(double value) async {
    if (_disposed) return;
    await _method.invokeMethod('setVolume', <String, dynamic>{'volume': value});
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final sub = _subscription;
    _subscription = null;
    await sub?.cancel();
    try {
      await _method.invokeMethod('dispose');
    } catch (_) {}
    textureId = null;
    super.dispose();
  }
}
