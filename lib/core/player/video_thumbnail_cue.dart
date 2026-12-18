import 'dart:ui';

const Duration videoThumbnailFrameBucket = Duration(seconds: 2);

/// Returns duration-adaptive bucket granularity (2s / 5s / 10s).
Duration resolveThumbnailBucketDuration(Duration totalDuration) {
  if (totalDuration <= const Duration(minutes: 10)) {
    return videoThumbnailFrameBucket;
  }
  if (totalDuration <= const Duration(minutes: 30)) {
    return const Duration(seconds: 5);
  }
  return const Duration(seconds: 10);
}

/// A WebVTT frame cue with an optional crop inside a sprite image.
class VideoThumbnailCue {
  final Duration start;
  final Duration end;
  final Uri imageUri;
  final VideoThumbnailRegion? region;
  final String? localPath;

  const VideoThumbnailCue({
    required this.start,
    required this.end,
    required this.imageUri,
    this.region,
    this.localPath,
  });

  bool contains(Duration position) => position >= start && position < end;

  VideoThumbnailCue copyWith({String? localPath}) => VideoThumbnailCue(
        start: start,
        end: end,
        imageUri: imageUri,
        region: region,
        localPath: localPath ?? this.localPath,
      );
}

class VideoThumbnailRegion {
  final int x;
  final int y;
  final int width;
  final int height;

  const VideoThumbnailRegion(this.x, this.y, this.width, this.height);

  Rect get rect => Rect.fromLTWH(
        x.toDouble(),
        y.toDouble(),
        width.toDouble(),
        height.toDouble(),
      );
}

/// Parses WebVTT thumbnail cues. Invalid cues are ignored independently.
class VideoThumbnailVttParser {
  static final RegExp _secondPart = RegExp(r'^(\d{2})\.(\d{1,3})$');
  static final RegExp _xywh = RegExp(r'(?:^|&)xywh=(\d+),(\d+),(\d+),(\d+)$');

  static List<VideoThumbnailCue> parse(String source, {required Uri trackUri}) {
    final cues = <VideoThumbnailCue>[];
    for (final block in source.replaceAll('\r', '').split('\n\n')) {
      final lines = block.split('\n').map((line) => line.trim()).toList();
      final timingIndex = lines.indexWhere((line) => line.contains('-->'));
      if (timingIndex < 0 || timingIndex + 1 >= lines.length) continue;
      final times = lines[timingIndex].split('-->');
      if (times.length != 2) continue;
      final start = _parseTimestamp(times[0].trim());
      final endTokens = times[1].trim().split(RegExp(r'\s+'));
      final end = endTokens.isEmpty ? null : _parseTimestamp(endTokens.first);
      if (start == null || end == null || end <= start) continue;

      final payload = lines.skip(timingIndex + 1).firstWhere(
            (line) => line.isNotEmpty,
            orElse: () => '',
          );
      final uri = _resolveImage(payload, trackUri);
      if (uri == null) continue;
      cues.add(VideoThumbnailCue(
        start: start,
        end: end,
        imageUri: uri.$1,
        region: uri.$2,
      ));
    }
    cues.sort((a, b) => a.start.compareTo(b.start));
    return cues;
  }

  static Duration? _parseTimestamp(String value) {
    final parts = value.split(':');
    if (parts.length != 2 && parts.length != 3) return null;
    final secondMatch = _secondPart.firstMatch(parts.last);
    if (secondMatch == null) return null;
    final hours = parts.length == 3 ? int.tryParse(parts[0]) : 0;
    final minutes = int.tryParse(parts[parts.length - 2]);
    final seconds = int.tryParse(secondMatch[1]!);
    final millis = int.tryParse(secondMatch[2]!.padRight(3, '0'));
    if (hours == null ||
        minutes == null ||
        seconds == null ||
        millis == null ||
        hours < 0 ||
        minutes < 0 ||
        seconds > 59 ||
        (parts.length == 3 && minutes > 59)) return null;
    return Duration(
      hours: hours,
      minutes: minutes,
      seconds: seconds,
      milliseconds: millis,
    );
  }

  static (Uri, VideoThumbnailRegion?)? _resolveImage(
    String payload,
    Uri trackUri,
  ) {
    if (payload.isEmpty) return null;
    final raw = Uri.tryParse(payload);
    if (raw == null || raw.scheme == 'data') return null;
    final regionMatch = _xywh.firstMatch(raw.fragment);
    VideoThumbnailRegion? region;
    if (raw.fragment.isNotEmpty && raw.fragment.contains('xywh=')) {
      if (regionMatch == null) return null;
      final values = List<int>.generate(
        4,
        (index) => int.tryParse(regionMatch[index + 1]!) ?? 0,
      );
      if (values[2] <= 0 ||
          values[3] <= 0 ||
          values.any((value) => value > 16384)) return null;
      region = VideoThumbnailRegion(values[0], values[1], values[2], values[3]);
    }
    final resolved = trackUri.resolveUri(raw);
    final image = Uri.parse(resolved.toString().split('#').first);
    final allowLocalFile = trackUri.scheme == 'file' && image.scheme == 'file';
    if (image.scheme != 'http' && image.scheme != 'https' && !allowLocalFile) {
      return null;
    }
    return (image, region);
  }
}
