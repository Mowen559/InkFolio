import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/text_layout_tile.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';

void main() {
  testWidgets('text_center_1 排序统计控制条保持小巧中立胶囊且不展示手指图标', (tester) async {
    tester.view.physicalSize = const Size(340, 600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var tapped = 0;
    final item = RuleItem(
      title: '共 1 集 · 正序 ⇅ 点击切换',
      url: "hiker://empty@lazyRule=.js:putVar('order','1');refreshPage();",
      colType: ArticleColType.textCenter1,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextLayoutTile.buildTextCenter(context, item, () => tapped++),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('共 1 集 · 正序 ⇅ 点击切换'), findsOneWidget);
    expect(find.byIcon(Icons.touch_app_rounded), findsNothing);
    expect(find.byIcon(Icons.swap_vert_rounded), findsNothing);

    final size = tester.getSize(find.byType(InkWell));
    expect(size.height, lessThanOrEqualTo(32));

    await tester.tap(find.byType(InkWell));
    await tester.pump();
    expect(tapped, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('常规与强调 text_center_1 均收敛尺寸且绝不显示手指点击图标', (tester) async {
    var normalTapped = 0;
    var highlightedTapped = 0;
    final normalItem = RuleItem(
      title: '查看完整片单',
      url: 'https://example.com/all',
      colType: ArticleColType.textCenter1,
    );
    final highlightedItem = RuleItem(
      title: '““确认立即进入””',
      url: 'hiker://empty@lazyRule=.js:refreshPage()',
      colType: ArticleColType.textCenter1,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Column(
            children: [
              Builder(
                builder: (context) => TextLayoutTile.buildTextCenter(context, normalItem, () => normalTapped++),
              ),
              Builder(
                builder: (context) => TextLayoutTile.buildTextCenter(context, highlightedItem, () => highlightedTapped++),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.textContaining('查看完整片单'), findsOneWidget);
    expect(find.textContaining('确认立即进入'), findsOneWidget);
    expect(find.byIcon(Icons.touch_app_rounded), findsNothing);
    expect(find.byIcon(Icons.check_circle_rounded), findsOneWidget);

    await tester.tap(find.textContaining('查看完整片单'));
    await tester.tap(find.textContaining('确认立即进入'));
    await tester.pump();
    expect(normalTapped, 1);
    expect(highlightedTapped, 1);
    expect(tester.takeException(), isNull);
  });
}
