import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/marquee_title_text.dart';

void main() {
  testWidgets('MarqueeTitleText scrolls overflowing title continuously', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 72,
              child: MarqueeTitleText(
                text: '这是一个非常非常长的跑马灯影片标题需要横向滚动显示',
                style: const TextStyle(fontSize: 14),
              ),
            ),
          ),
        ),
      ),
    );
    // first frame measures text, post-frame callback creates the repeating controller
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    final transforms = find.descendant(
      of: find.byType(MarqueeTitleText),
      matching: find.byType(Transform),
    );
    expect(transforms, findsOneWidget);
    final firstX = tester.widget<Transform>(transforms).transform.getTranslation().x;
    await tester.pump(const Duration(milliseconds: 500));
    final secondX = tester.widget<Transform>(transforms).transform.getTranslation().x;
    expect(firstX, lessThanOrEqualTo(0));
    expect(secondX, lessThan(0));
    expect(secondX, isNot(equals(firstX)));

    // dispose ticker before test teardown
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('MarqueeTitleText keeps short title static without a ticker', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 200,
            child: MarqueeTitleText(text: '短标题', style: TextStyle(fontSize: 14)),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.descendant(
        of: find.byType(MarqueeTitleText),
        matching: find.byType(Transform),
      ),
      findsNothing,
    );
    expect(find.text('短标题'), findsOneWidget);
  });
}
