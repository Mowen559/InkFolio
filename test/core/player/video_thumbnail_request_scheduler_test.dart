import 'dart:async';

import 'package:deepcloud_mobile/core/player/video_thumbnail_request_scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('debounces rapid movement and captures only the latest target',
      () async {
    final captured = <Duration>[];
    final scheduler = VideoThumbnailRequestScheduler(
      debounce: const Duration(milliseconds: 15),
      capture: (position, _) async => captured.add(position),
    );
    scheduler.request(const Duration(seconds: 2));
    scheduler.request(const Duration(seconds: 5));
    scheduler.request(const Duration(seconds: 9));
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(captured, [const Duration(seconds: 9)]);
    scheduler.dispose();
  });

  test('serializes capture and coalesces pending targets', () async {
    final firstStarted = Completer<void>();
    final finishFirst = Completer<void>();
    final captured = <Duration>[];
    final scheduler = VideoThumbnailRequestScheduler(
      debounce: const Duration(milliseconds: 5),
      capture: (position, _) async {
        captured.add(position);
        if (captured.length == 1) {
          firstStarted.complete();
          await finishFirst.future;
        }
      },
    );
    scheduler.request(const Duration(seconds: 1));
    await firstStarted.future;
    scheduler.request(const Duration(seconds: 2));
    scheduler.request(const Duration(seconds: 7));
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(captured, [const Duration(seconds: 1)]);

    finishFirst.complete();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(captured, [const Duration(seconds: 1), const Duration(seconds: 7)]);
    scheduler.dispose();
  });

  test('cancel invalidates the active result and clears pending work',
      () async {
    final started = Completer<int>();
    final release = Completer<void>();
    final scheduler = VideoThumbnailRequestScheduler(
      debounce: const Duration(milliseconds: 5),
      capture: (_, requestId) async {
        started.complete(requestId);
        await release.future;
      },
    );
    scheduler.request(const Duration(seconds: 1));
    final requestId = await started.future;
    scheduler.request(const Duration(seconds: 2));
    scheduler.cancel();
    expect(scheduler.isCurrent(requestId), isFalse);
    release.complete();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    scheduler.dispose();
  });
}
