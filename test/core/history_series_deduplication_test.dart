import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/database/favorite_history_dao.dart';
import 'package:deepcloud_mobile/core/history/history_dedupe_helper.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('HistoryDedupeHelper & FavoriteHistoryDao 同剧集去重回归测试', () {
    Future<Database> openInMemory() async {
      final db = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
      );
      await DatabaseSchemaMigrator.ensureTableColumns(db);
      return db;
    }

    test('1. 无 detailUrl 或不同分集/后缀 URL 连续看第1~3集仅保留一条最新剧集记录', () async {
      final db = await openInMemory();
      try {
        final dao = FavoriteHistoryDao(() async => db);

        // 第1集：带封面与 #immersiveTheme# 详情页
        await dao.recordHistory(
          ruleTitle: 'XX影视',
          seriesTitle: '小城良方',
          episodeTitle: '第1集',
          detailUrl: 'https://v.example.com/detail/100#immersiveTheme#@rule=XX影视',
          videoUrl: 'https://cdn.example.com/1.m3u8',
          picUrl: 'https://img.example.com/cover.jpg',
          mediaType: 'video',
          extraJson: '{"episodes":[{"title":"第1集"},{"title":"第2集"}]}',
          progress: 120,
          duration: 2400,
        );
        await Future<void>.delayed(const Duration(milliseconds: 5));

        // 第2集：detailUrl 变成单集播放链接，且未传 picUrl 与 extraJson
        await dao.recordHistory(
          ruleTitle: 'XX影视',
          seriesTitle: '小城良方',
          episodeTitle: '第2集',
          detailUrl: 'https://v.example.com/play/100-2',
          videoUrl: 'https://cdn.example.com/2.m3u8',
          mediaType: 'video',
          progress: 340,
          duration: 2400,
        );
        await Future<void>.delayed(const Duration(milliseconds: 5));

        // 第3集：空 detailUrl + 混合旧格式标题 + 占位规则名
        await dao.recordHistory(
          ruleTitle: '未知规则',
          seriesTitle: '小城良方 - 第3集',
          episodeTitle: '',
          detailUrl: 'hiker://empty',
          videoUrl: 'https://cdn.example.com/3.m3u8',
          mediaType: 'video',
          progress: 600,
          duration: 2400,
        );

        final rows = await dao.getHistoryList(limit: 20);
        expect(rows.length, equals(1), reason: '同一部剧多集切换与多入口写入绝不应反复产生多条历史记录');
        expect(rows.first['rule_title'], equals('XX影视'));
        expect(rows.first['series_title'], equals('小城良方'));
        expect(rows.first['episode_title'], equals('第3集'));
        expect(rows.first['pic_url'], equals('https://img.example.com/cover.jpg'));
        expect(rows.first['detail_url'], equals('https://v.example.com/play/100-2'));
        expect(rows.first['extra_json'], contains('"episodes"'));
      } finally {
        await db.close();
      }
    });

    test('2. 并发同时写入同一剧集时事务原子去重且保护同集续播进度', () async {
      final db = await openInMemory();
      try {
        final dao = FavoriteHistoryDao(() async => db);

        await Future.wait([
          dao.recordHistory(
            ruleTitle: '测试规则',
            seriesTitle: '庆余年',
            episodeTitle: '第05集',
            detailUrl: 'https://v.example.com/qy/5',
            videoUrl: 'https://cdn.example.com/5.mp4',
            mediaType: 'video',
            progress: 800,
            duration: 2500,
          ),
          dao.recordHistory(
            ruleTitle: '测试规则',
            seriesTitle: '庆余年 - 第05集',
            episodeTitle: '第05集',
            detailUrl: 'https://v.example.com/qy/detail',
            videoUrl: 'https://cdn.example.com/5.mp4',
            mediaType: 'video',
            progress: 2,
            duration: 0,
          ),
        ]);

        final rows = await dao.getHistoryList(limit: 20);
        expect(rows.length, equals(1));
        expect(rows.first['progress'], equals(800));
        expect(rows.first['duration'], equals(2500));
      } finally {
        await db.close();
      }
    });

    test('3. 存量历史表内已有的同剧重复旧记录，调用 getHistoryList 时自动折叠并清理', () async {
      final db = await openInMemory();
      try {
        final dao = FavoriteHistoryDao(() async => db);
        final now = DateTime.now().millisecondsSinceEpoch;

        await db.insert('hk_history', {
          'rule_title': '影库A',
          'series_title': '凡人修仙传',
          'episode_title': '第10集',
          'detail_url': 'https://a.test/detail/1',
          'video_url': 'https://cdn/10.m3u8',
          'pic_url': 'https://img/fr.jpg',
          'media_type': 'video',
          'progress': 500,
          'duration': 1200,
          'update_time': now - 30000,
        });
        await db.insert('hk_history', {
          'rule_title': '影库A',
          'series_title': '凡人修仙传 - 第11集',
          'episode_title': '第11集',
          'detail_url': 'https://a.test/play/1-11',
          'video_url': 'https://cdn/11.m3u8',
          'pic_url': '',
          'media_type': 'video',
          'progress': 200,
          'duration': 1200,
          'update_time': now - 10000,
        });
        await db.insert('hk_history', {
          'rule_title': '未知规则',
          'series_title': '凡人修仙传',
          'episode_title': '第12集',
          'detail_url': '',
          'video_url': 'https://cdn/12.m3u8',
          'pic_url': '',
          'media_type': 'video',
          'progress': 300,
          'duration': 1200,
          'update_time': now,
        });

        final list = await dao.getHistoryList(limit: 20);
        expect(list.length, equals(1));
        expect(list.first['rule_title'], equals('影库A'));
        expect(list.first['episode_title'], equals('第12集'));
        expect(list.first['pic_url'], equals('https://img/fr.jpg'));
        expect(list.first['detail_url'], equals('https://a.test/play/1-11'));

        final rawCount = (await db.query('hk_history')).length;
        expect(rawCount, equals(1));
      } finally {
        await db.close();
      }
    });

    test('4. 同歌手不同单曲音乐保持独立不互相覆盖，有声书同书不同章节合并为一条', () async {
      final db = await openInMemory();
      try {
        final dao = FavoriteHistoryDao(() async => db);

        await dao.recordHistory(
          ruleTitle: '音乐库',
          seriesTitle: '周杰伦',
          episodeTitle: '晴天',
          detailUrl: 'hiker://empty',
          videoUrl: 'https://cdn/qt.mp3',
          mediaType: 'audio',
          progress: 60,
          duration: 260,
        );
        await dao.recordHistory(
          ruleTitle: '音乐库',
          seriesTitle: '周杰伦',
          episodeTitle: '七里香',
          detailUrl: 'hiker://empty',
          videoUrl: 'https://cdn/qlx.mp3',
          mediaType: 'audio',
          progress: 90,
          duration: 280,
        );

        await dao.recordHistory(
          ruleTitle: '听书库',
          seriesTitle: '雪中悍刀行',
          episodeTitle: '第1回',
          detailUrl: 'https://book.test/1',
          videoUrl: 'https://cdn/b1.m4a',
          mediaType: 'audiobook',
          progress: 100,
          duration: 900,
        );
        await dao.recordHistory(
          ruleTitle: '听书库',
          seriesTitle: '雪中悍刀行',
          episodeTitle: '第2回',
          detailUrl: 'https://book.test/2',
          videoUrl: 'https://cdn/b2.m4a',
          mediaType: 'audiobook',
          progress: 120,
          duration: 900,
        );

        final list = await dao.getHistoryList(limit: 20);
        expect(list.length, equals(3), reason: '两首独立音乐保留2条 + 一本有声书合并为1条 = 共3条');
        expect(HistoryDedupeHelper.canonicalUrl('https://v.test/1#immersiveTheme#@rule=R'), equals('https://v.test/1'));
      } finally {
        await db.close();
      }
    });
  });
}
