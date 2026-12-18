import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/history/history_dedupe_maintenance.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('同剧跨批次归并并回填缺失元数据，独立音乐曲目保持分开', () async {
    final db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
          version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    try {
      for (var i = 1; i <= 250; i++) {
        await db.insert('hk_history', {
          'rule_title': i == 250 ? '未知规则' : '影视源',
          'series_title': i == 250 ? '庆余年' : '庆余年 - 第$i集',
          'episode_title': '第$i集',
          'detail_url': i == 1 ? 'https://example.test/detail' : '',
          'video_url': 'https://example.test/$i.m3u8',
          'pic_url': i == 1 ? 'https://example.test/cover.jpg' : '',
          'media_type': i == 1 ? 'video' : '',
          'extra_json': i == 1 ? '{"episodes":["old"]}' : '',
          'progress': i,
          'duration': 1000,
          'update_time': i,
        });
      }
      for (final track in ['晴天', '七里香']) {
        await db.insert('hk_history', {
          'rule_title': '音乐库',
          'series_title': '周杰伦',
          'episode_title': track,
          'detail_url': 'hiker://empty',
          'video_url': 'https://example.test/$track.mp3',
          'media_type': 'audio',
          'update_time': 300,
        });
      }

      var databaseWindows = 0;
      Future<T> runWithDb<T>(Future<T> Function(Database db) action) async {
        databaseWindows++;
        return action(db);
      }

      final maintenance = HistoryDedupeMaintenance(runWithDb);
      final rows = await maintenance.load(limit: 10);

      expect(databaseWindows, greaterThan(4), reason: '分页扫描和分批补全/清理应分别释放数据库窗口');
      expect(
          rows.where((row) =>
              row['series_title']?.toString().contains('庆余年') ?? false),
          hasLength(1));
      final series = rows.firstWhere((row) => row['episode_title'] == '第250集');
      expect(series['rule_title'], '影视源');
      expect(series['pic_url'], 'https://example.test/cover.jpg');
      expect(series['detail_url'], 'https://example.test/detail');
      expect(series['media_type'], 'video');
      expect(series['extra_json'], contains('"episodes"'));
      expect(rows.where((row) => row['media_type'] == 'audio'), hasLength(2));
      expect((await db.query('hk_history')), hasLength(3));
    } finally {
      await db.close();
    }
  });

  test('历史归并期间更新的播放进度不会被旧快照删除', () async {
    final db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
          version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    try {
      await db.insert('hk_history', {
        'rule_title': '影视源',
        'series_title': '并发测试剧',
        'episode_title': '第1集',
        'progress': 100,
        'duration': 1000,
        'update_time': 10,
      });
      final latestId = await db.insert('hk_history', {
        'rule_title': '影视源',
        'series_title': '并发测试剧',
        'episode_title': '第2集',
        'progress': 200,
        'duration': 1000,
        'update_time': 20,
      });
      final olderId = (await db.rawQuery(
        'SELECT id FROM hk_history WHERE id != ?',
        [latestId],
      ))
          .single['id'] as int;
      var windows = 0;
      Future<T> runWithDb<T>(Future<T> Function(Database db) action) async {
        windows++;
        if (windows == 2) {
          await db.update(
            'hk_history',
            {'progress': 999, 'update_time': 1000},
            where: 'id = ?',
            whereArgs: [olderId],
          );
        }
        return action(db);
      }

      await HistoryDedupeMaintenance(runWithDb).load();

      final preserved =
          await db.query('hk_history', where: 'id = ?', whereArgs: [olderId]);
      expect(preserved, hasLength(1));
      expect(preserved.single['progress'], 999);
      expect(preserved.single['update_time'], 1000);
    } finally {
      await db.close();
    }
  });
}
