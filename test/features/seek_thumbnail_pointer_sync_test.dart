import 'dart:convert';
import 'dart:typed_data';
import 'package:deepcloud_mobile/core/player/video_thumbnail_cue.dart';
import 'package:deepcloud_mobile/core/player/video_thumbnail_request_scheduler.dart';
import 'package:deepcloud_mobile/core/player/video_thumbnail_track_service.dart';
import 'package:deepcloud_mobile/presentation/components/player/player_seek_thumbnail_decoder.dart';
import 'package:deepcloud_mobile/presentation/components/player/player_seek_thumbnail_worker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _InMemoryTrackService extends VideoThumbnailTrackService {
  @override
  Future<List<VideoThumbnailCue>> loadGeneratedFrames(
    String sourceIdentity,
    Duration totalDuration,
  ) async =>
      const [];

  @override
  Future<String?> storeGeneratedFrame(
    String sourceIdentity,
    Duration position,
    List<int> bytes,
  ) async =>
      '/tmp/fake-${position.inSeconds}.png';
}

class _FakeThumbnailDecoder extends PlayerSeekThumbnailDecoder {
  final List<Duration> captured = [];

  _FakeThumbnailDecoder();

  @override
  Future<bool> prepare({
    required String identity,
    required String source,
    required Map<String, String> headers,
    required bool Function() isCurrent,
    Duration? initialPosition,
  }) async =>
      true;

  @override
  Future<Uint8List?> capture(
    Duration position, {
    required bool Function() isCurrent,
  }) async {
    captured.add(position);
    return base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
  }

  @override
  void release() {}
}

void main() {
  group('进度条缩略图指针同步与防限流调度回归测试', () {
    test('hasExactCueFor 严格区分相邻分桶，不因最近邻回退而卡死', () {
      final catalog = VideoThumbnailCatalog()
        ..select('ep-1', duration: const Duration(minutes: 45));
      catalog.publish(
        'ep-1',
        VideoThumbnailCue(
          start: const Duration(seconds: 30),
          end: const Duration(seconds: 40),
          imageUri: Uri.file('/tmp/30.png'),
          localPath: '/tmp/30.png',
        ),
      );
      expect(catalog.cueAt(const Duration(seconds: 35)), isNotNull);
      expect(catalog.hasExactCueFor(const Duration(seconds: 35)), isTrue);
      // 45 分钟片源分桶为 10 秒：距离 00:30 仅 5 秒，cueAt 平滑回退旧帧，但 hasExactCueFor 必须返回 false 以触发新桶抓取
      expect(catalog.cueAt(const Duration(seconds: 25)), isNotNull);
      expect(catalog.hasExactCueFor(const Duration(seconds: 25)), isFalse);
      catalog.dispose();
    });

    test('VideoThumbnailRequestScheduler 严格执行防抖与最小请求间隔限频', () async {
      final hits = <Duration>[];
      final scheduler = VideoThumbnailRequestScheduler(
        debounce: const Duration(milliseconds: 20),
        minInterval: const Duration(milliseconds: 120),
        capture: (pos, _) async => hits.add(pos),
      );

      scheduler.request(const Duration(seconds: 10));
      scheduler.request(const Duration(seconds: 20));
      await Future<void>.delayed(const Duration(milliseconds: 35));
      expect(hits, [const Duration(seconds: 20)]);

      // 冷却窗口内再次移动，应被延后而不立即触发请求风暴
      scheduler.request(const Duration(seconds: 40));
      scheduler.request(const Duration(seconds: 50));
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(hits, [const Duration(seconds: 20)]);

      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(hits, [const Duration(seconds: 20), const Duration(seconds: 50)]);
      scheduler.dispose();
    });

    testWidgets('指针移入相邻未缓存分桶仍触发抓取，且网络源遵守防抖限频', (tester) async {
      final catalog = VideoThumbnailCatalog();
      final decoder = _FakeThumbnailDecoder();
      final trackService = _InMemoryTrackService();
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerSeekThumbnailWorker(
            catalog: catalog,
            source: 'https://cdn.example.com/movie.mp4',
            headers: const {},
            duration: const Duration(minutes: 45),
            previewPosition: const Duration(seconds: 35),
            isPreviewActive: true,
            hasRenderedFirstFrame: true,
            isBuffering: false,
            isLive: false,
            decoder: decoder,
            trackService: trackService,
          ),
        ),
      );
      // 等待 prepare 生命周期稳定窗口 (800ms)
      await tester.pump(const Duration(milliseconds: 850));
      // 网络防抖 320ms 内不应提前请求
      await tester.pump(const Duration(milliseconds: 200));
      expect(decoder.captured, isEmpty);

      await tester.pump(const Duration(milliseconds: 200));
      expect(decoder.captured, [const Duration(seconds: 35)]);

      // 立即把指针移到相邻未缓存分桶 (00:25)：此前会因 cueAt 最近邻命中被永久跳过
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerSeekThumbnailWorker(
            catalog: catalog,
            source: 'https://cdn.example.com/movie.mp4',
            headers: const {},
            duration: const Duration(minutes: 45),
            previewPosition: const Duration(seconds: 25),
            isPreviewActive: true,
            hasRenderedFirstFrame: true,
            isBuffering: false,
            isLive: false,
            decoder: decoder,
            trackService: trackService,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 350));
      // 尚未过 650ms minInterval 冷却，防止连发打爆服务器
      expect(decoder.captured, [const Duration(seconds: 35)]);

      await tester.pump(const Duration(milliseconds: 400));
      expect(
        decoder.captured,
        [const Duration(seconds: 35), const Duration(seconds: 25)],
      );
      await tester.pumpWidget(const SizedBox.shrink());
      catalog.dispose();
    });
  });
}
