import 'models/music_track.dart';

/// 听书/评书/播客播放策略：片头片尾防循环跳过与 ±15s/+30s 边界夹紧步进
class AudiobookPlaybackPolicy {
  final Set<String> _skippedIntroKeys = <String>{};
  final Set<String> _triggeredOutroKeys = <String>{};
  bool _suppressIntroOnce = false;

  /// 若本次起播是断点续听（进度 > 片头秒数），抑制本集开场自动跳过片头
  void suppressIntroForCurrentSession() {
    _suppressIntroOnce = true;
  }

  void resetSessionFlags() {
    _suppressIntroOnce = false;
    _skippedIntroKeys.clear();
    _triggeredOutroKeys.clear();
  }

  static String _sessionKey(AudioTrack track, int requestSeq) =>
      '${requestSeq}_${track.id}';

  /// 计算 ±15s/+30s 步进跳转的安全目标位置，严格夹紧在 `[0, duration]` 区间
  static Duration clampStepSeek({
    required Duration current,
    required Duration duration,
    required int deltaSeconds,
  }) {
    final targetMs = current.inMilliseconds + deltaSeconds * 1000;
    final maxMs = duration.inMilliseconds;
    if (maxMs > 0) {
      return Duration(milliseconds: targetMs.clamp(0, maxMs));
    }
    return Duration(milliseconds: targetMs < 0 ? 0 : targetMs);
  }

  /// 检查是否应执行开场跳过片头，命中则返回目标 `Duration` 且每集最多触发一次
  Duration? checkIntroSkip({
    required AudioTrack track,
    required Duration position,
    required int requestSeq,
    required int skipIntroSec,
  }) {
    if (!track.effectiveAudioMode.isSpokenContent || track.isLive) return null;
    if (skipIntroSec <= 0) return null;
    final key = _sessionKey(track, requestSeq);
    if (_skippedIntroKeys.contains(key)) return null;
    if (_suppressIntroOnce) {
      _suppressIntroOnce = false;
      _skippedIntroKeys.add(key);
      return null;
    }
    if (position.inSeconds < skipIntroSec) {
      _skippedIntroKeys.add(key);
      return Duration(seconds: skipIntroSec);
    }
    _skippedIntroKeys.add(key);
    return null;
  }

  /// 检查是否进入片尾跳过区间（总时长足够长且非用户拖动），每集最多触发一次
  bool checkOutroTrigger({
    required AudioTrack track,
    required Duration position,
    required Duration duration,
    required int requestSeq,
    required int skipOutroSec,
    bool isUserSeeking = false,
  }) {
    if (!track.effectiveAudioMode.isSpokenContent || track.isLive) return false;
    if (skipOutroSec <= 0 || isUserSeeking) return false;
    if (duration.inSeconds <= skipOutroSec + 5) return false;
    final key = _sessionKey(track, requestSeq);
    if (_triggeredOutroKeys.contains(key)) return false;

    final triggerThresholdMs = duration.inMilliseconds - skipOutroSec * 1000;
    if (position.inMilliseconds >= triggerThresholdMs) {
      _triggeredOutroKeys.add(key);
      return true;
    }
    return false;
  }
}
