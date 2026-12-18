import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/foundation.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/database/history_page.dart';
import 'package:deepcloud_mobile/core/database/history_page_loader.dart';
import 'package:deepcloud_mobile/core/database/resilient_table_loader.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('20K 历史记录按稳定游标有界读取，排序索引消除全局临时排序', () async {
    final db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
          version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    try {
      await db.execute('DROP INDEX IF EXISTS idx_hk_history_update_id');
      final batch = db.batch();
      for (var i = 0; i < 20000; i++) {
        batch.insert('hk_history', {
          'rule_title': 'source_${i % 40}',
          'series_title': 'series_$i',
          'episode_title': 'episode_$i',
          'detail_url': 'https://example.test/$i',
          'progress': i,
          'duration': 100,
          'update_time': i % 997 == 0 ? null : i ~/ 7,
        });
      }
      await batch.commit(noResult: true);
      await DatabaseSchemaMigrator.ensureIndexes(db);

      final plan = await db.rawQuery(
        'EXPLAIN QUERY PLAN SELECT id, update_time FROM hk_history '
        'ORDER BY update_time DESC, id DESC LIMIT 51',
      );
      final details = plan.map((row) => row['detail'].toString()).join(' ');
      expect(details, contains('idx_hk_history_update_id'));
      expect(details, isNot(contains('USE TEMP B-TREE')));
      final cursorPlan = await db.rawQuery(
        'EXPLAIN QUERY PLAN SELECT id, update_time FROM hk_history '
        'WHERE update_time IS NOT NULL AND '
        '(update_time < ? OR (update_time = ? AND id < ?)) '
        'ORDER BY update_time DESC, id DESC LIMIT 51',
        [1000, 1000, 1000],
      );
      final cursorDetails =
          cursorPlan.map((row) => row['detail'].toString()).join(' ');
      expect(cursorDetails, contains('idx_hk_history_update_id'));
      expect(cursorDetails, isNot(contains('USE TEMP B-TREE')));

      final fullScanWatch = Stopwatch()..start();
      final fullMetadata = await ResilientTableLoader.queryHistorySafe(
        db,
        columns: const [
          'id',
          'rule_title',
          'series_title',
          'episode_title',
          'detail_url',
          'video_url',
          'pic_url',
          'media_type',
          'source_url',
          'progress',
          'duration',
          'update_time',
        ],
        orderBy: 'update_time DESC, id DESC',
      );
      fullScanWatch.stop();
      final firstPageWatch = Stopwatch()..start();
      final firstPage = await HistoryPageLoader.load(db, limit: 53);
      firstPageWatch.stop();
      debugPrint(
        '[PERF] history rows=${fullMetadata.length} '
        'metadata_scan_ms=${fullScanWatch.elapsedMilliseconds} '
        'first_page_rows=${firstPage.items.length} '
        'first_page_ms=${firstPageWatch.elapsedMilliseconds} '
        'index=idx_hk_history_update_id',
      );

      final ids = <int>[];
      final rows = <Map<String, dynamic>>[...firstPage.items];
      ids.addAll(firstPage.items.map((row) => (row['id'] as num).toInt()));
      HistoryCursor? cursor = firstPage.nextCursor;
      var hasMore = firstPage.hasMore;
      while (hasMore) {
        final page =
            await HistoryPageLoader.load(db, limit: 53, before: cursor);
        expect(page.items.length, lessThanOrEqualTo(53));
        rows.addAll(page.items);
        ids.addAll(page.items.map((row) => (row['id'] as num).toInt()));
        cursor = page.nextCursor;
        hasMore = page.hasMore;
      }
      expect(rows, hasLength(20000));
      expect(ids.toSet(), hasLength(20000));
      for (var i = 1; i < rows.length; i++) {
        final previous = rows[i - 1];
        final current = rows[i];
        final previousTime = (previous['update_time'] as num?)?.toInt();
        final currentTime = (current['update_time'] as num?)?.toInt();
        if (previousTime == currentTime) {
          expect((previous['id'] as num).toInt(),
              greaterThan((current['id'] as num).toInt()));
        } else if (previousTime != null && currentTime != null) {
          expect(previousTime, greaterThan(currentTime));
        } else {
          expect(previousTime, isNotNull,
              reason: 'NULL update_time 行稳定排在时间戳记录之后');
        }
      }
    } finally {
      await db.close();
    }
  });

  test('旧数据库补建索引后保留原历史记录', () async {
    final db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) async {
          await db.execute('''CREATE TABLE hk_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT, rule_title TEXT, series_title TEXT,
            episode_title TEXT, detail_url TEXT, video_url TEXT, pic_url TEXT,
            media_type TEXT, source_url TEXT, extra_json TEXT, progress INTEGER,
            duration INTEGER, update_time INTEGER)''');
          await db.insert('hk_history', {
            'rule_title': '旧来源',
            'series_title': '旧影片',
            'extra_json': '{"episode":3}',
            'progress': 123,
            'update_time': 456,
          });
        },
      ),
    );
    try {
      final before = (await db.query('hk_history')).single;
      await DatabaseSchemaMigrator.onOpen(db);
      final after = (await db.query('hk_history')).single;
      for (final entry in before.entries) {
        expect(after[entry.key], entry.value,
            reason: '旧记录字段 ${entry.key} 在升级后必须保留');
      }
      final index = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='index' AND name='idx_hk_history_update_id'",
      );
      expect(index, hasLength(1));
    } finally {
      await db.close();
    }
  });
}
