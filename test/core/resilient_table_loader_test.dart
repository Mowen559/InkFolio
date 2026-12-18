import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/database/resilient_table_loader.dart';
import 'package:deepcloud_mobile/core/database/sqlite_batch_query_helper.dart';
import 'package:deepcloud_mobile/core/history/history_dedupe_helper.dart';
import 'package:deepcloud_mobile/core/history/recent_rules_store.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/pages/favorites_history_page.dart';

class _SimulatingCursorWindowDb implements DatabaseExecutor {
  final Database _inner;
  final Set<int> corruptHistoryIds;
  final Set<String> corruptStorageKeys;
  final bool failBoundedBatch;

  _SimulatingCursorWindowDb(
    this._inner, {
    this.corruptHistoryIds = const {},
    this.corruptStorageKeys = const {},
    this.failBoundedBatch = false,
  });

  StateError _cursorWindowErr(String msg) =>
      StateError('DatabaseException(Row too big to fit into CursorWindow $msg)');

  @override
  Database get database => _inner;

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) {
    if (table == 'hk_history' &&
        (columns == null || !columns.contains('id') || columns.length > 1)) {
      throw _cursorWindowErr('requiredPos=109, totalRows=110; query: SELECT * FROM hk_history');
    }
    if (table == 'hk_storage' &&
        (columns == null || !columns.contains('storage_key') || columns.length > 1) &&
        (where == null || !where.contains('storage_key = ?'))) {
      throw _cursorWindowErr('requiredPos=1122, totalRows=1123; query: SELECT * FROM hk_storage');
    }
    if (table == 'hk_storage' &&
        where == 'storage_key = ?' &&
        whereArgs != null &&
        whereArgs.isNotEmpty &&
        corruptStorageKeys.contains(whereArgs.first?.toString())) {
      throw _cursorWindowErr('single key too big: ${whereArgs.first}');
    }
    return _inner.query(
      table,
      distinct: distinct,
      columns: columns,
      where: where,
      whereArgs: whereArgs,
      groupBy: groupBy,
      having: having,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
    );
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql, [List<Object?>? arguments]) {
    if (failBoundedBatch &&
        sql.contains('FROM hk_history') &&
        !sql.contains('WHERE id = ?')) {
      throw _cursorWindowErr('bounded batch overflow');
    }
    if (sql.contains('FROM hk_history WHERE id = ?') &&
        arguments != null &&
        arguments.isNotEmpty &&
        corruptHistoryIds.contains(arguments.first)) {
      throw _cursorWindowErr('corrupt row id=${arguments.first}');
    }
    return _inner.rawQuery(sql, arguments);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<Database> _openTempDb(String prefix) async {
  final dir = await Directory.systemTemp.createTemp(prefix);
  final db = await databaseFactoryFfi.openDatabase(
    p.join(dir.path, 'test.db'),
    options: OpenDatabaseOptions(
      version: 9,
      singleInstance: false,
      onCreate: DatabaseSchemaMigrator.createDB,
      onOpen: DatabaseSchemaMigrator.onOpen,
    ),
  );
  return db;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('ResilientTableLoader & 最近浏览容错测试', () {
    test('clampHistoryExtraJson 对超限大快照自动瘦身以防写爆 CursorWindow', () {
      final small = jsonEncode({
        'mediaType': 'video',
        'episodeIndex': 2,
        'sourceUrl': 'https://example.com/detail/1',
      });
      expect(ResilientTableLoader.clampHistoryExtraJson(small), small);

      final huge = jsonEncode({
        'mediaType': 'video',
        'episodeIndex': 5,
        'sourceUrl': 'https://example.com/detail/2',
        'episodes': List.generate(400, (i) => {'title': 'E$i', 'url': 'x' * 900}),
      });
      expect(utf8.encode(huge).length, greaterThan(ResilientTableLoader.maxHistoryExtraJsonBytes));

      final clamped = ResilientTableLoader.clampHistoryExtraJson(huge);
      expect(utf8.encode(clamped).length, lessThanOrEqualTo(ResilientTableLoader.maxHistoryExtraJsonBytes));
      final parsed = jsonDecode(clamped) as Map<String, dynamic>;
      expect(parsed['mediaType'], 'video');
      expect(parsed['episodeIndex'], 5);
      expect(parsed['sourceUrl'], 'https://example.com/detail/2');
      expect(parsed.containsKey('episodes'), isFalse);
    });

    test('hk_history 命中 CursorWindow 时降级为安全投影并裁剪超大字段，单行仍损坏可逐行跳过', () async {
      final db = await _openTempDb('resilient_hist_');
      addTearDown(() async => db.close());

      await db.insert('hk_history', {
        'rule_title': '影院A',
        'series_title': '正常剧集',
        'episode_title': '第1集',
        'detail_url': 'https://a.example/1',
        'video_url': 'https://a.example/1.mp4',
        'extra_json': '{"mediaType":"video"}',
        'progress': 120,
        'duration': 600,
        'update_time': 2000,
      });
      await db.insert('hk_history', {
        'rule_title': '影院B',
        'series_title': '超大足迹',
        'episode_title': '第2集',
        'detail_url': 'https://b.example/2',
        'video_url': 'https://b.example/2.mp4',
        'extra_json': 'x' * 300000,
        'progress': 60,
        'duration': 500,
        'update_time': 1500,
      });

      final wrappedBatch = _SimulatingCursorWindowDb(db);
      final batchRows = await ResilientTableLoader.queryHistorySafe(wrappedBatch, orderBy: 'update_time DESC');
      expect(batchRows.length, 2);
      expect(batchRows[0]['series_title'], '正常剧集');
      expect(batchRows[0]['extra_json'], '{"mediaType":"video"}');
      expect(batchRows[1]['series_title'], '超大足迹');
      expect(batchRows[1]['extra_json'], '');

      // 即使安全投影批查仍超限，也会按 id 逐行恢复并跳过损坏行（id=2）
      final wrappedRow = _SimulatingCursorWindowDb(
        db,
        failBoundedBatch: true,
        corruptHistoryIds: {2},
      );
      final rowRows = await ResilientTableLoader.queryHistorySafe(wrappedRow, orderBy: 'update_time DESC');
      expect(rowRows.length, 1);
      expect(rowRows.single['series_title'], '正常剧集');
    });

    test('hk_storage 命中 CursorWindow 时逐键隔离跳过单条超大键', () async {
      final db = await _openTempDb('resilient_storage_');
      addTearDown(() async => db.close());

      await db.insert('hk_storage', {'storage_key': 'normal_k', 'storage_value': 'ok', 'update_time': 10});
      await db.insert('hk_storage', {'storage_key': 'huge_k', 'storage_value': 'big', 'update_time': 20});

      final wrapped = _SimulatingCursorWindowDb(db, corruptStorageKeys: {'huge_k'});
      final rows = await ResilientTableLoader.queryStorageSafe(wrapped);
      expect(rows.map((r) => r['storage_key']).toList(), ['normal_k']);
    });

    test('recordHistory 写入超限 extraJson 会被安全压缩，避免写入损坏行', () async {
      final db = await _openTempDb('resilient_record_');
      DatabaseSchemaMigrator.cachedRuleColumns = null;
      AppDatabase.instance.setDatabaseForTesting(db);
      addTearDown(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });

      final hugeExtra = jsonEncode({
        'mediaType': 'video',
        'episodeIndex': 3,
        'episodes': List.generate(400, (i) => {'title': 'Ep$i', 'url': 'u' * 900}),
      });
      await AppDatabase.instance.recordHistory(
        ruleTitle: '测试规则',
        seriesTitle: '凡人修仙传',
        episodeTitle: '第03集',
        detailUrl: 'https://v.example/1',
        videoUrl: 'https://v.example/1.m3u8',
        extraJson: hugeExtra,
        progress: 45,
        duration: 1200,
      );

      final rows = await HistoryDedupeHelper.pruneDuplicateSeriesRows(db, limit: 10);
      expect(rows.length, 1);
      final savedExtra = rows.single['extra_json']?.toString() ?? '';
      expect(utf8.encode(savedExtra).length, lessThanOrEqualTo(ResilientTableLoader.maxHistoryExtraJsonBytes));
      expect(jsonDecode(savedExtra)['episodeIndex'], 3);
    });

    testWidgets('FavoritesHistoryPage 任一数据源异常时互不连坐，最近小程序与收藏正常渲染', (tester) async {
      final db = (await tester.runAsync(() => _openTempDb('isolated_page_')))!;
      DatabaseSchemaMigrator.cachedRuleColumns = null;
      AppDatabase.instance.setDatabaseForTesting(db);
      addTearDown(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
      });

      final rule = HikerRule(id: 'rule_ok', title: '测试影视', group: '影视', url: 'hiker://empty');
      await tester.runAsync(() async {
        await AppDatabase.instance.insertOrUpdateRule(rule);
        await RecentRulesStore.instance.clearAll();
        await RecentRulesStore.instance.recordVisit(rule, visitedAtMs: 5000);
        await AppDatabase.instance.addFavorite(
          id: 'fav_1',
          ruleTitle: '测试影视',
          title: '收藏剧集',
          detailUrl: 'https://v.example/fav',
        );
        // 故意删除 hk_history 模拟历史查询异常，验证最近小程序与我的收藏仍正常展示
        await db.execute('DROP TABLE hk_history');
      });

      await tester.pumpWidget(const MaterialApp(home: FavoritesHistoryPage()));
      for (int i = 0; i < 20 && find.text('最近小程序 (1)').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }

      expect(find.text('最近小程序 (1)'), findsOneWidget);
      expect(find.text('播放足迹 (0)'), findsOneWidget);
      expect(find.text('我的收藏 (1)'), findsOneWidget);
      expect(find.text('测试影视'), findsOneWidget);

      await tester.tap(find.text('播放足迹 (0)'));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      expect(find.text('播放足迹加载失败'), findsOneWidget);
      expect(find.text('暂无播放足迹'), findsNothing);
      await tester.tap(find.text('我的收藏 (1)'));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      expect(find.text('收藏剧集'), findsOneWidget);
    });

    test('5. 字节预算分批查询在多行累加超预算时拆分 MethodChannel 批次并保持排序完整性', () async {
      final db = await _openTempDb('batched_budget_');
      addTearDown(() async => db.close());

      // 纯内存预算切片单测
      final batches = SqliteBatchQueryHelper.partitionKeysByBudget(
        [
          (key: 'a', bytes: 500 * 1024),
          (key: 'b', bytes: 500 * 1024),
          (key: 'c', bytes: 500 * 1024),
        ],
        maxBatchBytes: 900 * 1024,
      );
      expect(batches.length, 3);
      expect(batches.expand((b) => b).toList(), ['a', 'b', 'c']);

      for (var i = 1; i <= 5; i++) {
        await db.insert('hk_history', {
          'rule_title': '测试规则',
          'series_title': '剧集_$i',
          'detail_url': 'https://v.example/$i',
          'extra_json': jsonEncode({'idx': i, 'pad': 'X' * 600}),
          'progress': i * 10,
          'duration': 1000,
          'update_time': i * 100,
        });
        await db.insert('hk_storage', {
          'storage_key': 'k_$i',
          'storage_value': 'V' * 600,
          'update_time': i * 100,
        });
      }

      final recorder = _RecordingExecutor(db);
      final hist = await ResilientTableLoader.queryHistorySafe(
        recorder,
        orderBy: 'update_time DESC',
        maxBatchBytes: 1700,
      );
      expect(hist.length, 5);
      expect(hist.map((r) => r['series_title']).toList(), ['剧集_5', '剧集_4', '剧集_3', '剧集_2', '剧集_1']);
      final histBatchQueries = recorder.queries.where((q) => q.startsWith('query:hk_history:id IN')).length;
      expect(histBatchQueries, greaterThan(1));

      recorder.queries.clear();
      final storage = await ResilientTableLoader.queryStorageSafe(
        recorder,
        maxBatchBytes: 1700,
      );
      expect(storage.length, 5);
      final storageBatchQueries =
          recorder.queries.where((q) => q.startsWith('query:hk_storage:storage_key IN')).length;
      expect(storageBatchQueries, greaterThan(1));

      // pruneDuplicateSeriesRows 只回补最终保留行（limit=2）的 extra_json
      final pruned = await HistoryDedupeHelper.pruneDuplicateSeriesRows(db, limit: 2);
      expect(pruned.length, 2);
      expect(pruned.map((r) => r['series_title']).toList(), ['剧集_5', '剧集_4']);
      expect(jsonDecode(pruned.first['extra_json'] as String)['idx'], 5);
    });
  });
}

class _RecordingExecutor implements DatabaseExecutor {
  final DatabaseExecutor inner;
  final List<String> queries = [];

  _RecordingExecutor(this.inner);

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    bool? distinct,
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
    String? groupBy,
    String? having,
    String? orderBy,
    int? limit,
    int? offset,
  }) {
    queries.add('query:$table:${where ?? ''}:${columns?.join(',') ?? '*'}');
    return inner.query(
      table,
      distinct: distinct,
      columns: columns,
      where: where,
      whereArgs: whereArgs,
      groupBy: groupBy,
      having: having,
      orderBy: orderBy,
      limit: limit,
      offset: offset,
    );
  }

  @override
  Future<List<Map<String, Object?>>> rawQuery(String sql, [List<Object?>? arguments]) {
    queries.add('raw:$sql');
    return inner.rawQuery(sql, arguments);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
