import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/database/favorite_history_dao.dart';
import 'package:deepcloud_mobile/core/history/history_cross_source_service.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  Future<Database> openInMemory() async {
    final db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
    );
    await DatabaseSchemaMigrator.ensureTableColumns(db);
    return db;
  }

  group('HistoryCrossSourceService 跨源/跨线路进度互通与折叠回溯测试', () {
    test('同源不同线路与跨源同名剧集共享进度，且保留 hk_history 各源行', () async {
      final db = await openInMemory();
      try {
        final dao = FavoriteHistoryDao(() async => db);

        // 1. 源A 观看第6集至 620 秒
        await dao.recordHistory(
          ruleTitle: '源A',
          seriesTitle: '凡人修仙传',
          episodeTitle: '第06集',
          detailUrl: 'https://a.example/detail/1',
          videoUrl: 'https://cdn-a/6.m3u8',
          mediaType: 'video',
          progress: 620,
          duration: 1500,
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));

        // 2. 源B 观看第8集至 915 秒
        await dao.recordHistory(
          ruleTitle: '源B',
          seriesTitle: '凡人修仙传',
          episodeTitle: '08',
          detailUrl: 'https://b.example/vod/99',
          videoUrl: 'https://cdn-b/8.m3u8',
          mediaType: 'video',
          progress: 915,
          duration: 1500,
        );

        // hk_history 主表仍保留源A与源B各一条
        final rawRows = await dao.getHistoryList(limit: 20);
        expect(rawRows.length, 2);

        // 在源A详情页查询历史，应命中全网最新第8集 915 秒
        final resumeA = await dao.getDetailHistory(
          '源A',
          'https://a.example/detail/1',
          seriesTitle: '凡人修仙传',
        );
        expect(resumeA, isNotNull);
        expect(resumeA!['episode_title'], '08');
        expect(resumeA['progress'], 915);

        // 在源B查第6集断点（不同集名格式 '6' vs '第06集'）应命中 620 秒
        final ep6Pos = await dao.getPlaybackProgress(
          'https://cdn-b/6.m3u8',
          detailUrl: 'https://b.example/vod/99',
          episodeTitle: '6',
          seriesTitle: '凡人修仙传',
        );
        expect(ep6Pos, 620);

        // 全部视图折叠成1张卡片，绑定最新观看源 源B 且记录 +1源
        final latestMap = await dao.loadLatestBySeries(rawRows);
        final folded = HistoryCrossSourceService.foldAllHistoryRows(rawRows, latestMap);
        expect(folded.length, 1);
        expect(folded.first['rule_title'], '源B');
        expect(folded.first['__altSourceCount'], 1);

        // 来源筛选视图水合源A卡片为最新第8集 915 秒
        final onlyA = rawRows.where((r) => r['rule_title'] == '源A').toList();
        final hydratedA = HistoryCrossSourceService.hydrateFilteredRows(onlyA, latestMap);
        expect(hydratedA.first['episode_title'], '08');
        expect(hydratedA.first['progress'], 915);

        // 删除折叠卡片，清理全部源行与缓存
        await dao.removeHistoryEntry(seriesKey: folded.first['__seriesKey']?.toString());
        final afterDelete = await dao.getHistoryList(limit: 20);
        expect(afterDelete, isEmpty);
        final ep6After = await dao.getPlaybackProgress(
          '',
          detailUrl: 'https://b.example/vod/99',
          episodeTitle: '6',
          seriesTitle: '凡人修仙传',
        );
        expect(ep6After, isNull);
      } finally {
        await db.close();
      }
    });

    test('泛化剧名与独立音频严禁跨源共享进度', () async {
      final db = await openInMemory();
      try {
        final dao = FavoriteHistoryDao(() async => db);

        await dao.recordHistory(
          ruleTitle: '源A',
          seriesTitle: '未知影片',
          episodeTitle: '第1集',
          detailUrl: 'https://a.example/x',
          videoUrl: 'https://cdn-a/1.m3u8',
          mediaType: 'video',
          progress: 400,
          duration: 1200,
        );
        await dao.recordHistory(
          ruleTitle: '源A',
          seriesTitle: '周杰伦',
          episodeTitle: '晴天',
          detailUrl: 'hiker://empty',
          videoUrl: 'https://cdn-a/song.mp3',
          mediaType: 'audio',
          progress: 120,
          duration: 260,
        );

        final resumeGeneric = await dao.getDetailHistory(
          '源B',
          'https://b.example/y',
          seriesTitle: '未知影片',
        );
        expect(resumeGeneric, isNull);

        final audioCross = await dao.getPlaybackProgress(
          'https://other/song.mp3',
          detailUrl: 'https://b.example/album',
          episodeTitle: '晴天',
          seriesTitle: '周杰伦',
        );
        expect(audioCross, isNull);
      } finally {
        await db.close();
      }
    });
  });
}
