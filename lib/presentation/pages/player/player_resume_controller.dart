import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import '../../../core/database/app_database.dart';
import '../../../core/history/history_display_formatter.dart';
import '../../../core/history/history_episode_snapshot.dart';
import 'player_download_manager.dart';

/// 播放器断点续播与历史记录中枢
///
/// 遵循 6.3 播放器脱机自治与静默容错规范，严禁在对齐就绪前提前冲刷 0 秒覆写。
class PlayerResumeController {
  PlayerResumeController._();

  /// 视频播放完毕自动无缝连播下一集
  static void handleAutoPlayNext({
    required List<dynamic>? episodes,
    required int currentEpIndex,
    required void Function(int nextIndex) onSwitchEpisode,
    required void Function(String text, IconData? icon) showOsd,
  }) {
    if (episodes != null && currentEpIndex + 1 < episodes.length) {
      final nextIdx = currentEpIndex + 1;
      final nextEp = episodes[nextIdx];
      showOsd(
        '即将自动连播: ${nextEp['title'] ?? '第${nextIdx + 1}集'}',
        Icons.skip_next_rounded,
      );
      onSwitchEpisode(nextIdx);
    } else {
      showOsd('已播放完毕全部剧集', Icons.done_all_rounded);
    }
  }

  /// 静默增量记录断点历史
  static void recordHistoryQuietly({
    required bool isResumePending,
    required Duration? pendingResumePosition,
    required Duration position,
    required Duration duration,
    required String? detailUrl,
    required String seriesTitle,
    required String? ruleTitle,
    required String currentVideoUrl,
    required List<dynamic>? episodes,
    required int currentEpIndex,
    String? picUrl,
    String? sourceUrl,
    String? extraJson,
  }) {
    if (isResumePending) return;
    if (pendingResumePosition != null &&
        position.inSeconds < (pendingResumePosition.inSeconds - 5)) {
      return;
    }
    if (position.inSeconds > 3 && detailUrl != null) {
      final rawEp = episodes != null && currentEpIndex < episodes.length
          ? (episodes[currentEpIndex]['title']?.toString() ?? '')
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
    }
  }

  /// 核验并应用断点续播跳转
  static void checkAndApplyResumeIfReady({
    required bool isResumePending,
    required bool hasAppliedResume,
    required bool isSeekingResume,
    required Duration? pendingResumePosition,
    required Duration position,
    required Duration duration,
    required Player player,
    required bool isMounted,
    required void Function(bool pending, bool applied, bool seeking) updateState,
    required void Function(String text, IconData? icon) showOsd,
  }) {
    if (!isResumePending || hasAppliedResume) return;
    final target = pendingResumePosition;
    if (target == null || target.inSeconds <= 3) {
      updateState(false, true, false);
      return;
    }

    if (duration <= Duration.zero) return;

    if (duration.inSeconds <= target.inSeconds) {
      updateState(false, true, false);
      return;
    }

    final diff = (position.inSeconds - target.inSeconds).abs();
    if (diff <= 5 || position.inSeconds >= target.inSeconds - 3) {
      updateState(false, true, false);
      if (isMounted) {
        showOsd(
          '已自动恢复到上次播放位置 ${PlayerDownloadManager.formatDuration(target)}',
          Icons.history_rounded,
        );
      }
      return;
    }

    if (isSeekingResume) return;
    updateState(isResumePending, hasAppliedResume, true);

    Future.delayed(const Duration(milliseconds: 600), () {
      if (!isMounted) {
        updateState(isResumePending, hasAppliedResume, false);
        return;
      }
      final curDiff = (position.inSeconds - target.inSeconds).abs();
      if (curDiff <= 5 || position.inSeconds >= target.inSeconds - 3) {
        updateState(false, true, false);
        showOsd(
          '已自动恢复到上次播放位置 ${PlayerDownloadManager.formatDuration(target)}',
          Icons.history_rounded,
        );
        return;
      }

      player.seek(target).then((_) {
        Future.delayed(const Duration(milliseconds: 1800), () {
          if (isMounted) {
            updateState(isResumePending, hasAppliedResume, false);
          }
        });
      }).catchError((e) {
        debugPrint('[PlayerResumeController] 就绪态断点跳转异常: $e');
        if (isMounted) {
          updateState(isResumePending, hasAppliedResume, false);
        }
      });
    });
  }
}
