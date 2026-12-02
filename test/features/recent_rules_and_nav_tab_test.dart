import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/history/recent_rules_store.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/presentation/components/hiker_rule_avatar.dart';
import 'package:deepcloud_mobile/presentation/pages/favorites/recent_rules_tab_view.dart';
import 'package:deepcloud_mobile/presentation/pages/favorites_history_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('RecentRulesStore 最近访问小程序持久化测试', () {
    test('默认最多保留 30 个最近访问小程序，重复访问置顶去重且忽略子接口', () async {
      final memory = <String, String>{};
      final store = RecentRulesStore.withStorage(
        readVar: (k) async => memory[k],
        writeVar: (k, v) async => memory[k] = v,
      );

      expect(RecentRulesStore.defaultMaxEntries, 30);

      // 子接口与空规则不进入最近列表
      await store.recordVisit(
        HikerRule(id: 'sub_1', title: '子接口', url: 'hiker://empty', type: 'rule_interface'),
      );
      expect(await store.loadRecords(), isEmpty);

      // 连续访问 35 个小程序，按 LRU 仅保留最新 30 个（#6 ~ #35）
      final catalog = <HikerRule>[];
      for (int i = 1; i <= 35; i++) {
        final r = HikerRule(id: 'r_$i', title: '小程序$i', url: 'https://s$i.example.com');
        catalog.add(r);
        await store.recordVisit(r, visitedAtMs: 1000 + i);
      }

      var records = await store.loadRecords();
      expect(records.length, 30);
      expect(records.first.id, 'r_35');
      expect(records.last.id, 'r_6');

      // 重新访问已在队列中的小程序 #10，置顶且总数仍为 30
      await store.recordVisit(catalog[9], visitedAtMs: 2000);
      records = await store.loadRecords();
      expect(records.length, 30);
      expect(records.first.id, 'r_10');
      expect(records.where((e) => e.id == 'r_10').length, 1);

      // 从可用规则库解析（自动过滤已删除规则）
      final trimmedCatalog = catalog.where((r) => r.id != 'r_34').toList();
      final resolved = await store.resolveRecentRules(trimmedCatalog);
      expect(resolved.length, 29);
      expect(resolved.first.rule.id, 'r_10');
      expect(resolved.any((e) => e.rule.id == 'r_34'), isFalse);

      // 单条移除与清空
      await store.removeRule(catalog[9]);
      records = await store.loadRecords();
      expect(records.any((e) => e.id == 'r_10'), isFalse);

      await store.clearAll();
      expect(await store.loadRecords(), isEmpty);
    });
  });

  group('「最近」导航标签与最近小程序 UI 集成测试', () {
    testWidgets('RecentRulesTabView 渲染图标、相对时间、选中态与点击/删除回调', (tester) async {
      final now = DateTime.now().millisecondsSinceEpoch;
      final r1 = HikerRule(
        id: 'r1',
        title: '云盘君',
        group: '影视',
        url: 'https://pan.example.com',
        icon: 'hiker://images/ic_play',
      );
      final r2 = HikerRule(
        id: 'r2',
        title: '聚阅',
        author: 'author',
        url: 'https://juyue.example.com',
      );

      HikerRule? tapped;
      HikerRule? removed;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecentRulesTabView(
              entries: [
                (rule: r1, visitedAt: now - 10 * 1000),
                (rule: r2, visitedAt: now - 5 * 60 * 1000),
              ],
              currentRuleId: 'r1',
              onSelectRule: (r) => tapped = r,
              onRemoveRule: (r) => removed = r,
            ),
          ),
        ),
      );

      expect(find.byType(HikerRuleAvatar), findsNWidgets(2));
      expect(find.text('云盘君'), findsOneWidget);
      expect(find.text('聚阅'), findsOneWidget);
      expect(find.text('最近访问 2 款 · 默认保留最近 30 个'), findsOneWidget);

      await tester.tap(find.text('聚阅'));
      expect(tapped?.id, 'r2');

      await tester.tap(find.byIcon(Icons.close_rounded).first);
      expect(removed?.id, 'r1');
    });

    testWidgets('FavoritesHistoryPage 默认展示「最近小程序」页签（含足迹/收藏），点击直达切换回调', (tester) async {
      final tempDir = await tester.runAsync(() => Directory.systemTemp.createTemp('recent_rules_'));
      final db = (await tester.runAsync(() => databaseFactoryFfi.openDatabase(
            p.join(tempDir!.path, 'recent.db'),
            options: OpenDatabaseOptions(
              version: 9,
              singleInstance: false,
              onCreate: DatabaseSchemaMigrator.createDB,
              onOpen: DatabaseSchemaMigrator.onOpen,
            ),
          )))!;
      DatabaseSchemaMigrator.cachedRuleColumns = null;
      AppDatabase.instance.setDatabaseForTesting(db);
      addTearDown(() async {
        AppDatabase.instance.setDatabaseForTesting(null);
        await db.close();
        try {
          await tempDir!.delete(recursive: true);
        } catch (_) {}
      });

      final r1 = HikerRule(id: 'rule_a', title: '云盘君', group: '影视', url: 'hiker://empty');
      final r2 = HikerRule(id: 'rule_b', title: '聚阅', group: '影视', url: 'hiker://empty');
      await tester.runAsync(() async {
        await AppDatabase.instance.insertOrUpdateRulesBatch([r1, r2]);
        await RecentRulesStore.instance.clearAll();
        await RecentRulesStore.instance.recordVisit(r2, visitedAtMs: 1000);
        await RecentRulesStore.instance.recordVisit(r1, visitedAtMs: 2000);
      });

      HikerRule? selected;
      await tester.pumpWidget(
        MaterialApp(
          home: FavoritesHistoryPage(
            currentRuleId: 'rule_a',
            onSelectRule: (r) => selected = r,
          ),
        ),
      );
      for (int i = 0; i < 20 && find.text('最近小程序 (2)').evaluate().isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
      }

      expect(find.text('最近与收藏'), findsOneWidget);
      expect(find.text('最近小程序 (2)'), findsOneWidget);
      expect(find.text('播放足迹 (0)'), findsOneWidget);
      expect(find.text('我的收藏 (0)'), findsOneWidget);
      expect(find.text('云盘君'), findsOneWidget);
      expect(find.text('聚阅'), findsOneWidget);

      await tester.tap(find.text('聚阅'));
      expect(selected?.id, 'rule_b');
    });
  });
}
