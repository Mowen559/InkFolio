import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../device/tv_edition_profile.dart';
import '../database/app_database.dart';
import '../history/history_display_formatter.dart';
import '../history/history_episode_snapshot.dart';
import 'active_media_coordinator.dart';
import 'danmaku_service.dart';
import 'm3u8_quality_service.dart';
import 'player_lifecycle_guard.dart';
import 'player_stall_watchdog.dart';

/// 移交至应用内悬浮小窗的完整播放会话（支持零卡顿还原回全屏播放器）
class VideoPipSession {
  final Player player;
  final VideoController controller;
  final String videoUrl;
  final String? sourceUrl;
  final String title;
  final String? seriesTitle;
  final String? ruleTitle;
  final String? detailUrl;
  final String? detailInlineRule;
  final Map<String, dynamic>? detailExtra;
  final List<Map<String, String>>? episodes;
  final int currentEpIndex;
  final List<M3u8Track> m3u8Tracks;
  final M3u8Track? currentTrack;
  final Map<String, String> currentHeaders;
  final double playbackRate;
  final List<DanmakuItem> danmakuList;
  final bool danmakuEnabled;
  final double danmakuOpacity;
  final double danmakuFontSize;
  final double danmakuDisplayArea;
  final String? resolvedPlayUrl;
  final Duration lastPosition;
  final Duration bufferPosition;
  final bool wasPlaying;
  final BoxFit fitMode;
  final double volume;
  final bool isMediaOpened;

  VideoPipSession({
    required this.player,
    required this.controller,
    required this.videoUrl,
    this.sourceUrl,
    required this.title,
    this.seriesTitle,
    this.ruleTitle,
    this.detailUrl,
    this.detailInlineRule,
    this.detailExtra,
    this.episodes,
    this.currentEpIndex = 0,
    this.m3u8Tracks = const [],
    this.currentTrack,
    this.currentHeaders = const {},
    this.playbackRate = 1.0,
    this.danmakuList = const [],
    this.danmakuEnabled = true,
    this.danmakuOpacity = 0.85,
    this.danmakuFontSize = 15.0,
    this.danmakuDisplayArea = 1.0,
    this.resolvedPlayUrl,
    this.lastPosition = Duration.zero,
    this.bufferPosition = Duration.zero,
    this.wasPlaying = true,
    this.fitMode = BoxFit.contain,
    this.volume = 80.0,
    this.isMediaOpened = true,
  });

  /// 返回携带最新播放快照的会话副本（用于小窗还原大屏时的零漂移锚点）
  VideoPipSession copyWithSnapshot({
    Duration? lastPosition,
    Duration? bufferPosition,
    bool? wasPlaying,
  }) {
    return VideoPipSession(
      player: player,
      controller: controller,
      videoUrl: videoUrl,
      sourceUrl: sourceUrl,
      title: title,
      seriesTitle: seriesTitle,
      ruleTitle: ruleTitle,
      detailUrl: detailUrl,
      detailInlineRule: detailInlineRule,
      detailExtra: detailExtra,
      episodes: episodes,
      currentEpIndex: currentEpIndex,
      m3u8Tracks: m3u8Tracks,
      currentTrack: currentTrack,
      currentHeaders: currentHeaders,
      playbackRate: playbackRate,
      danmakuList: danmakuList,
      danmakuEnabled: danmakuEnabled,
      danmakuOpacity: danmakuOpacity,
      danmakuFontSize: danmakuFontSize,
      danmakuDisplayArea: danmakuDisplayArea,
      resolvedPlayUrl: resolvedPlayUrl,
      lastPosition: lastPosition ?? this.lastPosition,
      bufferPosition: bufferPosition ?? this.bufferPosition,
      wasPlaying: wasPlaying ?? this.wasPlaying,
      fitMode: fitMode,
      volume: volume,
      isMediaOpened: isMediaOpened,
    );
  }
}

/// 系统画中画准入与未起播兜底退出策略（纯函数，便于单测验证）
class SystemPipReadiness {
  SystemPipReadiness._();

  /// 仅当视频已出首帧、未在解析、无报错且处于播放中时，才允许切回桌面自动进入系统画中画
  static bool shouldAllowAutoPip({
    required bool embeddedMode,
    required bool handedOffToPip,
    required bool isInitialized,
    required bool hasRenderedFirstFrame,
    required bool resolvingSource,
    required bool hasPlaybackError,
    required bool isPlaying,
  }) {
    if (embeddedMode || handedOffToPip) return false;
    return isInitialized &&
        hasRenderedFirstFrame &&
        !resolvingSource &&
        !hasPlaybackError &&
        isPlaying;
  }

  /// 是否允许手动点击触发系统画中画（未加载出首帧或解析/出错期间禁止拉起，避免卡死）
  static bool canEnterManualPip({
    required bool isInitialized,
    required bool hasRenderedFirstFrame,
    required bool resolvingSource,
    required bool hasPlaybackError,
  }) {
    return isInitialized &&
        hasRenderedFirstFrame &&
        !resolvingSource &&
        !hasPlaybackError;
  }

  /// 视频尚未出首帧或已播放失败时，若未打开选集抽屉，系统返回键应直接退出播放器
  static bool shouldAllowDirectExit({
    required bool hasRenderedFirstFrame,
    required bool hasPlaybackError,
    required bool showEpisodeDrawer,
  }) {
    if (showEpisodeDrawer) return false;
    return !hasRenderedFirstFrame || hasPlaybackError;
  }
}

/// 跨端视频小窗与 Android 原生画中画 (PiP) 中枢
class VideoPipManager extends ChangeNotifier {
  VideoPipManager._();
  static final VideoPipManager instance = VideoPipManager._();

  static const MethodChannel _pipChannel = MethodChannel('deepcloud/pip');

  VideoPipSession? _session;
  Rect? _morphFromRect;
  int? _pipVideoSlotToken;
  bool _channelInitialized = false;
  bool? _lastAutoPipEnabled;
  final ValueNotifier<bool> isInSystemPip = ValueNotifier<bool>(false);
  final ValueNotifier<int> systemPipDismissedTick = ValueNotifier<int>(0);

  VideoPipSession? get session => _session;
  Rect? get morphFromRect => _morphFromRect;
  bool get hasActivePip => _session != null;
  void clearMorphFromRect() { _morphFromRect = null; }

  void ensureChannelInitialized() {
    if (_channelInitialized) return;
    _channelInitialized = true;
    ActiveMediaCoordinator.instance.registerPipCloseHandler(() => unawaited(closePip()));
    _pipChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSystemPipChanged') {
        final active = call.arguments == true;
        if (isInSystemPip.value != active) {
          isInSystemPip.value = active;
          notifyListeners();
        }
      } else if (call.method == 'onSystemPipDismissed') {
        isInSystemPip.value = false;
        systemPipDismissedTick.value = systemPipDismissedTick.value + 1;
        notifyListeners();
      } else if (call.method == 'onSystemPipAction' && hasActivePip) {
        final cmd = call.arguments as String?;
        if (cmd == 'pause') {
          unawaited(pausePip());
        } else if (cmd == 'play') {
          final s = _session;
          if (s != null && !s.player.state.playing) unawaited(togglePlayPause());
        }
      }
    });
  }

  /// 开启应用内悬浮小窗（关闭 PlayerPage 后继续在其他页面边看边刷）
  void enterInAppPip(VideoPipSession session, {Rect? morphFromRect}) {
    ensureChannelInitialized();
    final previous = _session;
    if (previous != null && !identical(previous.player, session.player)) {
      disposePlayerSafely(previous.player);
    }
    _morphFromRect = morphFromRect;
    _session = session;
    _pipVideoSlotToken = ActiveMediaCoordinator.instance.claimVideoSlot(
      player: session.player, onPause: pausePip,
      isHandoff: true,
    );
    notifyListeners();
  }

  /// 暂停应用内小窗播放并保留会话与进度，供音频抢占焦点后无损恢复
  Future<void> pausePip() async {
    final s = _session;
    if (s == null) return;
    try {
      await s.player.pause();
    } catch (_) {}
  }

  /// 取回会话并退出应用内小窗，用于无损还原到全屏 PlayerPage
  VideoPipSession? takeSession() {
    final s = _session;
    if (s == null) return null;
    _session = null;
    _pipVideoSlotToken = null;
    notifyListeners();
    return s;
  }

  /// 彻底关闭应用内小窗并释放底层解码器 (规范 6.3: 退出前保存最后有效播放进度)
  Future<void> closePip() async {
    final s = _session;
    if (s == null) return;
    final token = _pipVideoSlotToken;
    _session = null;
    _pipVideoSlotToken = null;
    notifyListeners();
    try {
      final isLive = PlayerStallWatchdog.isLikelyLiveUrl(s.resolvedPlayUrl ?? s.videoUrl);
      final pos = s.player.state.position.inSeconds;
      final dur = s.player.state.duration.inSeconds;
      if (!isLive && pos > 3 && s.detailUrl != null && s.detailUrl!.isNotEmpty) {
        final hasValidEp = s.episodes != null && s.currentEpIndex >= 0 && s.currentEpIndex < s.episodes!.length;
        final rawEp = hasValidEp ? s.episodes![s.currentEpIndex]['title'] : null;
        final epSourceUrl = hasValidEp ? (s.episodes![s.currentEpIndex]['url'] ?? '') : (s.sourceUrl ?? '');
        final parsed = HistoryDisplayFormatter.extractSeriesAndEpisode(
          rawTitle: s.title,
          explicitSeriesTitle: s.seriesTitle,
          episodeTitle: rawEp,
          ruleTitle: s.ruleTitle,
          episodeIndex: s.currentEpIndex,
          episodeCount: s.episodes?.length ?? 0,
        );
        unawaited(AppDatabase.instance.recordHistory(
          ruleTitle: s.ruleTitle ?? '未知规则',
          seriesTitle: parsed.seriesTitle,
          episodeTitle: parsed.episodeTitle,
          detailUrl: s.detailUrl!,
          videoUrl: s.currentTrack?.url ?? s.videoUrl,
          picUrl: HistoryEpisodeSnapshot.extractPersistedCoverUrl(s.detailExtra ?? const {}),
          mediaType: 'video',
          sourceUrl: epSourceUrl,
          extraJson: HistoryEpisodeSnapshot.encodeVideoExtra(
            episodes: s.episodes,
            episodeIndex: s.currentEpIndex,
            inlineRule: s.detailInlineRule,
            detailExtra: s.detailExtra,
          ),
          progress: pos,
          duration: dur,
        ));
      }
    } catch (_) {
    } finally {
      ActiveMediaCoordinator.instance.releaseVideoSlot(token);
      disposePlayerSafely(s.player);
    }
  }

  /// 小窗内快速播放/暂停（恢复播放时自动夺回媒体焦点并暂停冲突音频）
  Future<void> togglePlayPause() async {
    final s = _session;
    if (s == null) return;
    try {
      final wasPlaying = s.player.state.playing;
      if (!wasPlaying) {
        if (ActiveMediaCoordinator.instance.isSlotActive(_pipVideoSlotToken)) {
          ActiveMediaCoordinator.instance.notifyVideoResumed(_pipVideoSlotToken);
        } else {
          _pipVideoSlotToken = ActiveMediaCoordinator.instance.claimVideoSlot(
            player: s.player, onPause: pausePip,
            isHandoff: false,
            pauseAudio: true,
          );
        }
      }
      await s.player.playOrPause();
    } catch (_) {}
  }

  /// 小窗内相对快进/快退
  Future<void> seekRelative(Duration delta) async {
    final s = _session;
    if (s == null) return;
    try {
      final dur = s.player.state.duration;
      var target = s.player.state.position + delta;
      if (target < Duration.zero) target = Duration.zero;
      if (dur > Duration.zero && target > dur) target = dur;
      await s.player.seek(target);
    } catch (_) {}
  }

  /// Android 系统级画中画是否可用
  Future<bool> isSystemPipSupported() async {
    if (kIsWeb || !Platform.isAndroid || !TvEditionProfile.enableFloatingPip) return false;
    ensureChannelInitialized();
    try {
      final res = await _pipChannel.invokeMethod<bool>('isSystemPipSupported');
      return res == true;
    } catch (_) {
      return false;
    }
  }

  /// 触发 Android 原生系统画中画 (切出 App 仍可悬浮观看)
  Future<bool> enterSystemPip({int width = 16, int height = 9}) async {
    if (kIsWeb || !Platform.isAndroid || !TvEditionProfile.enableFloatingPip) return false;
    ensureChannelInitialized();
    try {
      final res = await _pipChannel.invokeMethod<bool>('enterSystemPip', {
        'width': width,
        'height': height,
      });
      return res == true;
    } catch (_) {
      return false;
    }
  }

  /// 设置在播放器页面按 Home 键离开 App 时是否自动进入 Android 系统画中画
  Future<void> setAutoPipOnLeave(bool enabled, {bool force = false}) async {
    if (kIsWeb || !Platform.isAndroid || !TvEditionProfile.enableFloatingPip) return;
    ensureChannelInitialized();
    if (!force && _lastAutoPipEnabled == enabled) return;
    try {
      await _pipChannel.invokeMethod('setAutoPipOnLeave', {'enabled': enabled});
      _lastAutoPipEnabled = enabled;
    } catch (_) {}
  }

  /// 按当前播放就绪状态同步自动系统画中画开关
  Future<void> syncAutoPipPolicy({
    required bool embeddedMode,
    required bool handedOffToPip,
    required bool isInitialized,
    required bool hasRenderedFirstFrame,
    required bool resolvingSource,
    required bool hasPlaybackError,
    required bool isPlaying,
    String? title,
    bool? canPrev,
    bool? canNext,
  }) async {
    final allow = SystemPipReadiness.shouldAllowAutoPip(
      embeddedMode: embeddedMode,
      handedOffToPip: handedOffToPip,
      isInitialized: isInitialized,
      hasRenderedFirstFrame: hasRenderedFirstFrame,
      resolvingSource: resolvingSource,
      hasPlaybackError: hasPlaybackError,
      isPlaying: isPlaying,
    );
    await setAutoPipOnLeave(allow);
    if (allow || isInSystemPip.value) {
      await updateKeepaliveMeta(title: title, isPlaying: isPlaying, canPrev: canPrev, canNext: canNext);
    }
  }

  String? _lastMetaKey;

  @visibleForTesting
  Future<void> Function(String method, Map<String, dynamic> args)? debugInvokeOverride;

  @visibleForTesting
  void resetKeepaliveForTest() {
    _lastAutoPipEnabled = null;
    _lastMetaKey = null;
    debugInvokeOverride = null;
  }

  /// 同步当前标题、播放态与选集可用态至 Android 系统画中画及前台保活通知（带去重）
  Future<void> updateKeepaliveMeta({
    String? title,
    required bool isPlaying,
    bool? canPrev,
    bool? canNext,
  }) async {
    if (debugInvokeOverride == null && (kIsWeb || !Platform.isAndroid || !TvEditionProfile.enableFloatingPip)) return;
    final cleanTitle = (title ?? session?.title ?? '').trim();
    final key = '$cleanTitle|$isPlaying|${canPrev ?? ''}|${canNext ?? ''}';
    if (_lastMetaKey == key) return;
    _lastMetaKey = key;
    final args = <String, dynamic>{
      if (cleanTitle.isNotEmpty) 'title': cleanTitle,
      'isPlaying': isPlaying,
      if (canPrev != null) 'canPrev': canPrev,
      if (canNext != null) 'canNext': canNext,
    };
    try {
      if (debugInvokeOverride != null) {
        await debugInvokeOverride!('updateKeepaliveMeta', args);
      } else {
        ensureChannelInitialized();
        await _pipChannel.invokeMethod('updateKeepaliveMeta', args);
      }
    } catch (_) {}
  }

  /// 向原生查询并校正当前真实的系统画中画状态，防止回到前台后控制栏仍被误隐藏
  Future<bool> syncSystemPipState() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    ensureChannelInitialized();
    try {
      final active = await _pipChannel.invokeMethod<bool>('isInSystemPip') == true;
      if (isInSystemPip.value != active) {
        isInSystemPip.value = active;
        notifyListeners();
      }
      return active;
    } catch (_) {
      return isInSystemPip.value;
    }
  }
}
