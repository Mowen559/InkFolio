import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/deepcloud_spec.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/deep_adaptive_grid_view.dart';

void main() {
  group('Mobile grid column resolution', () {
    test('ColTypeResolver keeps span-30 poster/card types at 2 columns on mobile', () {
      const threeColSpan = ColTypeResolver.gridCrossAxisCount ~/ 3;
      const twoColSpan = ColTypeResolver.gridCrossAxisCount ~/ 2;

      for (final type in [
        ArticleColType.movie2,
        ArticleColType.pic2,
        ArticleColType.pic2Card,
        ArticleColType.cardPic2,
        ArticleColType.cardPic22,
      ]) {
        expect(ColTypeResolver.resolveResponsiveSpan(type, 360), twoColSpan, reason: '${type.code} @ 360');
        expect(ColTypeResolver.resolveResponsiveSpan(type, 420), twoColSpan, reason: '${type.code} @ 420');
        expect(ColTypeResolver.resolveResponsiveSpan(type, 599), twoColSpan, reason: '${type.code} @ 599');
        expect(ColTypeResolver.resolveResponsiveSpan(type, null), twoColSpan, reason: '${type.code} @ null');
        expect(ColTypeResolver.resolveResponsiveSpan(type, 260), twoColSpan, reason: '${type.code} @ 260');
      }

      // 枚举契约原值不变
      expect(ArticleColType.movie2.spanCount, 30);
      expect(ArticleColType.cardPic2.spanCount, 30);
      expect(ArticleColType.movie3.spanCount, 20);

      // movie_3 仍保持移动端 3 列
      expect(ColTypeResolver.resolveResponsiveSpan(ArticleColType.movie3, 390), threeColSpan);
      expect(ColTypeResolver.resolveResponsiveSpan(ArticleColType.cardPic3, 390), threeColSpan);

      // 非竖版/方块海报类型保持原有 2 列
      for (final preserved in [
        ArticleColType.cardPic22Left,
        ArticleColType.icon2,
        ArticleColType.icon2Round,
        ArticleColType.text2,
      ]) {
        expect(
          ColTypeResolver.resolveResponsiveSpan(preserved, 390),
          twoColSpan,
          reason: '${preserved.code} should remain 2 columns',
        );
      }
    });

    testWidgets('DeviceProfile.getResponsiveColumnCount returns 2 for movie2 on compact viewport', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      int? cols;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              cols = DeviceProfile.getResponsiveColumnCount(
                context: context,
                colType: ArticleColType.movie2,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(cols, 2);
    });

    testWidgets('DeepAdaptiveGridView uses 3 columns on 390dp mobile and 2 columns below 300dp', (tester) async {
      final items = List.generate(
        6,
        (i) => DeepMediaItem(
          id: '$i',
          title: 'Item $i',
          cover: '',
          layoutIntent: DeepLayoutIntent.posterGrid,
          action: DeepActionContract(type: DeepActionType.detail, target: 'https://example.com/$i'),
        ),
      );

      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepAdaptiveGridView(items: items, onItemTap: (_) {}),
          ),
        ),
      );
      await tester.pump();

      final grid390 = tester.widget<SliverGrid>(find.byType(SliverGrid));
      final delegate390 = grid390.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(delegate390.crossAxisCount, 3);

      tester.view.physicalSize = const Size(260, 844);
      await tester.pump();

      final grid260 = tester.widget<SliverGrid>(find.byType(SliverGrid));
      final delegate260 = grid260.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(delegate260.crossAxisCount, 2);
    });
  });
}
