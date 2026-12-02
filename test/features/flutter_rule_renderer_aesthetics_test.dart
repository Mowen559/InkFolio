import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_image.dart';

void main() {
  Widget wrapWithWidth(double width, Widget child) => MaterialApp(
        home: Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(width: width, child: child),
          ),
        ),
      );

  group('Flutter 小程序卡片现代美学契约测试', () {
    testWidgets('MovieCardTile 标题左对齐展示且状态胶囊悬浮于海报左下角', (tester) async {
      final item = RuleItem(
        title: '短名片',
        desc: '更新至12集',
        img: '',
        url: 'hiker://empty',
        colType: ArticleColType.movie3,
      );

      await tester.pumpWidget(
        wrapWithWidth(
          220,
          Builder(
            builder: (ctx) => ColTypeResolver.buildItemWidget(
              context: ctx,
              item: item,
              onTap: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      final titleFinder = find.text('短名片');
      final badgeFinder = find.text('更新至12集');
      expect(titleFinder, findsOneWidget);
      expect(badgeFinder, findsOneWidget);

      final titleRect = tester.getRect(titleFinder);
      final badgeRect = tester.getRect(badgeFinder);
      // 左对齐排版：标题起始位置应贴近左侧而非居中
      expect(titleRect.left, lessThan(24.0));
      // 状态胶囊应悬浮于海报左下角且不占满全宽
      expect(badgeRect.left, lessThan(24.0));
      expect(badgeRect.width, lessThan(140.0));
    });

    testWidgets('PicCardTile card_pic_3 左对齐，card_pic_3_center 保持居中', (tester) async {
      final leftItem = RuleItem(
        title: '左齐方卡',
        colType: ArticleColType.cardPic3,
      );
      final centerItem = RuleItem(
        title: '居中方卡',
        colType: ArticleColType.cardPic3Center,
      );

      await tester.pumpWidget(
        wrapWithWidth(
          220,
          Builder(
            builder: (ctx) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ColTypeResolver.buildItemWidget(context: ctx, item: leftItem, onTap: () {}),
                ColTypeResolver.buildItemWidget(context: ctx, item: centerItem, onTap: () {}),
              ],
            ),
          ),
        ),
      );
      await tester.pump();

      final leftRect = tester.getRect(find.text('左齐方卡'));
      final centerRect = tester.getRect(find.text('居中方卡'));
      expect(leftRect.left, lessThan(24.0));
      expect((centerRect.center.dx - 110.0).abs(), lessThan(8.0));
    });

    testWidgets('HikerImage 加载占位不使用刺眼转圈 CircularProgressIndicator', (tester) async {
      await tester.pumpWidget(
        wrapWithWidth(
          160,
          const SizedBox(
            width: 120,
            height: 160,
            child: HikerImage(imageUrl: 'https://example.com/poster.jpg'),
          ),
        ),
      );
      await tester.pump();

      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.image_outlined), findsOneWidget);
    });
  });
}
