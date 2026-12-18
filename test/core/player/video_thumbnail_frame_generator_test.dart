import 'dart:io';
import 'dart:typed_data';

import 'package:deepcloud_mobile/core/player/video_thumbnail_catalog.dart';
import 'package:deepcloud_mobile/core/player/video_thumbnail_cue.dart';
import 'package:deepcloud_mobile/core/player/video_thumbnail_frame_generator.dart';
import 'package:deepcloud_mobile/core/player/video_thumbnail_track_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('admits finite HTTP VOD regardless of manifest or file suffix', () {
    const duration = Duration(minutes: 10);
    for (final source in [
      'https://cdn.test/movie.mp4?token=x',
      'https://cdn.test/playlist/index.m3u8?token=x',
      'https://cdn.test/live/master.mpd',
      'https://cdn.test/play?id=opaque',
    ]) {
      expect(
        VideoThumbnailSourcePolicy.eligibleSource(
          source,
          duration: duration,
          isLive: false,
        ),
        isNotNull,
        reason: source,
      );
    }
    expect(
      VideoThumbnailSourcePolicy.eligibleSource(
        'https://cdn.test/movie.m3u8',
        duration: duration,
        isLive: true,
      ),
      isNull,
    );
    expect(
      VideoThumbnailSourcePolicy.eligibleSource(
        'https://cdn.test/movie.mp4',
        duration: Duration.zero,
        isLive: false,
      ),
      isNull,
    );
    expect(
      VideoThumbnailSourcePolicy.eligibleSource(
        'file:///movie.mp4',
        duration: duration,
        isLive: false,
      ),
      isNull,
    );
  });

  test('admits existing local video path and file URI while rejecting unresolved markers',
      () async {
    final directory = await Directory.systemTemp.createTemp('thumb-local-src-');
    final localVideo = File('${directory.path}/sample.mp4');
    await localVideo.writeAsBytes([0, 1, 2, 3]);
    const duration = Duration(minutes: 2);

    expect(
      VideoThumbnailSourcePolicy.eligibleSource(
        localVideo.path,
        duration: duration,
        isLive: false,
      ),
      Uri.file(localVideo.path),
    );
    expect(
      VideoThumbnailSourcePolicy.eligibleSource(
        localVideo.uri.toString(),
        duration: duration,
        isLive: false,
      ),
      Uri.file(localVideo.path),
    );
    expect(
      VideoThumbnailSourcePolicy.eligibleSource(
        'hiker://video/1',
        duration: duration,
        isLive: false,
      ),
      isNull,
    );
    await directory.delete(recursive: true);
  });

  test('captures the requested HLS target and persists a two-second bucket',
      () async {
    final directory = await Directory.systemTemp.createTemp('thumbnail-frame-');
    final service = VideoThumbnailTrackService(
      directoryProvider: () async => directory,
    );
    final generator = VideoThumbnailFrameGenerator(cache: service);
    var captured = Duration.zero;
    final cue = await generator.captureAt(
      source: 'https://cdn.test/watch/playlist.m3u8?token=private',
      headers: const {'X-Session': 'private'},
      duration: const Duration(minutes: 5),
      isLive: false,
      position: const Duration(seconds: 8, milliseconds: 700),
      cancelToken: CancelToken(),
      capture: (position) async {
        captured = position;
        return Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]);
      },
    );

    expect(captured, const Duration(seconds: 8, milliseconds: 700));
    expect(cue?.start, const Duration(seconds: 8));
    expect(cue?.end, const Duration(seconds: 10));
    expect(await File(cue!.localPath!).exists(), isTrue);
    expect(cue.localPath, isNot(contains('private')));
    final cached = await service.loadGeneratedFrames(
      VideoThumbnailTrackService.sourceIdentity(
        'https://cdn.test/watch/playlist.m3u8?token=private',
        const {'X-Session': 'private'},
      ),
      const Duration(minutes: 5),
    );
    expect(cached, hasLength(1));
    expect(cached.single.start, const Duration(seconds: 8));
    expect(cached.single.end, const Duration(seconds: 10));
    await directory.delete(recursive: true);
  });

  test('does not capture after cancellation', () async {
    var captured = false;
    final token = CancelToken()..cancel('source changed');
    final cue = await VideoThumbnailFrameGenerator().captureAt(
      source: 'https://cdn.test/play?id=opaque',
      headers: const {},
      duration: const Duration(minutes: 1),
      isLive: false,
      position: const Duration(seconds: 10),
      cancelToken: token,
      capture: (_) async {
        captured = true;
        return Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]);
      },
    );
    expect(captured, isFalse);
    expect(cue, isNull);
  });

  test('does not stretch a cached frame across a long uncovered interval', () {
    final catalog = VideoThumbnailCatalog()..select('source');
    catalog.replace('source', [
      VideoThumbnailCue(
        start: const Duration(minutes: 1),
        end: const Duration(minutes: 1, seconds: 2),
        imageUri: Uri.parse('file:///frame.jpg'),
        localPath: '/frame.jpg',
      ),
    ]);

    expect(catalog.cueAt(const Duration(minutes: 1, seconds: 1)), isNotNull);
    expect(catalog.cueAt(const Duration(minutes: 1, seconds: 4)), isNull);
    catalog.dispose();
  });

  test('allocates wider per-frame timeout for network sources than local files',
      () {
    final generator = VideoThumbnailFrameGenerator();
    expect(
      generator.effectiveTimeoutFor('https://cdn.test/movie.m3u8'),
      const Duration(seconds: 24),
    );
    expect(
      generator.effectiveTimeoutFor('file:///C:/videos/demo.mp4'),
      const Duration(seconds: 14),
    );
  });

  test('adapts bucket width to 2s, 5s, and 10s by video duration', () {
    expect(
      resolveThumbnailBucketDuration(const Duration(minutes: 8)),
      const Duration(seconds: 2),
    );
    expect(
      resolveThumbnailBucketDuration(const Duration(minutes: 20)),
      const Duration(seconds: 5),
    );
    expect(
      resolveThumbnailBucketDuration(const Duration(minutes: 45)),
      const Duration(seconds: 10),
    );
    expect(
      VideoThumbnailFrameGenerator.bucketStart(
        const Duration(seconds: 157),
        const Duration(minutes: 45),
      ),
      const Duration(seconds: 150),
    );
    final catalog = VideoThumbnailCatalog()
      ..select('long-vod', duration: const Duration(minutes: 45));
    catalog.replace('long-vod', [
      VideoThumbnailCue(
        start: const Duration(seconds: 150),
        end: const Duration(seconds: 160),
        imageUri: Uri.parse('file:///150.jpg'),
        localPath: '/150.jpg',
      ),
    ]);
    expect(catalog.cueAt(const Duration(seconds: 158)), isNotNull);
    expect(catalog.cueAt(const Duration(seconds: 161)), isNull);
    catalog.dispose();
  });
}
