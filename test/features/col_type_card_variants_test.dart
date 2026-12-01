import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';

void main() {
  Widget wrapItem(RuleItem item) => MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 240,
              child: Builder(
                builder: (ctx) => ColTypeResolver.buildItemWidget(
                  context: ctx,
                  item: item,
                  onTap: () {},
                ),
              ),
            ),
          ),
        ),
      );

  group('col_type 卡片变体精细分化测试', () {
    testWidgets('card_pic_2_2_left 渲染左图右文横置卡，card_pic_2_2 使用 1.6 宽高比', (tester) async {
      final leftItem = RuleItem.fromJson({
        'title': '左图右文标题',
        'desc': '副标题说明',
        'col_type': 'card_pic_2_2_left',
      });
      await tester.pumpWidget(wrapItem(leftItem));
      expect(find.text('左图右文标题'), findsOneWidget);
      expect(find.text('副标题说明'), findsOneWidget);
      expect(find.byType(Row), findsWidgets);

      final compactItem = RuleItem.fromJson({
        'title': '横向图卡',
        'col_type': 'card_pic_2_2',
      });
      await tester.pumpWidget(wrapItem(compactItem));
      final ratioWidget = tester.widget<AspectRatio>(find.byType(AspectRatio).first);
      expect(ratioWidget.aspectRatio, closeTo(1.6, 0.001));
    });

    testWidgets('icon_4_card / icon_small_4 / icon_round_4 各自区分容器与形状', (tester) async {
      final smallItem = RuleItem.fromJson({'title': '小图标', 'col_type': 'icon_small_4'});
      await tester.pumpWidget(wrapItem(smallItem));
      expect(find.byType(ClipRRect), findsOneWidget);
      expect(find.byType(ClipOval), findsNothing);
      final smallBox = tester.getSize(find.byType(ClipRRect).first);
      expect(smallBox.width, equals(36));

      final roundItem = RuleItem.fromJson({'title': '圆图标', 'col_type': 'icon_round_4'});
      await tester.pumpWidget(wrapItem(roundItem));
      expect(find.byType(ClipOval), findsOneWidget);
      final roundBox = tester.getSize(find.byType(ClipOval).first);
      expect(roundBox.width, equals(48));
    });
  });
}
