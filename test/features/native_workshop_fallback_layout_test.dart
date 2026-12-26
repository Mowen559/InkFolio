import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/text_layout_tile.dart';

void main() {
  testWidgets('原生组件降级渲染：轮播图片不崩溃、筛选组名不裁切、胶囊按文字自适应', (tester) async {
    final carouselItem = RuleItem(
      title: ' ',
      url: 'hiker://empty',
      colType: ArticleColType.textCenter1,
      extra: {
        'nativeCarousel': {
          'style': 'overlay',
          'height': 200,
          'inset': 8,
          'autoplay': false,
          'items': [
            {
              'id': 'b1',
              'title': '韩立乐上师元婴斗法',
              'pic': 'https://images.example/banner.jpg',
              'blurb': '',
              'url': 'hiker://page/erji?rule=DemoRule&vid=123',
            },
          ],
        },
      },
    );
    final floatingItem = RuleItem(
      title: '',
      url: 'hiker://empty',
      colType: ArticleColType.blankBlock,
      extra: {
        'height': 272,
        'nativeView': {
          'kind': 'floatingCategories',
          'rowHeight': 44,
          'maxHeight': 360,
          'position': 'top',
          'groups': [
            {
              'id': 'type',
              'title': '频道',
              'selected': '1',
              'items': [
                {'id': '1', 'title': '连续剧', 'url': 'hiker://empty'},
                {'id': '2', 'title': '全部', 'url': 'hiker://empty'},
              ],
            },
          ],
        },
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => SingleChildScrollView(
              child: Column(
                children: [
                  SizedBox(
                      width: 400,
                      child: TextLayoutTile.buildTextCenter(ctx, carouselItem, () {})),
                  SizedBox(
                      width: 400,
                      child: TextLayoutTile.buildBlankBlock(ctx, floatingItem, () {})),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);

    final titleFinder = find.text('频道');
    final titlePara = tester.renderObject<RenderParagraph>(titleFinder);
    expect(titlePara.didExceedMaxLines, isFalse);

    for (final label in ['连续剧', '全部']) {
      final chipFinder = find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate(
            (w) => w is Container && w.constraints != null),
      );
      final chipSize = tester.getSize(chipFinder.first);
      expect(chipSize.width, lessThan(140));
      expect(chipSize.height, lessThan(44));
    }
  });

  testWidgets('轮播自动播放：切后台暂停，回前台恢复', (tester) async {
    final carouselItem = RuleItem(
      title: ' ',
      url: 'hiker://empty',
      colType: ArticleColType.textCenter1,
      extra: {
        'nativeCarousel': {
          'style': 'overlay',
          'height': 200,
          'autoplay': true,
          'items': [
            {'id': 'b1', 'title': '第一张', 'pic': '', 'url': 'hiker://empty'},
            {'id': 'b2', 'title': '第二张', 'pic': '', 'url': 'hiker://empty'},
          ],
        },
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => SizedBox(
              width: 400,
              child: TextLayoutTile.buildTextCenter(ctx, carouselItem, () {}),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('第一张'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('第一张'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(find.text('第二张'), findsOneWidget);
  });
}
