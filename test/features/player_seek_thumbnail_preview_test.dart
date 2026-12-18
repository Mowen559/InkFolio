import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:deepcloud_mobile/core/player/player_interaction_math.dart';
import 'package:deepcloud_mobile/core/player/video_thumbnail_cue.dart';
import 'package:deepcloud_mobile/core/player/video_thumbnail_track_service.dart';
import 'package:deepcloud_mobile/presentation/components/player/player_seek_thumbnail_decoder.dart';
import 'package:deepcloud_mobile/presentation/components/player/player_seek_thumbnail_worker.dart';
import 'package:deepcloud_mobile/presentation/pages/player/player_seek_progress_bar.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('shows the time label immediately while no cue is ready',
      (tester) async {
    final catalog = VideoThumbnailCatalog()..select('episode-a');
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PlayerSeekThumbnailPreview(
          catalog: catalog,
          position: const Duration(seconds: 5),
          timeLabel: '00:05',
        ),
      ),
    ));

    expect(find.text('00:05'), findsOneWidget);
    expect(find.byKey(const ValueKey('player-seek-thumbnail-image')),
        findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
    catalog.dispose();
  });

  testWidgets('renders a ready sprite cue beside its time label',
      (tester) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('seek-preview-'),
    ))!;
    final frame = File('${directory.path}/sprite.png');
    await tester.runAsync(() => frame.writeAsBytes(base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        )));

    final catalog = VideoThumbnailCatalog()..select('episode-b');
    catalog.replace('episode-b', [
      VideoThumbnailCue(
        start: Duration.zero,
        end: const Duration(seconds: 10),
        imageUri: frame.uri,
        region: const VideoThumbnailRegion(0, 0, 160, 90),
        localPath: frame.path,
      ),
    ]);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PlayerSeekThumbnailPreview(
          catalog: catalog,
          position: const Duration(seconds: 4),
          timeLabel: '00:04',
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('00:04'), findsOneWidget);
    expect(find.byKey(const ValueKey('player-seek-thumbnail-image')),
        findsOneWidget);
    expect(find.byKey(const ValueKey('player-seek-thumbnail-frame')),
        findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    catalog.dispose();
    await tester.runAsync(() => directory.delete(recursive: true));
  });

  testWidgets('scales portrait 9:16 region proportionally without stretching',
      (tester) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('seek-portrait-'),
    ))!;
    final frame = File('${directory.path}/portrait.png');
    await tester.runAsync(() => frame.writeAsBytes(base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        )));

    final catalog = VideoThumbnailCatalog()..select('portrait-ep');
    catalog.replace('portrait-ep', [
      VideoThumbnailCue(
        start: Duration.zero,
        end: const Duration(seconds: 10),
        imageUri: frame.uri,
        region: const VideoThumbnailRegion(0, 0, 90, 160),
        localPath: frame.path,
      ),
    ]);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: PlayerSeekThumbnailPreview(
          catalog: catalog,
          position: const Duration(seconds: 2),
          timeLabel: '00:02',
        ),
      ),
    ));
    await tester.pump();

    final frameSize = tester.getSize(
      find.byKey(const ValueKey('player-seek-thumbnail-frame')),
    );
    expect(frameSize.height, closeTo(124.0, 0.5));
    expect(frameSize.width, closeTo(69.75, 0.5));
    await tester.pumpWidget(const SizedBox.shrink());
    catalog.dispose();
    await tester.runAsync(() => directory.delete(recursive: true));
  });

  test('deducts slider horizontal inset when computing hover time and preview left',
      () {
    // trackWidth=224, inset=12 -> 有效轨道 [12, 212], 宽度 200
    expect(
      PlayerInteractionMath.durationFromProgressOffset(
        dx: 12,
        trackWidth: 224,
        totalDuration: const Duration(seconds: 100),
        horizontalInset: 12,
      ),
      Duration.zero,
    );
    expect(
      PlayerInteractionMath.durationFromProgressOffset(
        dx: 112,
        trackWidth: 224,
        totalDuration: const Duration(seconds: 100),
        horizontalInset: 12,
      ),
      const Duration(seconds: 50),
    );
    expect(
      PlayerInteractionMath.durationFromProgressOffset(
        dx: 212,
        trackWidth: 224,
        totalDuration: const Duration(seconds: 100),
        horizontalInset: 12,
      ),
      const Duration(seconds: 100),
    );
    expect(
      PlayerInteractionMath.sliderPreviewLeft(
        fraction: 1.0,
        trackWidth: 224,
        previewWidth: 160,
        horizontalInset: 12,
      ),
      64.0,
    );
  });

  testWidgets('anchors time-only preview bubble close above slider track',
      (tester) async {
    final catalog = VideoThumbnailCatalog()..select('ep-anchor');
    Duration? hoveredPos;
    double? hoveredFrac;

    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 400,
            child: StatefulBuilder(
              builder: (context, setState) => PlayerSeekProgressBar(
                displayPos: const Duration(seconds: 10),
                duration: const Duration(seconds: 100),
                bufferPosition: Duration.zero,
                isSmallScreen: false,
                sliderVal: 10,
                maxSecs: 100,
                danmakuList: const [],
                seekThumbnailCatalog: catalog,
                previewPosition: hoveredPos,
                previewFraction: hoveredFrac,
                formatDuration: (d) =>
                    '${d.inMinutes.toString().padLeft(2, '0')}:${(d.inSeconds % 60).toString().padLeft(2, '0')}',
                onHover: (frac, pos) => setState(() {
                  hoveredFrac = frac;
                  hoveredPos = pos;
                }),
              ),
            ),
          ),
        ),
      ),
    ));

    final sliderRect = tester.getRect(find.byType(Slider));
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: Offset.zero);
    await tester.pump();
    await gesture.moveTo(sliderRect.center);
    await tester.pump();

    expect(find.text('00:50'), findsOneWidget);
    final bubbleRect = tester.getRect(find.byType(PlayerSeekThumbnailPreview));
    // 气泡底边应紧贴在 Slider 轨道上方（gap < 28px，绝非旧 top:-108 的大空白悬空）
    final gapAboveSliderCenter = sliderRect.center.dy - bubbleRect.bottom;
    expect(gapAboveSliderCenter, greaterThanOrEqualTo(10.0));
    expect(gapAboveSliderCenter, lessThan(26.0));

    await gesture.removePointer();
    await tester.pumpWidget(const SizedBox.shrink());
    catalog.dispose();
  });

  testWidgets('keeps thumbnail decoder alive across brief pointer exits and transient buffering, releases on source change or 3 failures',
      (tester) async {
    final catalog = VideoThumbnailCatalog();
    final spy = _SpyThumbnailDecoder();
    final trackService = _InMemoryTrackService();

    Widget buildWorker({
      required String source,
      required bool isPreviewActive,
      required bool isBuffering,
      Duration? previewPosition,
    }) =>
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                PlayerSeekThumbnailWorker(
                  catalog: catalog,
                  source: source,
                  headers: const {},
                  duration: const Duration(minutes: 5),
                  previewPosition: previewPosition,
                  isPreviewActive: isPreviewActive,
                  hasRenderedFirstFrame: true,
                  isBuffering: isBuffering,
                  isLive: false,
                  decoder: spy,
                  trackService: trackService,
                ),
              ],
            ),
          ),
        );

    await tester.pumpWidget(buildWorker(
      source: 'https://cdn.example/ep1.mp4',
      isPreviewActive: true,
      isBuffering: false,
      previewPosition: const Duration(seconds: 10),
    ));
    // 等待稳定窗口 (800ms) + 防抖 (180ms)
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump();
    expect(spy.prepareCount, 1);
    expect(spy.releaseCount, 0);

    // 1. 鼠标短暂移出进度条，不得释放解码器
    await tester.pumpWidget(buildWorker(
      source: 'https://cdn.example/ep1.mp4',
      isPreviewActive: false,
      isBuffering: false,
      previewPosition: null,
    ));
    await tester.pump();
    expect(spy.releaseCount, 0);

    // 2. 再次悬停同一剧集不同位置，复用同一解码器实例（prepareCount 仍为 1）
    await tester.pumpWidget(buildWorker(
      source: 'https://cdn.example/ep1.mp4',
      isPreviewActive: true,
      isBuffering: false,
      previewPosition: const Duration(seconds: 30),
    ));
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump();
    expect(spy.prepareCount, 1);
    expect(spy.releaseCount, 0);

    // 3. 播放中短暂缓冲后恢复，不释放解码器且仍可继续截帧
    await tester.pumpWidget(buildWorker(
      source: 'https://cdn.example/ep1.mp4',
      isPreviewActive: false,
      isBuffering: true,
      previewPosition: null,
    ));
    await tester.pump();
    expect(spy.releaseCount, 0);

    await tester.pumpWidget(buildWorker(
      source: 'https://cdn.example/ep1.mp4',
      isPreviewActive: true,
      isBuffering: false,
      previewPosition: const Duration(seconds: 40),
    ));
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump();
    expect(spy.captureCount, greaterThanOrEqualTo(3));
    expect(spy.releaseCount, 0);

    // 4. 连续失败 3 次触发熔断释放
    spy.returnNull = true;
    for (final sec in [50, 60, 70]) {
      await tester.pumpWidget(buildWorker(
        source: 'https://cdn.example/ep1.mp4',
        isPreviewActive: true,
        isBuffering: false,
        previewPosition: Duration(seconds: sec),
      ));
      await tester.pump(const Duration(milliseconds: 220));
      await tester.pump();
    }
    expect(spy.releaseCount, 1);

    // 5. 换集后强制释放旧解码器
    await tester.pumpWidget(buildWorker(
      source: 'https://cdn.example/ep2.mp4',
      isPreviewActive: true,
      isBuffering: false,
      previewPosition: const Duration(seconds: 5),
    ));
    await tester.pump();
    expect(spy.releaseCount, 2);

    await tester.pumpWidget(const SizedBox.shrink());
    catalog.dispose();
  });

  testWidgets(
      'preserves slow network decoder preparation across brief pointer exit, transient buffering, and duration jitter',
      (tester) async {
    final catalog = VideoThumbnailCatalog();
    final prepareGate = Completer<void>();
    final spy = _SpyThumbnailDecoder(prepareGate: prepareGate);
    final trackService = _InMemoryTrackService();

    Widget buildWorker({
      required Duration duration,
      required bool isPreviewActive,
      required bool isBuffering,
      Duration? previewPosition,
    }) =>
        MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                PlayerSeekThumbnailWorker(
                  catalog: catalog,
                  source: 'https://cdn.example/vod.m3u8',
                  headers: const {'Referer': 'https://site.test'},
                  duration: duration,
                  previewPosition: previewPosition,
                  isPreviewActive: isPreviewActive,
                  hasRenderedFirstFrame: true,
                  isBuffering: isBuffering,
                  isLive: false,
                  decoder: spy,
                  trackService: trackService,
                ),
              ],
            ),
          ),
        );

    await tester.pumpWidget(buildWorker(
      duration: const Duration(minutes: 45),
      isPreviewActive: true,
      isBuffering: false,
      previewPosition: const Duration(minutes: 14, seconds: 12),
    ));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 220));
    expect(spy.prepareCount, 1);
    expect(spy.lastInitialPosition, const Duration(minutes: 14, seconds: 12));

    // 慢网络建连期间：鼠标移出、主播放瞬时缓冲、流时长微调 2 秒
    await tester.pumpWidget(buildWorker(
      duration: const Duration(minutes: 45),
      isPreviewActive: false,
      isBuffering: false,
      previewPosition: null,
    ));
    await tester.pumpWidget(buildWorker(
      duration: const Duration(minutes: 45, seconds: 2),
      isPreviewActive: false,
      isBuffering: true,
      previewPosition: null,
    ));
    await tester.pump();
    expect(spy.activeSessionCheck?.call(), isTrue);
    expect(spy.releaseCount, 0);

    // 建连完成后恢复悬停，直接复用同一实例完成截帧
    prepareGate.complete();
    await tester.pump();
    expect(spy.prepareStillCurrent, isTrue);
    await tester.pumpWidget(buildWorker(
      duration: const Duration(minutes: 45, seconds: 2),
      isPreviewActive: true,
      isBuffering: false,
      previewPosition: const Duration(minutes: 15),
    ));
    await tester.pump(const Duration(milliseconds: 220));
    await tester.pump();
    expect(spy.prepareCount, 1);
    expect(spy.releaseCount, 0);
    expect(catalog.cueAt(const Duration(minutes: 15)), isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
    catalog.dispose();
  });

  testWidgets(
      'keeps active in-flight capture alive when pointer jitters within the same 2-second bucket',
      (tester) async {
    final catalog = VideoThumbnailCatalog();
    final captureGate = Completer<void>();
    final spy = _SpyThumbnailDecoder(captureGate: captureGate);
    final trackService = _InMemoryTrackService();

    Widget buildWorker(Duration previewPosition) => MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                PlayerSeekThumbnailWorker(
                  catalog: catalog,
                  source: 'https://cdn.example/4k.mp4',
                  headers: const {},
                  duration: const Duration(minutes: 20),
                  previewPosition: previewPosition,
                  isPreviewActive: true,
                  hasRenderedFirstFrame: true,
                  isBuffering: false,
                  isLive: false,
                  decoder: spy,
                  trackService: trackService,
                ),
              ],
            ),
          ),
        );

    await tester.pumpWidget(buildWorker(const Duration(seconds: 112, milliseconds: 200)));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.pump(const Duration(milliseconds: 220));
    expect(spy.captureCount, 1);

    // 在同一个 2 秒桶 [112s, 114s) 内指针微移，不得取消正在截帧的任务
    await tester.pumpWidget(buildWorker(const Duration(seconds: 113, milliseconds: 700)));
    await tester.pump();
    expect(spy.activeCaptureCheck?.call(), isTrue);

    captureGate.complete();
    await tester.pump();
    await tester.pump();
    expect(spy.captureCount, 1);
    expect(catalog.cueAt(const Duration(seconds: 113)), isNotNull);

    await tester.pumpWidget(const SizedBox.shrink());
    catalog.dispose();
  });
}

class _InMemoryTrackService extends VideoThumbnailTrackService {
  @override
  Future<List<VideoThumbnailCue>> loadGeneratedFrames(
    String sourceIdentity,
    Duration duration,
  ) async =>
      const [];

  @override
  Future<String?> storeGeneratedFrame(
    String sourceIdentity,
    Duration position,
    List<int> bytes,
  ) async =>
      'C:\\temp\\$sourceIdentity-frame-${position.inMilliseconds}.jpg';
}

class _SpyThumbnailDecoder extends PlayerSeekThumbnailDecoder {
  _SpyThumbnailDecoder({this.prepareGate, this.captureGate});

  final Completer<void>? prepareGate;
  final Completer<void>? captureGate;
  int prepareCount = 0;
  int captureCount = 0;
  int releaseCount = 0;
  bool returnNull = false;
  bool prepareStillCurrent = false;
  bool Function()? activeSessionCheck;
  bool Function()? activeCaptureCheck;
  Duration? lastInitialPosition;
  String? _preparedId;

  @override
  Future<bool> prepare({
    required String identity,
    required String source,
    required Map<String, String> headers,
    required bool Function() isCurrent,
    Duration? initialPosition,
  }) async {
    lastInitialPosition = initialPosition;
    activeSessionCheck = isCurrent;
    if (_preparedId != identity) {
      prepareCount++;
      if (prepareGate != null && !prepareGate!.isCompleted) {
        await prepareGate!.future;
      }
      prepareStillCurrent = isCurrent();
      if (!prepareStillCurrent) return false;
      _preparedId = identity;
    }
    return true;
  }

  @override
  Future<Uint8List?> capture(
    Duration time, {
    required bool Function() isCurrent,
  }) async {
    captureCount++;
    activeCaptureCheck = isCurrent;
    if (captureGate != null && !captureGate!.isCompleted) {
      await captureGate!.future;
    }
    if (!isCurrent() || returnNull) return null;
    return Uint8List.fromList([0xff, 0xd8, 0xff, 0xd9]);
  }

  @override
  void release() {
    releaseCount++;
    _preparedId = null;
  }
}
