import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/player/hls_remux_helper.dart';
import 'package:deepcloud_mobile/core/player/m3u8_cleaner_service.dart';

void main() {
  group('M3u8CleanerService foreign EXT-X-KEY filtering', () {
    test('removes discontinuity ad block with foreign EXT-X-KEY host', () {
      final mainSegs = List.generate(
        10,
        (i) => '#EXTINF:6.0,\nhttps://cdn.main.example/seg_$i.ts',
      ).join('\n');
      final m3u8 = [
        '#EXTM3U',
        '#EXT-X-VERSION:3',
        '#EXT-X-TARGETDURATION:6',
        '#EXT-X-KEY:METHOD=AES-128,URI="https://key.main.example/k.key"',
        mainSegs,
        '#EXT-X-DISCONTINUITY',
        '#EXT-X-KEY:METHOD=AES-128,URI="https://ad-key.other.example/ad.key"',
        '#EXTINF:5.0,\nhttps://cdn.main.example/ad_0.ts',
        '#EXTINF:5.0,\nhttps://cdn.main.example/ad_1.ts',
        '#EXT-X-DISCONTINUITY',
        '#EXT-X-KEY:METHOD=AES-128,URI="https://key.main.example/k.key"',
        '#EXTINF:6.0,\nhttps://cdn.main.example/seg_10.ts',
        '#EXT-X-ENDLIST',
      ].join('\n');

      final cleaned = M3u8CleanerService.instance.fixM3u8(
        'https://cdn.main.example/index.m3u8',
        m3u8,
      );
      expect(cleaned, contains('https://cdn.main.example/seg_0.ts'));
      expect(cleaned, contains('https://cdn.main.example/seg_10.ts'));
      expect(cleaned, isNot(contains('ad_0.ts')));
      expect(cleaned, isNot(contains('ad-key.other.example')));
    });

    test('preserves original stream when all blocks are ambiguous', () {
      const ambiguous = '''
#EXTM3U
#EXT-X-TARGETDURATION:5
#EXTINF:5.0,
seg1.ts
#EXT-X-DISCONTINUITY
#EXTINF:5.0,
seg2.ts
#EXT-X-ENDLIST
''';
      final cleaned = M3u8CleanerService.instance.fixM3u8(
        'https://cdn.example/live/index.m3u8',
        ambiguous,
      );
      expect(cleaned, contains('https://cdn.example/live/seg1.ts'));
      expect(cleaned, contains('https://cdn.example/live/seg2.ts'));
    });
  });

  group('HlsRemuxHelper', () {
    test('detects fake image segments by content-type or extension', () {
      expect(
        HlsRemuxHelper.shouldAutoStripFakeImage(
          explicitPng2Ts: false,
          targetUrl: 'https://cdn.example/chunk_1.png?t=1',
          contentType: 'image/png',
        ),
        isTrue,
      );
      expect(
        HlsRemuxHelper.shouldAutoStripFakeImage(
          explicitPng2Ts: false,
          targetUrl: 'https://cdn.example/chunk_1.ts',
          contentType: 'video/mp2t',
        ),
        isFalse,
      );
    });

    test('retries transient error and 503 before succeeding', () async {
      var attempts = 0;
      var discarded = 0;
      final result = await HlsRemuxHelper.openWithTransientRetry<int>(
        open: () async {
          attempts++;
          if (attempts == 1) throw TimeoutException('timeout');
          if (attempts == 2) return 503;
          return 200;
        },
        statusCodeOf: (s) => s,
        discard: (_) => discarded++,
        retryDelays: const [Duration(milliseconds: 1), Duration(milliseconds: 1)],
      );
      expect(result, equals(200));
      expect(attempts, equals(3));
      expect(discarded, equals(1));
    });
  });
}
