import 'dart:math';
import '../database/app_database.dart';
import '../history/history_replay_service.dart';
import 'models/music_track.dart';

/// 音频队列增删重排、相邻选曲与进度/足迹持久化助手（从 AudioService 拆出以保持单文件精简）
class AudioQueueOpsHelper {
  AudioQueueOpsHelper._();

  static int pickAdjacentIndex(int length, int currentIndex, AudioLoopMode loopMode, {required bool forward}) {
    if (length <= 1) return 0;
    if (loopMode == AudioLoopMode.shuffle) {
      final candidates = List.generate(length, (i) => i)..remove(currentIndex);
      return candidates[Random().nextInt(candidates.length)];
    }
    return forward ? (currentIndex + 1) % length : (currentIndex - 1 + length) % length;
  }

  static int insertPlayNext(List<AudioTrack> playlist, int currentIndex, AudioTrack track) {
    final existingIdx = playlist.indexWhere((t) => t.id == track.id);
    final baseIdx = currentIndex < 0 ? 0 : currentIndex;
    var nextCurrentIdx = currentIndex;
    final insertIdx = (baseIdx + 1).clamp(0, playlist.length);
    if (existingIdx != -1) {
      final item = playlist.removeAt(existingIdx);
      if (existingIdx < nextCurrentIdx) nextCurrentIdx--;
      final targetIdx = insertIdx > playlist.length ? playlist.length : insertIdx;
      playlist.insert(targetIdx, item);
    } else {
      playlist.insert(insertIdx, track);
    }
    return nextCurrentIdx;
  }

  static int reorder(List<AudioTrack> playlist, AudioTrack? current, int currentIndex, int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= playlist.length || newIndex < 0 || newIndex > playlist.length || oldIndex == newIndex) {
      return currentIndex;
    }
    final targetIndex = oldIndex < newIndex ? newIndex - 1 : newIndex;
    final item = playlist.removeAt(oldIndex);
    playlist.insert(targetIndex, item);
    return current != null ? playlist.indexWhere((t) => t.id == current.id) : currentIndex;
  }

  static Future<DateTime> flushProgress({
    required AudioTrack? track,
    required int currentIndex,
    required Duration position,
    required Duration duration,
    required DateTime lastHistorySyncAt,
    bool force = false,
  }) async {
    if (track == null || track.isLive || position.inMilliseconds <= 1000) return lastHistorySyncAt;
    if (track.effectiveIsAudiobook && track.bookId != null) {
      await AppDatabase.instance.saveAudiobookProgress(track.bookId!, track.chapterIndex ?? currentIndex, position.inMilliseconds);
    }
    final now = DateTime.now();
    if (position.inSeconds > 3 && (force || now.difference(lastHistorySyncAt).inSeconds >= 5)) {
      final series = (track.album != null && track.album!.isNotEmpty) ? track.album! : track.artist;
      await AppDatabase.instance.updateHistoryProgress(
        ruleTitle: track.ruleTitle ?? '音频',
        seriesTitle: series,
        episodeTitle: track.title,
        detailUrl: track.detailUrl ?? '',
        progress: position.inSeconds,
        duration: duration.inSeconds,
      );
      return now;
    }
    return lastHistorySyncAt;
  }

  static Future<void> recordHistory({
    required AudioTrack track,
    required List<AudioTrack> playlist,
    required int currentIndex,
    required Duration position,
    required Duration duration,
  }) {
    final m = HistoryReplayService.buildAudioHistoryMetadata(track, playlist: playlist, currentIndex: currentIndex);
    final series = (track.album != null && track.album!.isNotEmpty) ? track.album! : track.artist;
    return AppDatabase.instance.addHistory(
      ruleTitle: track.ruleTitle ?? '音频',
      seriesTitle: series,
      episodeTitle: track.title,
      detailUrl: track.detailUrl ?? '',
      videoUrl: track.url,
      picUrl: track.coverUrl,
      mediaType: m.mediaType,
      sourceUrl: m.sourceUrl,
      extraJson: m.extraJson,
      progress: position.inSeconds,
      duration: duration.inSeconds,
    );
  }
}
