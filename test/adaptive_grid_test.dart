import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/deepcloud_spec.dart';
import 'package:deepcloud_mobile/presentation/components/deep_adaptive_grid_view.dart';
import 'package:deepcloud_mobile/presentation/components/deep_media_card.dart';

void main() {
  group('DeepAdaptiveGridView Tests', () {
    final mockItems = [
      const DeepMediaItem(
        id: '1',
        title: '流浪地球 2',
        cover: 'https://example.com/earth2.jpg',
        badge: '4K 蓝光',
        description: '人类命运共同体的抉择',
        layoutIntent: DeepLayoutIntent.posterGrid,
        action: DeepActionContract(type: DeepActionType.detail, target: 'http://test.com/1'),
      ),
      const DeepMediaItem(
        id: '2',
        title: '奥本海默',
        cover: 'https://example.com/oppenheimer.jpg',
        badge: 'IMAX 原画',
        description: '普罗米修斯的火种',
        layoutIntent: DeepLayoutIntent.posterGrid,
        action: DeepActionContract(type: DeepActionType.detail, target: 'http://test.com/2'),
      ),
      const DeepMediaItem(
        id: '3',
        title: '大头条 Banner',
        cover: 'https://example.com/banner.jpg',
        layoutIntent: DeepLayoutIntent.bannerCarousel,
        action: DeepActionContract(type: DeepActionType.link, target: 'http://test.com/banner'),
      ),
    ];

    testWidgets('renders banner and poster cards in adaptive viewport', (tester) async {
      // 模拟 PC 宽屏 1920x1080 视口
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      DeepMediaItem? tappedItem;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeepAdaptiveGridView(
              items: mockItems,
              onItemTap: (it) => tappedItem = it,
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // 验证标题正常渲染
      expect(find.text('流浪地球 2'), findsOneWidget);
      expect(find.text('奥本海默'), findsOneWidget);
      expect(find.text('大头条 Banner'), findsOneWidget);

      // 验证卡片组件生成
      expect(find.byType(DeepMediaCard), findsNWidgets(2));

      // 点击测试
      await tester.tap(find.text('流浪地球 2'));
      await tester.pump();
      expect(tappedItem?.title, '流浪地球 2');
    });
  });
}
