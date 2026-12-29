import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/device/device_profile.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/deepcloud_spec.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';
import 'package:deepcloud_mobile/presentation/components/deep_adaptive_grid_view.dart';

void main() {
  group('Mobile grid column resolution', () {
    test('movie_2 keeps 2 columns on mobile while other span-30 card types remain 3 columns', () {
      const threeColSpan = ColTypeResolver.gridCrossAxisCount ~/ 3;
      const twoColSpan = ColTypeResolver.gridCrossAxisCount ~/ 2;

      // movie_2 恢复自然 span=30 的 2 列布局
      for (final width in [360.0, 420.0, 599.0, null, 260.0]) {
        expect(
          ColTypeResolver.resolveResponsiveSpan(ArticleColType.movie2, width),
          twoColSpan,
          reason: 'movie_2 @ $width',
        );
      }

      // pic_2 / card_pic_2 等仍保持移动端 3 列统一策略
      for (final type in [
        ArticleColType.pic2,
        ArticleColType.pic2Card,
        ArticleColType.cardPic2,
        ArticleColType.cardPic22,
      ]) {
        expect(ColTypeResolver.resolveResponsiveSpan(type, 360), threeColSpan, reason: '${type.code} @ 360');
        expect(ColTypeResolver.resolveResponsiveSpan(type, 420), threeColSpan, reason: '${type.code} @ 420');
        expect(ColTypeResolver.resolveResponsiveSpan(type, 599), threeColSpan, reason: '${type.code} @ 599');
        expect(ColTypeResolver.resolveResponsiveSpan(type, null), threeColSpan, reason: '${type.code} @ null');
        // 超窄分屏保留 2 列防挤压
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

    testWidgets('DeviceProfile.getResponsiveColumnCount matches mobile movie2=2 and pic2=3', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      int? movie2Cols;
      int? pic2Cols;
      int? movie3Cols;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              movie2Cols = DeviceProfile.getResponsiveColumnCount(
                context: context,
                colType: ArticleColType.movie2,
              );
              pic2Cols = DeviceProfile.getResponsiveColumnCount(
                context: context,
                colType: ArticleColType.pic2,
              );
              movie3Cols = DeviceProfile.getResponsiveColumnCount(
                context: context,
                colType: ArticleColType.movie3,
              );
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(movie2Cols, 2);
      expect(pic2Cols, 3);
      expect(movie3Cols, 3);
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
