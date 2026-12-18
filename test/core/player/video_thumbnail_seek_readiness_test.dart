import 'package:flutter_test/flutter_test.dart';

import 'package:deepcloud_mobile/core/player/video_thumbnail_seek_readiness.dart';

void main() {
  test('waits until the seek position reaches the requested target', () async {
    var reads = 0;
    final ready = await VideoThumbnailSeekReadiness.waitUntilNearTarget(
      readPosition: () {
        reads++;
        return reads < 2 ? Duration.zero : const Duration(seconds: 40);
      },
      target: const Duration(seconds: 40),
      isCurrent: () => true,
      timeout: const Duration(milliseconds: 200),
      pollInterval: const Duration(milliseconds: 1),
    );

    expect(ready, isTrue);
    expect(reads, 2);
  });

  test('rejects an unsettled or superseded seek', () async {
    final stuck = await VideoThumbnailSeekReadiness.waitUntilNearTarget(
      readPosition: () => Duration.zero,
      target: const Duration(seconds: 40),
      isCurrent: () => true,
      timeout: const Duration(milliseconds: 5),
      pollInterval: const Duration(milliseconds: 1),
    );
    final stale = await VideoThumbnailSeekReadiness.waitUntilNearTarget(
      readPosition: () => Duration.zero,
      target: const Duration(seconds: 40),
      isCurrent: () => false,
    );

    expect(stuck, isFalse);
    expect(stale, isFalse);
  });

  test('accepts the requested position within one second', () async {
    final ready = await VideoThumbnailSeekReadiness.waitUntilNearTarget(
      readPosition: () => const Duration(milliseconds: 40500),
      target: const Duration(seconds: 40),
      isCurrent: () => true,
    );

    expect(ready, isTrue);
  });

  test('waits for playback to advance after a seek', () async {
    var reads = 0;
    final advanced = await VideoThumbnailSeekReadiness.waitUntilAdvanced(
      readPosition: () {
        reads++;
        return reads < 2
            ? const Duration(seconds: 40)
            : const Duration(milliseconds: 40150);
      },
      fromPosition: const Duration(seconds: 40),
      isCurrent: () => true,
      timeout: const Duration(milliseconds: 200),
      pollInterval: const Duration(milliseconds: 1),
    );

    expect(advanced, isTrue);
  });

  test('rejects a frame that never advances or is cancelled', () async {
    final stuck = await VideoThumbnailSeekReadiness.waitUntilAdvanced(
      readPosition: () => const Duration(seconds: 40),
      fromPosition: const Duration(seconds: 40),
      isCurrent: () => true,
      timeout: const Duration(milliseconds: 5),
      pollInterval: const Duration(milliseconds: 1),
    );
    final stale = await VideoThumbnailSeekReadiness.waitUntilAdvanced(
      readPosition: () => const Duration(milliseconds: 40150),
      fromPosition: const Duration(seconds: 40),
      isCurrent: () => false,
    );

    expect(stuck, isFalse);
    expect(stale, isFalse);
  });

  test('provides wider keyframe tolerance for network sources than local files',
      () {
    final netTol = VideoThumbnailSeekReadiness.toleranceFor(
      isNetworkSource: true,
    );
    final localTol = VideoThumbnailSeekReadiness.toleranceFor(
      isNetworkSource: false,
    );
    expect(netTol, const Duration(seconds: 10));
    expect(localTol, const Duration(seconds: 2));
    expect(
      VideoThumbnailSeekReadiness.isNearTarget(
        const Duration(seconds: 845),
        const Duration(seconds: 852),
        tolerance: netTol,
      ),
      isTrue,
    );
    expect(
      VideoThumbnailSeekReadiness.isNearTarget(
        const Duration(seconds: 845),
        const Duration(seconds: 852),
        tolerance: localTol,
      ),
      isFalse,
    );
  });

  test('rejects stale previousPosition until position moves toward new target',
      () async {
    var reads = 0;
    final ready = await VideoThumbnailSeekReadiness.waitUntilNearTarget(
      readPosition: () {
        reads++;
        return reads < 3
            ? const Duration(seconds: 851)
            : const Duration(seconds: 843);
      },
      target: const Duration(seconds: 843),
      previousPosition: const Duration(seconds: 851),
      tolerance: const Duration(seconds: 10),
      stalePositionGrace: const Duration(milliseconds: 500),
      timeout: const Duration(milliseconds: 200),
      pollInterval: const Duration(milliseconds: 1),
      isCurrent: () => true,
    );

    expect(ready, isTrue);
    expect(reads, 3);
  });
}
