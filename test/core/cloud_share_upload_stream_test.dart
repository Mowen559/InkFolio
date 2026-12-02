import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/market/cloud_share_drive_models.dart';
import 'package:deepcloud_mobile/core/market/cloud_share_upload_stream_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_share_upload_progress_card.dart';

void main() {
  test('paceByteStream emits intact chunks within fluctuating [256KB/s, 512KB/s] bounds', () async {
    final source = Uint8List.fromList(List<int>.generate(128 * 1024, (i) => i & 0xff));
    final sw = Stopwatch()..start();
    final collected = <int>[];
    var chunkCount = 0;

    await for (final chunk in CloudShareUploadStreamHelper.paceByteStream(
      source,
      minBytesPerSecond: 256 * 1024,
      maxBytesPerSecond: 512 * 1024,
      chunkSize: 32 * 1024,
      random: math.Random(42),
    )) {
      chunkCount++;
      collected.addAll(chunk);
    }
    sw.stop();

    expect(chunkCount, 4);
    expect(collected, orderedEquals(source));
    // Lower theoretical time bound: 128 KB / 512 KB/s = 250ms
    expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(230));
  });

  test('CloudShareDriveSummary parses server rate bounds with 256-512 KB/s fallback', () {
    final defaults = CloudShareDriveSummary.fromJson({
      'usedBytes': 0,
      'quotaBytes': 1024,
      'remainingBytes': 1024,
      'quotaEnabled': true,
      'files': [],
    });
    expect(defaults.uploadMinBytesPerSec, 256 * 1024);
    expect(defaults.uploadMaxBytesPerSec, 512 * 1024);

    final custom = CloudShareDriveSummary.fromJson({
      'usedBytes': 0,
      'quotaBytes': 1024,
      'remainingBytes': 1024,
      'quotaEnabled': true,
      'uploadMinBytesPerSec': 128 * 1024,
      'uploadMaxBytesPerSec': 1024 * 1024,
      'files': [],
    });
    expect(custom.uploadMinBytesPerSec, 128 * 1024);
    expect(custom.uploadMaxBytesPerSec, 1024 * 1024);
  });

  testWidgets('CloudShareUploadProgressCard renders read-only policy, progress and cancel without selector', (tester) async {
    var cancelled = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CloudShareUploadProgressCard(
            progress: const CloudUploadProgress(
              stage: CloudUploadStage.uploading,
              sentBytes: 512 * 1024,
              totalBytes: 1024 * 1024,
              bytesPerSecond: 384 * 1024,
              minRateBytesPerSec: 256 * 1024,
              maxRateBytesPerSec: 512 * 1024,
            ),
            onCancel: () => cancelled = true,
          ),
        ),
      ),
    );

    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text('50%'), findsOneWidget);
    expect(find.textContaining('512.0 KB / 1.00 MB'), findsOneWidget);
    expect(find.textContaining('速率 384.0 KB/s'), findsOneWidget);
    expect(find.textContaining('云端限速 256.0 KB/s ~ 512.0 KB/s'), findsOneWidget);
    await tester.tap(find.text('取消'));
    expect(cancelled, isTrue);
  });
}
