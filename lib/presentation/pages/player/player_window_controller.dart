import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import '../../../core/database/app_database.dart';
import '../../../core/device/device_profile.dart';
import '../../../core/history/history_display_formatter.dart';
import '../../../core/history/history_episode_snapshot.dart';
import '../../../core/player/danmaku_service.dart';
import '../../../core/player/m3u8_quality_service.dart';
import '../../../core/player/video_pip_manager.dart';
import '../../../core/sync/cloud_handoff_service.dart';
import '../../theme/system_ui_style_helper.dart';
import 'player_orientation_helper.dart';

/// 播放器跨平台窗口、全屏、亮度、画中画与退出足迹控制器
///
/// 专职负责屏幕方向、系统沉浸式全屏、硬件亮度通道、应用内小窗移交以及退出时的足迹持久化。
class PlayerWindowController {
  static const MethodChannel _windowChannel = MethodChannel('deepcloud/window');

  /// 初始化方向与系统画中画监听、读取 Android 当前亮度
  static void initWindowPreferences({
    required VoidCallback onSystemPipChanged,
    required void Function(bool supported) onPipSupportDetected,
    required void Function(double brightness) onInitialBrightnessRead,
  }) {
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
      DeviceOrientation.portraitUp,
    ]);

    VideoPipManager.instance.ensureChannelInitialized();
    VideoPipManager.instance.isInSystemPip.addListener(onSystemPipChanged);
    VideoPipManager.instance.setAutoPipOnLeave(false, force: true);
    VideoPipManager.instance.isSystemPipSupported().then(onPipSupportDetected);

    if (!kIsWeb && Platform.isAndroid) {
      _windowChannel.invokeMethod<double>('getBrightness').then((val) {
        if (val != null && val >= 0.01) {
          onInitialBrightnessRead(val.clamp(0.01, 1.0));
        }
      }).catchError((_) {});
    }
  }

  /// 跨平台切换全屏与屏幕方向
  static Future<void> applyFullscreen(bool fullscreen) async {
    DeviceProfile.playerFullscreenNotifier.value = fullscreen;

    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      if (fullscreen) {
        await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
      } else {
        SystemUiStyleHelper.applyEdgeToEdge(brightness: Brightness.dark);
      }
      if (fullscreen) {
        await PlayerOrientationHelper.applyMobileOrientations(
          PlayerOrientationHelper.landscapeOnly,
          fullscreen: true,
        );
      } else {
        await PlayerOrientationHelper.applyMobileOrientations(
          PlayerOrientationHelper.mobilePlayerAllowed,
          fullscreen: false,
        );
      }
    } else if (!kIsWeb && Platform.isWindows) {
      try {
        await _windowChannel.invokeMethod('setFullscreen', {'fullscreen': fullscreen});
      } catch (_) {}
    }
  }

  /// 设置 Android 窗口硬件亮度
  static void applyBrightness(double brightness) {
    if (!kIsWeb && Platform.isAndroid) {
      _windowChannel.invokeMethod('setBrightness', {'brightness': brightness}).catchError((_) {});
    }
  }

  /// 移交播放会话至应用内悬浮小窗画中画
  static Future<void> enterInAppMiniWindow({
    required BuildContext context,
    required bool isFullscreen,
    required Future<void> Function(bool fullscreen, {bool showOsd}) setFullscreen,
    required VoidCallback markHandedOffToPip,
    required Player player,
    required VideoController controller,
    required String videoUrl,
    required String title,
    required String? ruleTitle,
    required String? detailUrl,
    required List<Map<String, String>>? episodes,
    required int currentEpIndex,
    required List<M3u8Track> m3u8Tracks,
    required M3u8Track? currentTrack,
    required Map<String, String> currentHeaders,
    required double playbackRate,
    required List<DanmakuItem> danmakuList,
    required bool danmakuEnabled,
    required String? resolvedPlayUrl,
    String? sourceUrl,
    String? seriesTitle,
    String? detailInlineRule,
    Map<String, dynamic>? detailExtra,
  }) async {
    if (isFullscreen) {
      await setFullscreen(false, showOsd: false);
    }
    markHandedOffToPip();
    VideoPipManager.instance.enterInAppPip(
      VideoPipSession(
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
        resolvedPlayUrl: resolvedPlayUrl,
      ),
    );
    if (context.mounted) {
      Navigator.of(context).pop();
    }
  }

  /// 退出播放器时执行脱机静默足迹保存与云端接力指针上报
  static void saveFinalPlaybackState({
    required bool isResumePending,
    required Duration? pendingResumePosition,
    required Duration position,
    required Duration duration,
    required String? detailUrl,
    required String? ruleTitle,
    required String seriesTitle,
    required String currentVideoUrl,
    required List<Map<String, String>>? episodes,
    required int currentEpIndex,
    String? picUrl,
    String? sourceUrl,
    String? extraJson,
  }) {
    final canSave = !isResumePending &&
        position.inSeconds > 5 &&
        (pendingResumePosition == null || position.inSeconds >= (pendingResumePosition.inSeconds - 5)) &&
        detailUrl != null;
    if (!canSave) return;

    final rawEp = episodes != null && currentEpIndex < episodes.length
        ? (episodes[currentEpIndex]['title'] ?? '')
        : '';
    final parsed = HistoryDisplayFormatter.extractSeriesAndEpisode(
      rawTitle: seriesTitle,
      explicitSeriesTitle: seriesTitle,
      episodeTitle: rawEp,
      ruleTitle: ruleTitle,
      episodeIndex: currentEpIndex,
      episodeCount: episodes?.length ?? 0,
    );

    AppDatabase.instance.recordHistory(
      ruleTitle: ruleTitle ?? '未知规则',
      seriesTitle: parsed.seriesTitle,
      episodeTitle: parsed.episodeTitle,
      detailUrl: detailUrl,
      videoUrl: currentVideoUrl,
      picUrl: picUrl ?? HistoryEpisodeSnapshot.extractCoverFromExtraJson(extraJson),
      mediaType: 'video',
      sourceUrl: sourceUrl,
      extraJson: extraJson,
      progress: position.inSeconds,
      duration: duration.inSeconds,
    );

    CloudHandoffService.instance.reportPlaybackPointer(
      seriesTitle: parsed.seriesTitle,
      episodeTitle: parsed.episodeTitle,
      ruleTitle: ruleTitle ?? '未知规则',
      positionSeconds: position.inSeconds,
      durationSeconds: duration.inSeconds,
      videoUrl: currentVideoUrl,
      detailUrl: detailUrl,
      force: true,
    );
  }

  /// 销毁播放器页面时恢复系统窗口状态、全屏、亮度与竖屏方向
  static void restoreWindowOnDispose({
    required VoidCallback onSystemPipChanged,
    required bool isFullscreen,
  }) {
    VideoPipManager.instance.isInSystemPip.removeListener(onSystemPipChanged);
    VideoPipManager.instance.setAutoPipOnLeave(false);
    DeviceProfile.playerFullscreenNotifier.value = false;

    if (isFullscreen) {
      if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
        SystemUiStyleHelper.applyEdgeToEdge(
          brightness: WidgetsBinding.instance.platformDispatcher.platformBrightness,
        );
      } else if (!kIsWeb && Platform.isWindows) {
        _windowChannel.invokeMethod('setFullscreen', {'fullscreen': false}).catchError((_) {});
      }
    }
    if (!kIsWeb && Platform.isAndroid) {
      _windowChannel.invokeMethod('resetBrightness').catchError((_) {});
    }
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS)) {
      PlayerOrientationHelper.applyMobileOrientations(
        const [DeviceOrientation.portraitUp],
        fullscreen: false,
      );
    } else {
      SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    }
  }
}
