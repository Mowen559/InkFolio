import 'package:deepcloud_mobile/core/market/rule_clipboard_detector.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() {
    final det = RuleClipboardDetector.instance;
    det.stopForegroundWatch();
    det.resetHistory();
    det.debugFocusRetryDelaysOverride = null;
    det.debugReadClipboardOverride = null;
    det.debugIsDesktopOverride = null;
    det.debugIsAndroidOverride = null;
  });

  testWidgets('retries with escalating backoff until delayed clipboard focus yields invite',
      (tester) async {
    final det = RuleClipboardDetector.instance;
    var readCount = 0;
    det.debugFocusRetryDelaysOverride = const [
      Duration(milliseconds: 20),
      Duration(milliseconds: 25),
      Duration(milliseconds: 30),
    ];
    det.debugIsDesktopOverride = false;
    det.debugIsAndroidOverride = false;
    det.debugReadClipboardOverride = () async {
      readCount++;
      // 模拟前 2 次因窗口焦点未就绪读到空串，第 3 次成功读到一起听看口令
      if (readCount < 3) return '';
      return '一起听看房间口令：AB12CD';
    };

    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: ElevatedButton(
              onPressed: () => det.resumeForegroundWatch(ctx),
              child: const Text('resume'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('resume'));
    await tester.pump(const Duration(milliseconds: 10));
    expect(readCount, 1);
    expect(find.text('加入一起听看房间'), findsNothing);

    await tester.pump(const Duration(milliseconds: 30));
    expect(readCount, 2);
    expect(find.text('加入一起听看房间'), findsNothing);

    await tester.pump(const Duration(milliseconds: 40));
    expect(readCount, 3);
    expect(find.text('加入一起听看房间'), findsOneWidget);

    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });

  testWidgets('Android foreground watch polls while iOS does not poll periodically',
      (tester) async {
    final det = RuleClipboardDetector.instance;
    var clipValue = '';
    var reads = 0;
    det.debugFocusRetryDelaysOverride = const [];
    det.debugReadClipboardOverride = () async {
      reads++;
      return clipValue;
    };

    late BuildContext capturedCtx;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) {
            capturedCtx = ctx;
            return const Scaffold(body: SizedBox());
          },
        ),
      ),
    );

    // iOS：无周期轮询
    det.debugIsDesktopOverride = false;
    det.debugIsAndroidOverride = false;
    det.startForegroundWatch(() => capturedCtx);
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
    expect(reads, 1);

    // Android：前台按 2500ms 低功耗周期轮询（全屏播放期间跳过）
    reads = 0;
    det.stopForegroundWatch();
    det.debugIsAndroidOverride = true;
    det.startForegroundWatch(() => capturedCtx);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    expect(reads, 1);
    clipValue = '一起听看房间口令：EF56GH';
    await tester.pump(const Duration(milliseconds: 2600));
    await tester.pump();
    expect(reads, greaterThanOrEqualTo(2));
    expect(find.text('加入一起听看房间'), findsOneWidget);

    det.stopForegroundWatch();
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
  });
}
