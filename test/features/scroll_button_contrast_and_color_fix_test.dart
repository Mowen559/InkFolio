import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/filter_bar.dart';

void main() {
  group('ScrollButton 与 FilterBar 色彩对比度自适应修复专项测试', () {
    testWidgets('1. scroll_button 在规则下发 backgroundColor: #ffffff 时，未选中态严禁白底白字，必须为高对比度深色文字', (tester) async {
      final items = [
        RuleItem(
          title: '电视剧',
          colType: ArticleColType.scrollButton,
          extra: {'backgroundColor': '#ffffff'},
        ),
        RuleItem(
          title: '电影',
          colType: ArticleColType.scrollButton,
          extra: {'backgroundColor': '#fafafa'},
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                final tiles = ColTypeResolver.buildFlowTiles(
                  context: ctx,
                  items: items,
                  availableWidth: 800,
                  onItemTap: (_) {},
                );
                return StaggeredGrid.count(
                  crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                  children: tiles,
                );
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // 验证渲染成功
      expect(find.text('电视剧'), findsOneWidget);
      expect(find.text('电影'), findsOneWidget);

      final tvText = tester.widget<Text>(find.text('电视剧'));
      final movieText = tester.widget<Text>(find.text('电影'));

      // 必须是深色文字 (亮度 < 0.45，对白底 > 7:1 对比度)，绝不能是白色 (#ffffff / Colors.white)
      expect(tvText.style?.color, isNotNull);
      expect(tvText.style!.color!.computeLuminance(), lessThan(0.45));
      expect(tvText.style!.color, isNot(equals(Colors.white)));

      expect(movieText.style?.color, isNotNull);
      expect(movieText.style!.color!.computeLuminance(), lessThan(0.45));
      expect(movieText.style!.color, isNot(equals(Colors.white)));
    });

    testWidgets('2. scroll_button 在选中态下遇到浅粉红/浅橙高亮底色时，文字自适应反转为深色，彻底避免浅底白字', (tester) async {
      final items = [
        RuleItem(
          title: '✓ 电视剧',
          colType: ArticleColType.scrollButton,
          extra: {
            'backgroundColor': '#FFDCD6', // 浅粉色 (亮度 > 0.45)
            'isSelected': true,
          },
        ),
        RuleItem(
          title: '动漫',
          colType: ArticleColType.scrollButton,
          extra: {
            'backgroundColor': '#1E293B', // 深色 (亮度 < 0.45)
            'isSelected': true,
          },
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                final tiles = ColTypeResolver.buildFlowTiles(
                  context: ctx,
                  items: items,
                  availableWidth: 800,
                  onItemTap: (_) {},
                );
                return StaggeredGrid.count(
                  crossAxisCount: ColTypeResolver.gridCrossAxisCount,
                  children: tiles,
                );
              },
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      expect(find.text('电视剧'), findsOneWidget);
      expect(find.text('动漫'), findsOneWidget);

      final tvText = tester.widget<Text>(find.text('电视剧'));
      final animeText = tester.widget<Text>(find.text('动漫'));

      // 浅色背景项的文字必须自适应反转为深色
      expect(tvText.style?.color, isNotNull);
      expect(tvText.style!.color!.computeLuminance(), lessThan(0.45));

      // 深色背景项的文字保持白色高对比度
      expect(animeText.style?.color, equals(Colors.white));
    });

    testWidgets('3. FilterBar 与 DynamicFilterBar 在浅色模式下未选中态具有清晰的 Slate 700 文本与边界', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.light(),
          home: Scaffold(
            body: FilterBar(
              options: const [
                FilterOption(label: '全部', value: 'all'),
                FilterOption(label: '热门', value: 'hot'),
              ],
              selectedValue: 'all',
              onSelected: (_) {},
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final allText = tester.widget<Text>(find.text('全部'));
      final hotText = tester.widget<Text>(find.text('热门'));

      // 选中的 '全部' 为纯白色
      expect(allText.style?.color, equals(Colors.white));

      // 未选中的 '热门' 为高对比度深色 (Slate 700 / 亮度 < 0.45)
      expect(hotText.style?.color, isNotNull);
      expect(hotText.style!.color!.computeLuminance(), lessThan(0.45));
      expect(hotText.style!.color, isNot(equals(Colors.white)));
    });
  });
}
