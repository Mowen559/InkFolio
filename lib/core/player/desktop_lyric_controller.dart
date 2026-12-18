import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../database/app_database.dart';
import 'audio_service.dart';

/// 桌面独立悬浮歌词持久化偏好配置
class DesktopLyricPrefs {
  final bool enabled;
  final bool locked;
  final double opacity;
  final double fontSize;
  final int? x;
  final int? y;

  const DesktopLyricPrefs({
    this.enabled = false,
    this.locked = false,
    this.opacity = 0.84,
    this.fontSize = 22.0,
    this.x,
    this.y,
  });

  DesktopLyricPrefs copyWith({
    bool? enabled,
    bool? locked,
    double? opacity,
    double? fontSize,
    int? x,
    int? y,
  }) =>
      DesktopLyricPrefs(
        enabled: enabled ?? this.enabled,
        locked: locked ?? this.locked,
        opacity: (opacity ?? this.opacity).clamp(0.35, 1.0),
        fontSize: (fontSize ?? this.fontSize).clamp(16.0, 36.0),
        x: x ?? this.x,
        y: y ?? this.y,
      );

  factory DesktopLyricPrefs.fromJson(Map<String, dynamic> j) => DesktopLyricPrefs(
        enabled: j['enabled'] == true,
        locked: j['locked'] == true,
        opacity: ((j['opacity'] as num?)?.toDouble() ?? 0.84).clamp(0.35, 1.0),
        fontSize: ((j['fontSize'] as num?)?.toDouble() ?? 22.0).clamp(16.0, 36.0),
        x: (j['x'] as num?)?.toInt(),
        y: (j['y'] as num?)?.toInt(),
      );

  Map<String, dynamic> toJson() => {
        'enabled': enabled,
        'locked': locked,
        'opacity': opacity,
        'fontSize': fontSize,
        if (x != null) 'x': x,
        if (y != null) 'y': y,
      };
}

/// 跨端桌面悬浮歌词通道控制器（监听 AudioService 实时歌词行并去重增量同步至原生置顶窗口）
class DesktopLyricController extends ChangeNotifier {
  DesktopLyricController._();
  static final DesktopLyricController instance = DesktopLyricController._();

  static const String storageKey = 'sys_desktop_lyric_prefs_v1';
  static const MethodChannel defaultChannel = MethodChannel('deepcloud/desktop_lyric');

  DesktopLyricPrefs _prefs = const DesktopLyricPrefs();
  bool _loaded = false;
  bool _attached = false;
  bool _pendingResetBounds = false;
  String _lastSyncFingerprint = '';
  AudioService? _audio;

  Future<String?> Function(String key)? _readStorage;
  Future<void> Function(String key, String value)? _writeStorage;
  Future<dynamic> Function(String method, Map<String, dynamic> args)? _invokeChannel;

  DesktopLyricPrefs get prefs => _prefs;
  bool get isEnabled => _prefs.enabled;
  bool get isLocked => _prefs.locked;

  static bool get isDesktopSupported => !kIsWeb && (Platform.isWindows || Platform.isMacOS || Platform.isLinux);
  static bool get isWindowsTaskbarMode => !kIsWeb && Platform.isWindows;

  @visibleForTesting
  void bindForTesting({
    Future<String?> Function(String key)? read,
    Future<void> Function(String key, String value)? write,
    Future<dynamic> Function(String method, Map<String, dynamic> args)? invoke,
  }) {
    _readStorage = read;
    _writeStorage = write;
    _invokeChannel = invoke;
  }

  @visibleForTesting
  void resetForTesting() {
    detach();
    _prefs = const DesktopLyricPrefs();
    _loaded = false;
    _lastSyncFingerprint = '';
    _readStorage = null;
    _writeStorage = null;
    _invokeChannel = null;
    notifyListeners();
  }

  Future<void> initAndAttach(AudioService audio, {bool forcePlatformSupport = false}) async {
    if (!forcePlatformSupport && !isDesktopSupported) return;
    await ensureLoaded();
    if (!_attached) {
      _attached = true;
      _audio = audio;
      audio.addListener(_onAudioChanged);
      defaultChannel.setMethodCallHandler(_handleNativeCall);
    }
    if (_prefs.enabled && audio.currentTrack != null) {
      await syncNow(force: true);
    }
  }

  void detach() {
    _audio?.removeListener(_onAudioChanged);
    _audio = null;
    _attached = false;
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final raw = await (_readStorage != null ? _readStorage!(storageKey) : AppDatabase.instance.getVar(storageKey));
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          _prefs = DesktopLyricPrefs.fromJson(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {}
  }

  Future<void> setEnabled(bool enabled) async {
    await ensureLoaded();
    if (_prefs.enabled == enabled) return;
    _prefs = _prefs.copyWith(enabled: enabled);
    notifyListeners();
    await _persist();
    await syncNow(force: true);
  }

  Future<void> toggleEnabled() => setEnabled(!_prefs.enabled);

  Future<void> setLocked(bool locked) async {
    await ensureLoaded();
    if (_prefs.locked == locked) return;
    _prefs = _prefs.copyWith(locked: locked);
    notifyListeners();
    await _persist();
    await syncNow(force: true);
  }

  Future<void> toggleLocked() => setLocked(!_prefs.locked);

  Future<void> resetPosition() async {
    await ensureLoaded();
    _prefs = DesktopLyricPrefs(
      enabled: _prefs.enabled,
      locked: _prefs.locked,
      opacity: _prefs.opacity,
      fontSize: _prefs.fontSize,
    );
    _pendingResetBounds = true;
    notifyListeners();
    await _persist();
    await syncNow(force: true);
  }

  Future<void> updateAppearance({double? opacity, double? fontSize}) async {
    await ensureLoaded();
    _prefs = _prefs.copyWith(opacity: opacity, fontSize: fontSize);
    notifyListeners();
    await _persist();
    await syncNow(force: true);
  }

  void _onAudioChanged() => unawaited(syncNow());

  Map<String, dynamic> buildPayload(AudioService? audio, {bool? forceTaskbarMode}) {
    final track = audio?.currentTrack;
    final hasTrack = track != null;
    final taskbarMode = forceTaskbarMode ?? isWindowsTaskbarMode;
    final primary = !hasTrack
        ? ''
        : (audio!.currentLyricLine.trim().isNotEmpty
            ? audio.currentLyricLine.trim()
            : '${track.title}${track.artist.isNotEmpty && track.artist != "未知歌手" ? " · ${track.artist}" : ""}');
    final secondary = !hasTrack
        ? ''
        : (audio!.nextLyricLine.trim().isNotEmpty
            ? audio.nextLyricLine.trim()
            : (audio.currentLyricLine.trim().isNotEmpty ? track.title : (audio.isPlaying ? 'DeepCloud 音频舞台' : '已暂停')));
    return {
      'visible': _prefs.enabled && hasTrack,
      'primary': primary,
      'secondary': secondary,
      'trackTitle': track?.title ?? '',
      'isPlaying': audio?.isPlaying ?? false,
      'taskbarMode': taskbarMode,
      'locked': _prefs.locked,
      'opacity': _prefs.opacity,
      'fontSize': _prefs.fontSize,
      if (_pendingResetBounds) ...{'x': -1, 'y': -1} else ...{
        if (_prefs.x != null) 'x': _prefs.x,
        if (_prefs.y != null) 'y': _prefs.y,
      },
    };
  }

  Future<void> syncNow({bool force = false}) async {
    final payload = buildPayload(_audio);
    _pendingResetBounds = false;
    final fp = jsonEncode(payload);
    if (!force && fp == _lastSyncFingerprint) return;
    _lastSyncFingerprint = fp;
    await _send(payload['visible'] == true ? 'updateLyricState' : 'hideLyricWindow', payload);
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    final map = call.arguments is Map ? Map<String, dynamic>.from(call.arguments as Map) : const <String, dynamic>{};
    switch (call.method) {
      case 'onBoundsChanged':
        final nx = (map['x'] as num?)?.toInt();
        final ny = (map['y'] as num?)?.toInt();
        if (nx != null && ny != null) {
          _prefs = _prefs.copyWith(x: nx, y: ny);
          unawaited(_persist());
        }
        return true;
      case 'onAction':
        final action = '${map['action'] ?? ''}';
        if (action == 'close') {
          await setEnabled(false);
        } else if (action == 'unlock') {
          await setLocked(false);
        } else if (action == 'lock') {
          await setLocked(true);
        } else if (action == 'resetPosition') {
          _prefs = DesktopLyricPrefs(
            enabled: _prefs.enabled,
            locked: _prefs.locked,
            opacity: _prefs.opacity,
            fontSize: _prefs.fontSize,
          );
          notifyListeners();
          unawaited(_persist());
        } else if (action == 'togglePlay') {
          await _audio?.togglePlayPause();
        } else if (action == 'next') {
          await _audio?.next();
        } else if (action == 'prev') {
          await _audio?.previous();
        }
        return true;
      default:
        return null;
    }
  }

  Future<void> _send(String method, Map<String, dynamic> args) async {
    try {
      if (_invokeChannel != null) {
        await _invokeChannel!(method, args);
      } else {
        await defaultChannel.invokeMethod(method, args);
      }
    } catch (_) {}
  }

  Future<void> _persist() async {
    try {
      final raw = jsonEncode(_prefs.toJson());
      if (_writeStorage != null) {
        await _writeStorage!(storageKey, raw);
      } else {
        await AppDatabase.instance.putVar(storageKey, raw);
      }
    } catch (_) {}
  }
}
