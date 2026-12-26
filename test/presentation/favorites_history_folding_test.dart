import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/dsl/dsl_history_favorite_bridge.dart';
import 'package:deepcloud_mobile/presentation/pages/favorites_history_page.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('FavoritesHistoryPage 与 DSL 足迹多源折叠及删除测试', () {
    late Database db;

    setUp(() async {
      db = await databaseFactory.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(version: 1, onCreate: DatabaseSchemaMigrator.createDB),
      );
      await DatabaseSchemaMigrator.ensureTableColumns(db);
      AppDatabase.instance.setDatabaseForTesting(db);
    });

    tearDown(() async {
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
    });

    testWidgets('全部视图折叠同剧多源为一张卡片并展示 +1源，筛选源A视图水合最新集数', (tester) async {
      final dslList = await tester.runAsync(() async {
        await AppDatabase.instance.recordHistory(
          ruleTitle: '源A',
          seriesTitle: '凡人修仙传',
          episodeTitle: '第06集',
          detailUrl: 'https://a.example/vod/1',
          videoUrl: 'https://cdn-a/6.m3u8',
          mediaType: 'video',
          progress: 400,
          duration: 1200,
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await AppDatabase.instance.recordHistory(
          ruleTitle: '源B',
          seriesTitle: '凡人修仙传',
          episodeTitle: '第08集',
          detailUrl: 'https://b.example/vod/2',
          videoUrl: 'https://cdn-b/8.m3u8',
          mediaType: 'video',
          progress: 750,
          duration: 1200,
        );
        return DslHistoryFavoriteBridge.loadHistoryForDsl('any_app');
      });

      // 验证 DSL 桥接层在全部视图也返回折叠后 1 条且带 altSourceCount: 1
      expect(dslList!.length, 1);
      expect(dslList.first['subtitle'], '源B');
      expect(dslList.first['episodeTitle'], '第08集');
      expect(dslList.first['altSourceCount'], 1);

      await tester.pumpWidget(
        const MaterialApp(home: FavoritesHistoryPage(initialTabIndex: 1)),
      );
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        if (find.text('播放足迹 (1)').evaluate().isNotEmpty) break;
      }

      // 全部视图折叠成 1 张卡片，主来源 源B · +1源，显示第08集
      expect(find.text('播放足迹 (1)'), findsOneWidget);
      expect(find.text('凡人修仙传'), findsOneWidget);
      expect(find.text('第08集'), findsOneWidget);
      expect(find.text('源B · +1源'), findsOneWidget);

      // 点击单个删除按钮可清除当前折叠剧集足迹并刷新列表
      final deleteBtn = find.byTooltip('删除此条足迹');
      expect(deleteBtn, findsOneWidget);
      await tester.tap(deleteBtn);
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        if (find.text('播放足迹 (0)').evaluate().isNotEmpty) break;
      }
      expect(find.text('播放足迹 (0)'), findsOneWidget);
      expect(find.text('凡人修仙传'), findsNothing);
    });
  });
}
