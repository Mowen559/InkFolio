import 'dart:async';

import 'package:deepcloud_mobile/core/player/video_thumbnail_work_lifecycle.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('waits for a stable first frame and never gates first-frame readiness',
      () async {
    final lifecycle = VideoThumbnailWorkLifecycle(
      stableWindow: const Duration(milliseconds: 35),
    );
    var firstFrameReady = false;
    var jobs = 0;
    lifecycle.update(
      identity: 'a',
      firstFrameReady: firstFrameReady,
      buffering: false,
      run: (_, __) async => jobs++,
    );
    expect(jobs, 0);
    firstFrameReady = true;
    lifecycle.update(
      identity: 'a',
      firstFrameReady: firstFrameReady,
      buffering: false,
      run: (_, __) async => jobs++,
    );
    expect(firstFrameReady, isTrue);
    expect(jobs, 0);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(jobs, 1);
    lifecycle.dispose();
  });

  test('buffering cancels work and source changes discard late results',
      () async {
    final lifecycle = VideoThumbnailWorkLifecycle(
      stableWindow: const Duration(milliseconds: 5),
    );
    final started = Completer<void>();
    var published = 0;
    final releaseBufferResult = Completer<void>();
    VideoThumbnailJob run(Completer<void> release) =>
        (token, generation) async {
          started.complete();
          await release.future;
          if (lifecycle.isCurrent(generation, token)) published++;
          expect(token.isCancelled, isTrue);
        };
    lifecycle.update(
      identity: 'old',
      firstFrameReady: true,
      buffering: false,
      run: run(releaseBufferResult),
    );
    await started.future;
    lifecycle.update(
      identity: 'old',
      firstFrameReady: true,
      buffering: true,
      run: run(releaseBufferResult),
    );
    releaseBufferResult.complete();
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(published, 0);

    lifecycle.dispose();
  });

  test('a changed source key rejects a late thumbnail result', () async {
    final lifecycle = VideoThumbnailWorkLifecycle(
      stableWindow: const Duration(milliseconds: 5),
    );
    final started = Completer<void>();
    final release = Completer<void>();
    var published = false;
    lifecycle.update(
      identity: 'source-one',
      firstFrameReady: true,
      buffering: false,
      run: (token, generation) async {
        started.complete();
        await release.future;
        published = lifecycle.isCurrent(generation, token);
      },
    );
    await started.future;
    lifecycle.update(
      identity: 'source-two',
      firstFrameReady: false,
      buffering: false,
      run: (_, __) async {},
    );
    release.complete();
    await Future<void>.delayed(const Duration(milliseconds: 5));

    expect(published, isFalse);
    lifecycle.dispose();
  });
}
