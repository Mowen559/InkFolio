import 'package:flutter/foundation.dart';

import 'video_thumbnail_cue.dart';

/// Publishes cues incrementally and rejects results from older media sessions.
class VideoThumbnailCatalog extends ChangeNotifier {
  static const int maxCues = 160;
  String _identity = '';
  Duration _bucketDuration = videoThumbnailFrameBucket;
  final List<VideoThumbnailCue> _cues = [];

  String get identity => _identity;
  Duration get bucketDuration => _bucketDuration;
  List<VideoThumbnailCue> get cues => List.unmodifiable(_cues);

  void select(String identity, {Duration? duration}) {
    final nextBucket = duration != null
        ? resolveThumbnailBucketDuration(duration)
        : videoThumbnailFrameBucket;
    if (_identity == identity) {
      _bucketDuration = nextBucket;
      return;
    }
    _identity = identity;
    _bucketDuration = nextBucket;
    _cues.clear();
    notifyListeners();
  }

  void replace(String identity, Iterable<VideoThumbnailCue> cues) {
    if (identity != _identity) return;
    _cues
      ..clear()
      ..addAll(cues.take(maxCues))
      ..sort((a, b) => a.start.compareTo(b.start));
    notifyListeners();
  }

  void publish(String identity, VideoThumbnailCue cue) {
    if (identity != _identity) return;
    _cues.removeWhere((existing) => existing.start == cue.start);
    _cues.add(cue);
    if (_cues.length > maxCues) {
      _cues.removeAt(0);
    }
    _cues.sort((a, b) => a.start.compareTo(b.start));
    notifyListeners();
  }

  /// 严格校验目标时间点是否已有精确覆盖的缩略图分桶（不含最近邻回退，供抓取调度使用）
  bool hasExactCueFor(Duration position) {
    for (final cue in _cues) {
      if (cue.contains(position)) return true;
    }
    return false;
  }

  VideoThumbnailCue? cueAt(Duration position) {
    if (_cues.isEmpty) return null;
    for (final cue in _cues) {
      if (cue.contains(position)) return cue;
    }
    int distance(Duration left, Duration right) =>
        (left.inMicroseconds - right.inMicroseconds).abs();
    final nearest = _cues.reduce((nearest, cue) =>
        distance(cue.start, position) < distance(nearest.start, position)
            ? cue
            : nearest);
    return distance(nearest.start, position) <
            _bucketDuration.inMicroseconds
        ? nearest
        : null;
  }
}
