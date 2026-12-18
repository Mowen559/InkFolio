import 'dart:io';
import 'dart:typed_data';

import 'package:deepcloud_mobile/core/player/video_thumbnail_track_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

void main() {
  late Directory cacheDirectory;
  late _RecordingAdapter adapter;
  late VideoThumbnailTrackService service;

  setUp(() async {
    cacheDirectory = await Directory.systemTemp.createTemp('thumbnail-cache-');
    adapter = _RecordingAdapter();
    final dio = Dio()..httpClientAdapter = adapter;
    service = VideoThumbnailTrackService(
      dio: dio,
      directoryProvider: () async => cacheDirectory,
    );
  });

  tearDown(() async {
    adapter.close();
    await cacheDirectory.delete(recursive: true);
  });

  test('reuses authenticated VTT and image assets without exposing headers',
      () async {
    const token = 'secret-token-value';
    const headers = {'Referer': 'https://site.example/', 'X-Auth': token};
    final first = await service.loadTrack(
      'https://cdn.example/track.vtt?sig=secret-url-value',
      headers: headers,
    );
    final second = await service.loadTrack(
      'https://cdn.example/track.vtt?sig=secret-url-value',
      headers: headers,
    );

    expect(first, hasLength(1));
    expect(first.single.localPath, isNotNull);
    expect(await File(first.single.localPath!).exists(), isTrue);
    expect(second.single.localPath, first.single.localPath);
    expect(adapter.requests, hasLength(2));
    expect(adapter.headers.every((value) => value['X-Auth'] == token), isTrue);
    final names =
        cacheDirectory.listSync().map((entity) => entity.uri.pathSegments.last);
    expect(names.join(), isNot(contains(token)));
    expect(names.join(), isNot(contains('secret-url-value')));
  });

  test('returns no cues for an invalid or non-network track address', () async {
    expect(await service.loadTrack('file:///private/track.vtt'), isEmpty);
    expect(await service.loadTrack('not a URL'), isEmpty);
    expect(adapter.requests, isEmpty);
  });

  test('resolves relative track metadata against the active source URL', () {
    expect(
      VideoThumbnailTrackService.resolveTrackUri(
        '../thumbs/index.vtt',
        'https://cdn.example/video/episode.mp4?token=x',
      ),
      Uri.parse('https://cdn.example/thumbs/index.vtt'),
    );
    expect(
      VideoThumbnailTrackService.resolveTrackUri(
        'file:///private/index.vtt',
        'https://cdn.example/episode.mp4',
      ),
      isNull,
    );
  });

  test('loads local VTT sidecar with relative local sprite and updates identity on file change',
      () async {
    final localDir = await Directory.systemTemp.createTemp('thumb-local-vtt-');
    final videoFile = File('${localDir.path}/movie.mp4');
    final spriteFile = File('${localDir.path}/sprite.jpg');
    final vttFile = File('${localDir.path}/movie.thumbs.vtt');
    await videoFile.writeAsBytes([1, 2, 3, 4]);
    await spriteFile.writeAsBytes([0xff, 0xd8, 0xff, 0xd9]);
    await vttFile.writeAsString(
      'WEBVTT\n\n00:00:00.000 --> 00:00:05.000\nsprite.jpg#xywh=0,0,160,90\n',
    );

    final id1 = VideoThumbnailTrackService.sourceIdentity(videoFile.path, const {});
    final cues = await service.loadTrack(vttFile.path, baseSource: videoFile.path);
    expect(cues, hasLength(1));
    expect(p.equals(cues.single.localPath!, spriteFile.path), isTrue);
    expect(cues.single.region?.width, 160);

    await videoFile.writeAsBytes([1, 2, 3, 4, 5, 6, 7, 8]);
    final id2 = VideoThumbnailTrackService.sourceIdentity(videoFile.path, const {});
    expect(id2, isNot(id1));

    await localDir.delete(recursive: true);
  });

  test('reloads generated disk frames with adaptive 10s bucket for long VOD',
      () async {
    const source = 'https://cdn.example/long4k.mp4';
    const duration = Duration(minutes: 45);
    final identity = VideoThumbnailTrackService.sourceIdentity(source, const {});
    await service.storeGeneratedFrame(
      identity,
      const Duration(seconds: 250),
      [0xff, 0xd8, 0xff, 0xd9],
    );
    final loaded = await service.loadGeneratedFrames(identity, duration);
    expect(loaded, hasLength(1));
    expect(loaded.single.start, const Duration(seconds: 250));
    expect(loaded.single.end, const Duration(seconds: 260));
  });
}

class _RecordingAdapter implements HttpClientAdapter {
  final requests = <Uri>[];
  final headers = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options.uri);
    headers.add(Map<String, dynamic>.from(options.headers));
    if (options.uri.path.endsWith('.vtt')) {
      return ResponseBody.fromString(
        'WEBVTT\n\n00:00:01.000 --> 00:00:03.000\nimages/frame.jpg',
        200,
      );
    }
    return ResponseBody.fromBytes([0xff, 0xd8, 0xff, 0xd9], 200);
  }

  @override
  void close({bool force = false}) {}
}
