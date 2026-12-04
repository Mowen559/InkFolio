import 'package:deepcloud_mobile/presentation/pages/reader/comic_scroll_page_tracker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('resolveVisibleComicPageIndex', () {
    test('returns 0 at top and last index at bottom', () {
      const bounds = [
        ComicPageBounds(index: 0, top: 0, bottom: 800),
        ComicPageBounds(index: 1, top: 800, bottom: 1600),
      ];
      expect(
        resolveVisibleComicPageIndex(
          bounds,
          200,
          totalCount: 5,
          pixels: 0,
          maxScrollExtent: 3000,
        ),
        0,
      );
      expect(
        resolveVisibleComicPageIndex(
          bounds,
          200,
          totalCount: 5,
          pixels: 2999,
          maxScrollExtent: 3000,
        ),
        4,
      );
    });

    test('selects item covering probeY in the middle of scroll', () {
      const bounds = [
        ComicPageBounds(index: 2, top: -600, bottom: 100),
        ComicPageBounds(index: 3, top: 100, bottom: 900),
        ComicPageBounds(index: 4, top: 900, bottom: 1700),
      ];
      expect(
        resolveVisibleComicPageIndex(
          bounds,
          250,
          totalCount: 10,
          pixels: 1500,
          maxScrollExtent: 6000,
        ),
        3,
      );
    });
  });

  testWidgets('ComicScrollViewport updates page index as user scrolls', (tester) async {
    final tracker = ComicScrollPageTracker();
    final controller = ScrollController();
    addTearDown(controller.dispose);

    var currentPage = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            height: 600,
            child: StatefulBuilder(
              builder: (context, setState) {
                return ComicScrollViewport(
                  tracker: tracker,
                  controller: controller,
                  itemCount: 10,
                  currentPageIndex: currentPage,
                  onPageChanged: (idx) => setState(() => currentPage = idx),
                  itemBuilder: (ctx, idx) => SizedBox(
                    height: 500,
                    child: Center(child: Text('Page $idx')),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );

    expect(currentPage, 0);

    await tester.drag(find.byType(ListView), const Offset(0, -900));
    await tester.pumpAndSettle();

    expect(controller.offset, greaterThan(0));
    expect(currentPage, greaterThan(0));
  });
}
