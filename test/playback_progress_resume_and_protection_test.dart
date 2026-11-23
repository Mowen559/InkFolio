import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('播放历史与断点续播防冲刷专项测试', () {
    test('1. 时间格式化在跨小时场景下分秒必须严格以60进制进位', () {
      String formatTime(int seconds) {
        final h = seconds ~/ 3600;
        final m = ((seconds % 3600) ~/ 60).toString().padLeft(2, '0');
        final s = (seconds % 60).toString().padLeft(2, '0');
        if (h > 0) return '$h:$m:$s';
        return '$m:$s';
      }

      expect(formatTime(0), '00:00');
      expect(formatTime(251), '04:11');
      expect(formatTime(5215), '1:26:55'); // 绝不能是 1:86:55
      expect(formatTime(7200), '2:00:00');
      expect(formatTime(7325), '2:02:05');
    });

    test('2. 剧名防污染截断逻辑验证', () {
      String cleanSeriesTitle(String fullTitle, String epTitle) {
        String effectiveSeries = fullTitle;
        if (epTitle.isNotEmpty && effectiveSeries.endsWith(' - $epTitle')) {
          effectiveSeries = effectiveSeries
              .substring(0, effectiveSeries.length - (' - $epTitle').length)
              .trim();
        }
        return effectiveSeries.isNotEmpty ? effectiveSeries : fullTitle;
      }

      expect(cleanSeriesTitle('201 - 201', '201'), '201');
      expect(cleanSeriesTitle('庆余年 - 第1集', '第1集'), '庆余年');
      expect(cleanSeriesTitle('未知影片', '正片'), '未知影片');
      expect(cleanSeriesTitle('201', '201'), '201');
    });

    test('3. AppDatabase 高水位断点防冲刷与防重置实测', () async {
      final rawDb = await databaseFactory.openDatabase(inMemoryDatabasePath);
      await rawDb.execute('''
        CREATE TABLE hk_history (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          rule_title TEXT,
          series_title TEXT,
          episode_title TEXT,
          detail_url TEXT,
          video_url TEXT,
          pic_url TEXT,
          progress INTEGER,
          duration INTEGER,
          update_time INTEGER
        );
      ''');
      final db = AppDatabase.instance;
      db.setDatabaseForTesting(rawDb);

      try {
        const rule = '测试规则';
        const detailUrl = 'https://example.com/detail/123';

        // 1. 初次观看至 251 秒 (4分11秒)
        await db.recordHistory(
          ruleTitle: rule,
          seriesTitle: '测试剧集',
          episodeTitle: '201',
          detailUrl: detailUrl,
          videoUrl: 'https://example.com/play/1.m3u8',
          progress: 251,
          duration: 1200,
        );

        var p = await db.getPlaybackProgress(
          'https://example.com/play/1.m3u8',
          detailUrl: detailUrl,
          episodeTitle: '201',
        );
        expect(p, 251);

        // 2. 模拟从足迹进入后，因播放器未对齐或仅播了 23 秒即退出
        // 上报 progress: 23 秒，断点必须被高水位保护，绝不被冲刷为 23
        await db.recordHistory(
          ruleTitle: rule,
          seriesTitle: '测试剧集 - 201',
          episodeTitle: '201',
          detailUrl: detailUrl,
          videoUrl: 'https://example.com/play/1.m3u8',
          progress: 23,
          duration: 1200,
        );

        p = await db.getPlaybackProgress(
          'https://example.com/play/1.m3u8',
          detailUrl: detailUrl,
          episodeTitle: '201',
        );
        expect(p, 251, reason: '23 秒落后进度绝不能冲刷旧的高水位断点 251 秒');

        // 3. 模拟不同命名格式的回溯查询 (如 '第201集' 回溯 '201')
        p = await db.getPlaybackProgress(
          'https://example.com/new_token_url.m3u8',
          detailUrl: detailUrl,
          episodeTitle: '第201集',
        );
        expect(p, 251, reason: '数字归一化应成功命中 251 秒断点');

        // 4. 用户正常向前播放至 500 秒，断点成功推进
        await db.recordHistory(
          ruleTitle: rule,
          seriesTitle: '测试剧集',
          episodeTitle: '201',
          detailUrl: detailUrl,
          videoUrl: 'https://example.com/play/1.m3u8',
          progress: 500,
          duration: 1200,
        );

        p = await db.getPlaybackProgress(
          'https://example.com/play/1.m3u8',
          detailUrl: detailUrl,
          episodeTitle: '201',
        );
        expect(p, 500, reason: '正常向前播放应成功更新到 500 秒');

        // 5. 用户显式重置 (如播放完毕从头重看)
        await db.recordHistory(
          ruleTitle: rule,
          seriesTitle: '测试剧集',
          episodeTitle: '201',
          detailUrl: detailUrl,
          videoUrl: 'https://example.com/play/1.m3u8',
          progress: 0,
          duration: 1200,
          allowResetProgress: true,
        );

        p = await db.getPlaybackProgress(
          'https://example.com/play/1.m3u8',
          detailUrl: detailUrl,
          episodeTitle: '201',
        );
        expect(p, null, reason: '显式重置后进度为 0 (<= 3 返回 null)');
      } finally {
        db.setDatabaseForTesting(null);
        await rawDb.close();
      }
    });
  });
}
