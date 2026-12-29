import 'dart:async';
import '../../core/database/app_database.dart';
import '../../core/history/history_display_formatter.dart';
import '../../core/history/history_episode_snapshot.dart';
import '../../core/player/pip_restore_guard.dart';
import '../../core/player/video_pip_manager.dart';

/// 应用内悬浮小窗的后台快照历史记录与二级进度守护辅助器
class GlobalVideoPipSessionHelper {
  GlobalVideoPipSessionHelper._();

  static void recordSnapshotHistory(
    VideoPipSession session,
    Duration pos,
    Duration duration,
  ) {
    final eps = session.episodes;
    final hasValidEp = eps != null &&
        session.currentEpIndex >= 0 &&
        session.currentEpIndex < eps.length;
    final rawEp = hasValidEp ? eps[session.currentEpIndex]['title'] : null;
    final epSourceUrl = hasValidEp ? (eps[session.currentEpIndex]['url'] ?? '') : '';
    final parsed = HistoryDisplayFormatter.extractSeriesAndEpisode(
      rawTitle: session.title,
      episodeTitle: rawEp,
      ruleTitle: session.ruleTitle,
      episodeIndex: session.currentEpIndex,
      episodeCount: eps?.length ?? 0,
    );
    AppDatabase.instance.recordHistory(
      ruleTitle: session.ruleTitle ?? '未知规则',
      seriesTitle: parsed.seriesTitle,
      episodeTitle: parsed.episodeTitle,
      detailUrl: session.detailUrl!,
      videoUrl: session.currentTrack?.url ?? session.videoUrl,
      picUrl: HistoryEpisodeSnapshot.extractPersistedCoverUrl(
        session.detailExtra ?? const {},
      ),
      mediaType: 'video',
      sourceUrl: epSourceUrl,
      extraJson: HistoryEpisodeSnapshot.encodeVideoExtra(
        episodes: eps,
        episodeIndex: session.currentEpIndex,
        inlineRule: session.detailInlineRule,
        detailExtra: session.detailExtra,
      ),
      progress: pos.inSeconds,
      duration: duration.inSeconds,
    );
  }

  /// 计算悬浮小窗的上一集/下一集可用状态
  static ({bool canPrev, bool canNext}) episodeNavFlags(VideoPipSession session) {
    final eps = session.episodes;
    if (eps == null || eps.isEmpty) return (canPrev: false, canNext: false);
    return (
      canPrev: session.currentEpIndex > 0,
      canNext: session.currentEpIndex + 1 < eps.length,
    );
  }

  /// 二级进度守护：识别从桌面/后台切回小窗后出现的异常归零并执行单次恢复 seek
  static bool guardPosition(
    PipRestoreGuard guard,
    VideoPipSession session,
    Duration pos, {
    required Duration currentUiPos,
    required Duration duration,
  }) {
    final decision = guard.evaluatePosition(
      pos,
      currentUiPos: currentUiPos,
      duration: duration,
    );
    if (decision.action == PipPositionAction.recoverSeek &&
        decision.seekTarget != null) {
      unawaited(session.player.seek(decision.seekTarget!));
      return true;
    }
    return decision.action == PipPositionAction.ignoreTransient;
  }
}
