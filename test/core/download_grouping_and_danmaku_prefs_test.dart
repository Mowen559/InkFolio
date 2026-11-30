import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/download/download_media_classifier.dart';
import 'package:deepcloud_mobile/presentation/pages/downloads/download_series_group_card.dart';
import 'package:deepcloud_mobile/presentation/pages/downloads/download_series_grouping.dart';

void main() {
  group('DownloadSeriesGrouping 按剧统合与自然升序排序', () {
    test('将乱序缓存的小城良方 5/1/10/3 归并到同一作品并从小到大排列', () {
      final rawTasks = <Map<String, dynamic>>[
        {
          'id': 't5',
          'series_title': '小城良方',
          'episode_title': '第5集',
          'media_type': 'video',
          'status': 'completed',
          'progress': 1.0,
          'total_bytes': 500,
          'local_path': '/tmp/5.mp4',
          'created_at': 5000,
        },
        {
          'id': 't10',
          'series_title': '小城良方',
          'episode_title': '第10集',
          'media_type': 'video',
          'status': 'completed',
          'progress': 1.0,
          'total_bytes': 1000,
          'local_path': '/tmp/10.mp4',
          'created_at': 4000,
        },
        {
          'id': 't1',
          'series_title': '小城良方',
          'episode_title': '第1集',
          'media_type': 'video',
          'status': 'completed',
          'progress': 1.0,
          'total_bytes': 100,
          'local_path': '/tmp/1.mp4',
          'created_at': 3000,
        },
        {
          'id': 't3',
          'series_title': '小城良方 - 第3集',
          'episode_title': '',
          'media_type': 'video',
          'status': 'completed',
          'progress': 1.0,
          'total_bytes': 300,
          'local_path': '/tmp/3.mp4',
          'created_at': 2000,
        },
        {
          'id': 'other',
          'series_title': '独立电影',
          'episode_title': 'HD',
          'media_type': 'video',
          'status': 'completed',
          'progress': 1.0,
          'total_bytes': 800,
          'local_path': '/tmp/other.mp4',
          'created_at': 1000,
        },
      ];

      final groups = DownloadSeriesGrouping.groupAndSort(
        rawTasks,
        typeResolver: (_) => DownloadMediaType.video,
        statusResolver: (t) => t['status'] as String,
        progressResolver: (t) => (t['progress'] as num).toDouble(),
        bytesResolver: (t) => (t['total_bytes'] as num).toInt(),
        ascending: true,
      );

      expect(groups.length, equals(2));
      final seriesGroup = groups.firstWhere((g) => g.seriesName == '小城良方');
      expect(seriesGroup.isMultiEpisode, isTrue);
      expect(seriesGroup.tasks.map((t) => t['id']).toList(), equals(['t1', 't3', 't5', 't10']));
      expect(seriesGroup.totalBytes, equals(1900));

      final playlist = DownloadSeriesGrouping.buildOfflinePlaylist(
        seriesGroup.tasks,
        seriesGroup.tasks[1],
        statusResolver: (t) => t['status'] as String,
        verifyFileExists: false,
      );
      expect(playlist.episodes.map((e) => e['title']).toList(), equals(['第1集', '第3集', '第5集', '第10集']));
      expect(playlist.initialIndex, equals(1));
    });

    testWidgets('DownloadSeriesGroupCard 支持收拢与展开单集列表', (tester) async {
      final group = DownloadSeriesGrouping.groupAndSort(
        [
          {'id': 'a3', 'series_title': '小城良方', 'episode_title': '第3集', 'status': 'completed', 'progress': 1.0, 'total_bytes': 100, 'created_at': 2},
          {'id': 'a1', 'series_title': '小城良方', 'episode_title': '第1集', 'status': 'completed', 'progress': 1.0, 'total_bytes': 100, 'created_at': 1},
          {'id': 'a5', 'series_title': '小城良方', 'episode_title': '第5集', 'status': 'completed', 'progress': 1.0, 'total_bytes': 100, 'created_at': 3},
        ],
        typeResolver: (_) => DownloadMediaType.video,
        statusResolver: (t) => t['status'] as String,
        progressResolver: (t) => (t['progress'] as num).toDouble(),
        bytesResolver: (t) => (t['total_bytes'] as num).toInt(),
      ).single;

      var collapsed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (ctx, setState) => DownloadSeriesGroupCard(
                group: group,
                isCollapsed: collapsed,
                statusResolver: (_) => 'completed',
                progressResolver: (_) => 1.0,
                bytesResolver: (_) => 100,
                onToggleCollapse: () => setState(() => collapsed = !collapsed),
                onDeleteSeries: () {},
                onDeleteTask: (_) {},
              ),
            ),
          ),
        ),
      );

      expect(find.text('共 3 集'), findsOneWidget);
      expect(find.text('第1集'), findsOneWidget);
      expect(find.text('第3集'), findsOneWidget);
      expect(find.text('第5集'), findsOneWidget);

      await tester.tap(find.text('小城良方'));
      await tester.pumpAndSettle();

      expect(find.text('第1集 · 第3集 · 第5集'), findsOneWidget);
      expect(find.text('第1集'), findsNothing);
    });
  });

  group('AppSettings 弹幕开关全局持久化', () {
    tearDown(() {
      AppSettings.debugVarWriterOverride = null;
    });

    test('关闭弹幕后持久化写入并保持 danmakuEnabled 为 false', () async {
      final saved = <String, String>{};
      AppSettings.debugVarWriterOverride = (k, v) async {
        saved[k] = v;
      };

      await AppSettings.instance.setDanmakuEnabled(false);
      expect(AppSettings.instance.danmakuEnabled, isFalse);
      expect(saved[AppSettings.keyDanmakuEnabled], equals('0'));

      await AppSettings.instance.setDanmakuEnabled(true);
      expect(AppSettings.instance.danmakuEnabled, isTrue);
      expect(saved[AppSettings.keyDanmakuEnabled], equals('1'));
    });
  });
}
