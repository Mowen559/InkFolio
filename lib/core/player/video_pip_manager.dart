import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../database/app_database.dart';
import '../history/history_display_formatter.dart';
import '../history/history_episode_snapshot.dart';
import 'danmaku_service.dart';
import 'm3u8_quality_service.dart';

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
  final String? resolvedPlayUrl;
  final Duration lastPosition;
  final Duration bufferPosition;
  final bool wasPlaying;
  final BoxFit fitMode;
  final double volume;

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
    this.resolvedPlayUrl,
    this.lastPosition = Duration.zero,
    this.bufferPosition = Duration.zero,
    this.wasPlaying = true,
    this.fitMode = BoxFit.contain,
    this.volume = 80.0,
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
      resolvedPlayUrl: resolvedPlayUrl,
      lastPosition: lastPosition ?? this.lastPosition,
      bufferPosition: bufferPosition ?? this.bufferPosition,
      wasPlaying: wasPlaying ?? this.wasPlaying,
      fitMode: fitMode,
      volume: volume,
    );
  }
}

/// 跨端视频小窗与 Android 原生画中画 (PiP) 中枢
class VideoPipManager extends ChangeNotifier {
  VideoPipManager._();
  static final VideoPipManager instance = VideoPipManager._();

  static const MethodChannel _pipChannel = MethodChannel('deepcloud/pip');

  VideoPipSession? _session;
  bool _channelInitialized = false;
  final ValueNotifier<bool> isInSystemPip = ValueNotifier<bool>(false);

  VideoPipSession? get session => _session;
  bool get hasActivePip => _session != null;

  void ensureChannelInitialized() {
    if (_channelInitialized) return;
    _channelInitialized = true;
    _pipChannel.setMethodCallHandler((call) async {
      if (call.method == 'onSystemPipChanged') {
        final active = call.arguments == true;
        isInSystemPip.value = active;
        notifyListeners();
      }
    });
  }

  /// 开启应用内悬浮小窗（关闭 PlayerPage 后继续在其他页面边看边刷）
  void enterInAppPip(VideoPipSession session) {
    ensureChannelInitialized();
    final previous = _session;
    if (previous != null && !identical(previous.player, session.player)) {
      previous.player.dispose();
    }
    _session = session;
    notifyListeners();
  }

  /// 取回会话并退出应用内小窗，用于无损还原到全屏 PlayerPage
  VideoPipSession? takeSession() {
    final s = _session;
    if (s == null) return null;
    _session = null;
    notifyListeners();
    return s;
  }

  /// 彻底关闭应用内小窗并释放底层解码器 (规范 6.3: 退出前保存最后有效播放进度)
  Future<void> closePip() async {
    final s = _session;
    if (s == null) return;
    _session = null;
    notifyListeners();
    try {
      final pos = s.player.state.position.inSeconds;
      final dur = s.player.state.duration.inSeconds;
      if (pos > 3 && s.detailUrl != null && s.detailUrl!.isNotEmpty) {
        final rawEp = s.episodes != null && s.currentEpIndex < s.episodes!.length
            ? s.episodes![s.currentEpIndex]['title']
            : null;
        final epSourceUrl = s.episodes != null && s.currentEpIndex < s.episodes!.length
            ? (s.episodes![s.currentEpIndex]['url'] ?? '')
            : (s.sourceUrl ?? '');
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
      await s.player.dispose();
    } catch (_) {}
  }

  /// 小窗内快速播放/暂停
  Future<void> togglePlayPause() async {
    final s = _session;
    if (s == null) return;
    try {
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
    if (kIsWeb || !Platform.isAndroid) return false;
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
    if (kIsWeb || !Platform.isAndroid) return false;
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
  Future<void> setAutoPipOnLeave(bool enabled) async {
    if (kIsWeb || !Platform.isAndroid) return;
    ensureChannelInitialized();
    try {
      await _pipChannel.invokeMethod('setAutoPipOnLeave', {'enabled': enabled});
    } catch (_) {}
  }
}
