import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/download/download_media_classifier.dart';
import 'package:deepcloud_mobile/presentation/pages/downloads/downloads_search_filter_bar.dart';

void main() {
  testWidgets('DownloadsSearchFilterBar 将搜索框与分类下拉放在同一顶部行，窄栏自动精简文案', (tester) async {
    DownloadMediaType? picked;

    // 1. 窄侧边栏（310px）：搜索框与分类按钮同处一行，无垂直错位或溢出
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 310,
            child: DownloadsSearchFilterBar(
              embedded: true,
              selectedType: null,
              allTasks: const [
                {'id': '1', 'media_type': 'music'},
                {'id': '2', 'media_type': 'image'},
              ],
              typeResolver: (t) => DownloadMediaClassifier.infer(explicitType: t['media_type']?.toString()),
              onSearchChanged: (_) {},
              onSelectType: (v) => picked = v,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final fieldBox = tester.getRect(find.byType(TextField));
    final dropdownBox = tester.getRect(find.byKey(const ValueKey('downloads_type_dropdown')));
    expect((fieldBox.center.dy - dropdownBox.center.dy).abs(), lessThan(4.0));
    expect(fieldBox.right, lessThanOrEqualTo(dropdownBox.left));
    expect(find.text('全部'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('downloads_type_dropdown')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('音乐').last);
    await tester.pumpAndSettle();
    expect(picked, DownloadMediaType.music);

    // 2. 宽屏（600px）：显示「品类: 全部 (2)」并仍保持同处一行
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 600,
            child: DownloadsSearchFilterBar(
              embedded: false,
              selectedType: null,
              allTasks: const [
                {'id': '1', 'media_type': 'music'},
                {'id': '2', 'media_type': 'image'},
              ],
              typeResolver: (t) => DownloadMediaClassifier.infer(explicitType: t['media_type']?.toString()),
              onSearchChanged: (_) {},
              onSelectType: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('品类: 全部 (2)'), findsOneWidget);
  });
}
