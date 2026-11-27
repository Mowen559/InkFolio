import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/download/download_service.dart';
import 'package:deepcloud_mobile/presentation/pages/downloads/download_task_card.dart';
import 'package:deepcloud_mobile/presentation/theme/app_theme.dart';

void main() {
  group('DownloadTaskCard 手机窄屏防挤压测试', () {
    testWidgets('360dp 屏幕下作品标题占满头部宽度且操作按钮独立成行不挤压', (tester) async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(14),
              child: DownloadTaskCard(
                task: const {
                  'id': 'MINO_凡人修仙传_第201集',
                  'series_title': '凡人修仙传 年番 第四季 4K 高码率收藏版',
                  'episode_title': '第201集',
                  'rule_title': 'MINO',
                },
                mediaType: DownloadMediaType.video,
                liveStatus: 'downloading',
                liveProgress: 0.167,
                liveBytes: 178 * 1024 * 1024,
                onDelete: () {},
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('凡人修仙传 年番 第四季 4K 高码率收藏版'), findsOneWidget);
      expect(find.text('第201集'), findsOneWidget);
      expect(find.text('边下边播'), findsOneWidget);
      expect(find.text('暂停'), findsOneWidget);
      expect(find.text('16.7%'), findsOneWidget);

      final titleRect = tester.getRect(find.text('凡人修仙传 年番 第四季 4K 高码率收藏版'));
      final episodeRect = tester.getRect(find.text('第201集'));
      final streamBtnRect = tester.getRect(find.text('边下边播'));
      expect(titleRect.width, greaterThan(180));
      expect(episodeRect.height, lessThan(24));
      expect(titleRect.bottom, lessThan(streamBtnRect.top));
    });
  });
}
