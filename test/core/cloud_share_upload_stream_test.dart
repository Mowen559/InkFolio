import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/market/cloud_share_upload_stream_helper.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/cloud_share_upload_progress_card.dart';

void main() {
  test('paceByteStream emits intact chunks with rate limiting bounds', () async {
    final source = Uint8List.fromList(List<int>.generate(96 * 1024, (i) => i & 0xff));
    final sw = Stopwatch()..start();
    final collected = <int>[];
    var chunkCount = 0;

    await for (final chunk in CloudShareUploadStreamHelper.paceByteStream(
      source,
      maxBytesPerSecond: 256 * 1024,
      chunkSize: 32 * 1024,
    )) {
      chunkCount++;
      collected.addAll(chunk);
    }
    sw.stop();

    expect(chunkCount, 3);
    expect(collected, orderedEquals(source));
    expect(sw.elapsedMilliseconds, greaterThanOrEqualTo(250));
  });

  testWidgets('CloudShareUploadProgressCard renders percentage, speed, limit and cancel', (tester) async {
    var cancelled = false;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CloudShareUploadProgressCard(
            progress: const CloudUploadProgress(
              stage: CloudUploadStage.uploading,
              sentBytes: 512 * 1024,
              totalBytes: 1024 * 1024,
              bytesPerSecond: 256 * 1024,
              rateLimitBytesPerSec: 512 * 1024,
            ),
            onCancel: () => cancelled = true,
          ),
        ),
      ),
    );

    expect(find.text('50%'), findsOneWidget);
    expect(find.textContaining('512.0 KB / 1.00 MB'), findsOneWidget);
    expect(find.textContaining('速率 256.0 KB/s'), findsOneWidget);
    expect(find.textContaining('限速上限 512.0 KB/s'), findsOneWidget);
    await tester.tap(find.text('取消'));
    expect(cancelled, isTrue);
  });
}
