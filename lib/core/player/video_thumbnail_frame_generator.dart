import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import 'video_thumbnail_cue.dart';
import 'video_thumbnail_decoder_policy.dart';
import 'video_thumbnail_track_service.dart';

typedef VideoThumbnailFrameCapture = Future<Uint8List?> Function(Duration time);

class VideoThumbnailSourcePolicy {
  static final RegExp _unresolvedMarkers = RegExp(
    r'^(?:hiker|video|edl|javascript|js|\.js):|@(?:lazyRule|rule)\s*=|[{};]',
    caseSensitive: false,
  );
  static final RegExp _localAbsolutePath =
      RegExp(r'^(?:[a-zA-Z]:[\\/]|\\\\|/)');

  static String? resolveExistingLocalPath(String source) {
    final trimmed = source.trim();
    if (trimmed.isEmpty || _unresolvedMarkers.hasMatch(trimmed)) return null;
    try {
      if (trimmed.startsWith('file://')) {
        final uri = Uri.tryParse(trimmed);
        if (uri == null || uri.scheme != 'file') return null;
        final filePath = uri.toFilePath(windows: Platform.isWindows);
        return File(filePath).existsSync() ? filePath : null;
      }
      if (!trimmed.contains('://') && _localAbsolutePath.hasMatch(trimmed)) {
        return File(trimmed).existsSync() ? trimmed : null;
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  static Uri? eligibleSource(
    String source, {
    required Duration duration,
    required bool isLive,
  }) {
    if (isLive || duration <= Duration.zero) return null;
    final trimmed = source.trim();
    if (trimmed.isEmpty) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri != null &&
        uri.host.isNotEmpty &&
        (uri.scheme == 'http' || uri.scheme == 'https')) {
      return uri;
    }
    final localPath = resolveExistingLocalPath(trimmed);
    if (localPath != null) {
      return Uri.file(localPath);
    }
    return null;
  }
}

/// Captures one frame at the requested seek target and stores it in a time bucket.
class VideoThumbnailFrameGenerator {
  final VideoThumbnailTrackService _cache;
  final Duration? captureTimeout;

  VideoThumbnailFrameGenerator({
    VideoThumbnailTrackService? cache,
    this.captureTimeout,
  }) : _cache = cache ?? VideoThumbnailTrackService();

  Duration effectiveTimeoutFor(String source) =>
      captureTimeout ??
      VideoThumbnailDecoderPolicy.timeoutsFor(source).frameCaptureBudget;

  Future<VideoThumbnailCue?> captureAt({
    required String source,
    required Map<String, String> headers,
    required Duration duration,
    required bool isLive,
    required Duration position,
    required CancelToken cancelToken,
    required VideoThumbnailFrameCapture capture,
  }) async {
    if (VideoThumbnailSourcePolicy.eligibleSource(
          source,
          duration: duration,
          isLive: isLive,
        ) ==
        null) return null;
    if (cancelToken.isCancelled) return null;

    final start = bucketStart(position, duration);
    if (start == null) return null;
    try {
      final bytes =
          await capture(position).timeout(effectiveTimeoutFor(source));
      if (bytes == null || bytes.isEmpty || cancelToken.isCancelled) {
        return null;
      }
      final identity = VideoThumbnailTrackService.sourceIdentity(
        source,
        headers,
      );
      final path = await _cache.storeGeneratedFrame(identity, start, bytes);
      if (path == null || cancelToken.isCancelled) return null;
      final bucketMs =
          resolveThumbnailBucketDuration(duration).inMilliseconds;
      return VideoThumbnailCue(
        start: start,
        end: Duration(
          milliseconds: (start.inMilliseconds + bucketMs)
              .clamp(0, duration.inMilliseconds)
              .toInt(),
        ),
        imageUri: Uri.file(path),
        localPath: path,
      );
    } on TimeoutException {
      return null;
    } catch (_) {
      return null;
    }
  }

  static Duration? bucketStart(Duration position, Duration duration) {
    if (duration <= Duration.zero || position < Duration.zero) return null;
    final bucketMs = resolveThumbnailBucketDuration(duration).inMilliseconds;
    final bounded =
        position.inMilliseconds.clamp(0, duration.inMilliseconds - 1);
    final start = bounded ~/ bucketMs * bucketMs;
    return Duration(milliseconds: start);
  }
}
