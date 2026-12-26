import 'dart:async';

import 'package:flutter/material.dart';

import 'active_media_coordinator.dart';
import 'audio_service.dart';

/// 全局剧集点击防连点与全屏音/视频播放器单实例路由守卫
///
/// 解决以下两类并发重复弹出多个播放器的问题：
/// 1. 剧集点击需要异步执行 `@lazyRule=`、`js:`、网页嗅探或 `resolvePlayPipeline` 时，
///    普通短时节流在异步耗时期间失效，导致多次点击并发完成后相继压入多个播放器；
/// 2. 不同入口直接 `Navigator.push('/player' / AudioStagePage)` 时缺乏全局活动路由计数，
///    导致多个全屏 `PlayerPage` / `AudioStagePage` 叠栈并产生双音画重音。
class PlayerLaunchGuard {
  PlayerLaunchGuard._();

  static final Object _actionZoneKey = Object();

  static int _activeActionCount = 0;
  static int _actionGeneration = 0;
  static DateTime? _activeActionStartedAt;
  static final Map<String, DateTime> _inFlightKeys = {};
  static String? _lastCompletedActionKey;
  static DateTime? _lastCompletedActionAt;

  static int _activeVideoRoutes = 0;
  static DateTime? _lastVideoPushAt;

  static int _activeAudioStageRoutes = 0;
  static DateTime? _lastAudioPushAt;
  static String? _lastAudioTrackKey;
  static DateTime? _lastAudioTrackAt;

  static const Duration _actionLeaseTimeout = Duration(seconds: 6);
  static const Duration _actionCooldown = Duration(milliseconds: 450);
  static const Duration _routeDebounce = Duration(milliseconds: 500);
  static const Duration _sameAudioWindow = Duration(milliseconds: 1200);

  static int get activeVideoRouteCount => _activeVideoRoutes;

  static int get activeAudioStageCount => _activeAudioStageRoutes;

  static int get activeActionCount => _activeActionCount;

  static int get currentGeneration => _actionGeneration;

  static int bumpGeneration() => ++_actionGeneration;

  static bool isCurrentGeneration(int token) => token == _actionGeneration;

  @visibleForTesting
  static void resetForTest() {
    _activeActionCount = 0;
    _actionGeneration = 0;
    _activeActionStartedAt = null;
    _inFlightKeys.clear();
    _lastCompletedActionKey = null;
    _lastCompletedActionAt = null;
    _activeVideoRoutes = 0;
    _lastVideoPushAt = null;
    _activeAudioStageRoutes = 0;
    _lastAudioPushAt = null;
    _lastAudioTrackKey = null;
    _lastAudioTrackAt = null;
  }

  /// 是否正在进行顶层非重入动作解析或已超出短时防抖窗口
  static bool get isActionBusy {
    if (_activeActionCount <= 0) return false;
    final started = _activeActionStartedAt;
    if (started != null && DateTime.now().difference(started) > _actionLeaseTimeout) {
      _activeActionCount = 0;
      _activeActionStartedAt = null;
      return false;
    }
    return true;
  }

  /// 顶层交互/选集点击单飞门禁（按条目 dedupeKey 隔离，不同条目互不阻塞；同一调用链内递归自动放行）
  static Future<T?> runGuardedAction<T>(
    FutureOr<T> Function() action, {
    String? dedupeKey,
  }) async {
    if (Zone.current[_actionZoneKey] == true) {
      return await action();
    }
    final now = DateTime.now();
    _inFlightKeys.removeWhere((_, startedAt) => now.difference(startedAt) > _actionLeaseTimeout);
    final effectiveKey = (dedupeKey != null && dedupeKey.isNotEmpty) ? dedupeKey : null;
    if (effectiveKey == null && isActionBusy) {
      debugPrint('[PlayerLaunchGuard] 拦截并发重复点击 (busy)');
      return null;
    }
    if (effectiveKey != null && _inFlightKeys.containsKey(effectiveKey)) {
      debugPrint('[PlayerLaunchGuard] 拦截同条目并发重复点击 ($effectiveKey)');
      return null;
    }
    if (effectiveKey != null &&
        _lastCompletedActionKey == effectiveKey &&
        _lastCompletedActionAt != null &&
        now.difference(_lastCompletedActionAt!) < _actionCooldown) {
      debugPrint('[PlayerLaunchGuard] 拦截短时连点冷却期动作 ($effectiveKey)');
      return null;
    }

    _activeActionCount++;
    _actionGeneration++;
    _activeActionStartedAt = now;
    if (effectiveKey != null) _inFlightKeys[effectiveKey] = now;
    try {
      return await runZoned(
        () async => await action(),
        zoneValues: <Object?, Object?>{_actionZoneKey: true},
      );
    } finally {
      if (effectiveKey != null) _inFlightKeys.remove(effectiveKey);
      if (_activeActionCount > 0) {
        _activeActionCount--;
      }
      if (_activeActionCount == 0) {
        _activeActionStartedAt = null;
      }
      if (effectiveKey != null) {
        _lastCompletedActionKey = effectiveKey;
        _lastCompletedActionAt = DateTime.now();
      }
    }
  }

  /// 当前是否允许压入新的全屏视频播放器
  static bool canPushVideoPlayer() {
    if (_activeVideoRoutes > 0) {
      debugPrint('[PlayerLaunchGuard] 全屏视频播放器已在运行/切换中，拦截重复打开');
      return false;
    }
    final last = _lastVideoPushAt;
    if (last != null && DateTime.now().difference(last) < _routeDebounce) {
      debugPrint('[PlayerLaunchGuard] 拦截 500ms 内重复全屏视频拉起');
      return false;
    }
    return true;
  }

  /// 独占式压入命名路由 `/player`
  static Future<T?> pushNamedVideoPlayer<T extends Object?>(
    BuildContext context, {
    required Map<String, dynamic> arguments,
  }) {
    if (!context.mounted) {
      return Future<T?>.value(null);
    }
    return pushNamedVideoPlayerWithNavigator<T>(
      Navigator.of(context),
      arguments: arguments,
    );
  }

  /// 独占式通过 [NavigatorState] 压入命名路由 `/player`（供全局悬浮窗等无局部路由上下文场景复用）
  static Future<T?> pushNamedVideoPlayerWithNavigator<T extends Object?>(
    NavigatorState? navigator, {
    required Map<String, dynamic> arguments,
    bool pauseExistingVideo = true,
  }) {
    if (navigator == null || !navigator.mounted || !canPushVideoPlayer()) {
      return Future<T?>.value(null);
    }
    if (pauseExistingVideo) ActiveMediaCoordinator.instance.pauseActiveVideo();
    return _trackVideoPush<T>(() => navigator.pushNamed<T>('/player', arguments: arguments));
  }

  /// 独占式压入自定义全屏视频 `Route`
  static Future<T?> pushVideoPlayerRoute<T extends Object?>(
    BuildContext context,
    Route<T> route, {
    bool rootNavigator = false,
    bool pauseExistingVideo = true,
  }) {
    if (!context.mounted || !canPushVideoPlayer()) {
      return Future<T?>.value(null);
    }
    if (pauseExistingVideo) ActiveMediaCoordinator.instance.pauseActiveVideo();
    final navigator = Navigator.of(context, rootNavigator: rootNavigator);
    return _trackVideoPush<T>(() => navigator.push<T>(route));
  }

  /// 使用已知 Navigator 独占式压入自定义全屏视频 `Route`（供小窗形变展开使用）
  static Future<T?> pushVideoPlayerRouteWithNavigator<T extends Object?>(
    NavigatorState? navigator,
    Route<T> route, {
    bool pauseExistingVideo = true,
  }) {
    if (navigator == null || !navigator.mounted || !canPushVideoPlayer()) {
      return Future<T?>.value(null);
    }
    if (pauseExistingVideo) ActiveMediaCoordinator.instance.pauseActiveVideo();
    return _trackVideoPush<T>(() => navigator.push<T>(route));
  }

  static Future<T?> _trackVideoPush<T extends Object?>(
    Future<T?> Function() pushFn,
  ) {
    _activeVideoRoutes++;
    _lastVideoPushAt = DateTime.now();
    try {
      return pushFn().whenComplete(() {
        if (_activeVideoRoutes > 0) _activeVideoRoutes--;
        _lastVideoPushAt = null;
      });
    } catch (_) {
      if (_activeVideoRoutes > 0) _activeVideoRoutes--;
      _lastVideoPushAt = null;
      rethrow;
    }
  }

  /// 判断短时重复同曲触发是否应忽略（已打开舞台时允许切播不同曲目，屏蔽迟到的同曲双触发）
  static bool shouldSkipDuplicateAudioTrack(String url, String title) {
    final key = '${url.trim()}|${title.trim()}';
    final now = DateTime.now();
    final isSame = key == _lastAudioTrackKey &&
        _lastAudioTrackAt != null &&
        now.difference(_lastAudioTrackAt!) < _sameAudioWindow;
    if (isSame && (AudioService.instance.isStageOpen || _activeAudioStageRoutes > 0)) {
      debugPrint('[PlayerLaunchGuard] 拦截短时重复同曲拉起: $title');
      return true;
    }
    _lastAudioTrackKey = key;
    _lastAudioTrackAt = now;
    return false;
  }

  /// 独占式压入 `AudioStagePage`（若音频舞台已打开或正在切换，则不再重复压栈）
  static Future<T?> pushAudioStageIfClosed<T extends Object?>(
    NavigatorState navigator,
    Route<T> Function() routeBuilder,
  ) {
    final now = DateTime.now();
    if (AudioService.instance.isStageOpen || _activeAudioStageRoutes > 0) {
      return Future<T?>.value(null);
    }
    if (_lastAudioPushAt != null && now.difference(_lastAudioPushAt!) < _routeDebounce) {
      return Future<T?>.value(null);
    }
    _activeAudioStageRoutes++;
    _lastAudioPushAt = now;
    AudioService.instance.isStageOpen = true;
    try {
      return navigator.push<T>(routeBuilder()).whenComplete(() {
        if (_activeAudioStageRoutes > 0) _activeAudioStageRoutes--;
        AudioService.instance.isStageOpen = false;
        _lastAudioPushAt = null;
      });
    } catch (_) {
      if (_activeAudioStageRoutes > 0) _activeAudioStageRoutes--;
      AudioService.instance.isStageOpen = false;
      _lastAudioPushAt = null;
      rethrow;
    }
  }
}
