import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/video_thumbnail_cue.dart';

void main() {
  group('VideoThumbnailVttParser', () {
    const base = 'https://cdn.example.test/media/thumbs/index.vtt';

    test('resolves relative sprite images and parses xywh regions', () {
      final cues = VideoThumbnailVttParser.parse(
        'WEBVTT\n\n00:00:01.000 --> 00:00:03.000\n../sheet.jpg#xywh=10,20,160,90',
        trackUri: Uri.parse(base),
      );

      expect(cues, hasLength(1));
      expect(cues.single.start, const Duration(seconds: 1));
      expect(cues.single.end, const Duration(seconds: 3));
      expect(cues.single.imageUri.toString(),
          'https://cdn.example.test/media/sheet.jpg');
      expect(cues.single.region?.x, 10);
      expect(cues.single.region?.y, 20);
      expect(cues.single.region?.width, 160);
      expect(cues.single.region?.height, 90);
    });

    test('keeps standalone images and ignores malformed cues', () {
      final cues = VideoThumbnailVttParser.parse(
        'WEBVTT\n\n00:00:03.000 --> 00:00:04.000\nframe.jpg\n\n'
        '00:00:05.000 --> 00:00:05.000\ninvalid.jpg#xywh=0,0,0,2\n\n'
        'bad --> 00:00:07.000\nignored.jpg',
        trackUri: Uri.parse(base),
      );

      expect(cues, hasLength(1));
      expect(cues.single.imageUri.toString(),
          'https://cdn.example.test/media/thumbs/frame.jpg');
      expect(cues.single.region, isNull);
    });

    test('supports hour timestamps and sorts cues by start time', () {
      final cues = VideoThumbnailVttParser.parse(
        'WEBVTT\n\n01:02:03.4 --> 01:02:04.500\nlate.jpg\n\n'
        '00:00:02.00 --> 00:00:03.00\nearly.jpg',
        trackUri: Uri.parse(base),
      );

      expect(cues.map((cue) => cue.start), [
        const Duration(seconds: 2),
        const Duration(hours: 1, minutes: 2, seconds: 3, milliseconds: 400),
      ]);
    });

    test('supports WebVTT timestamps with long minute fields', () {
      final cues = VideoThumbnailVttParser.parse(
        'WEBVTT\n\n75:02.500 --> 75:03.000\nframe.jpg',
        trackUri: Uri.parse(base),
      );

      expect(
        cues.single.start,
        const Duration(minutes: 75, seconds: 2, milliseconds: 500),
      );
    });
  });
}
