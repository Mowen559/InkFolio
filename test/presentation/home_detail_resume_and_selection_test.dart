import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/page_frame.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_types/action_button_group.dart';
import 'package:deepcloud_mobile/presentation/pages/home/home_detail_resume_helper.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Home 内嵌详情选集高亮与解耦自动起播测试', () {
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
      await AppSettings.instance.setAutoPlayOnDetailEnter(true);
      AppDatabase.instance.setDatabaseForTesting(null);
      await db.close();
    });

    test('ActionButtonGroup.isPlaybackMatch 兼容原始 URL、融合 JSON 与 episode_title 令牌', () {
      final ep2 = RuleItem(
        title: '第02集',
        url: 'https://cdn-b/2.m3u8',
        colType: ArticleColType.flexButton,
      );
      expect(ActionButtonGroup.isPlaybackMatch(ep2, 'https://cdn-b/2.m3u8'), isTrue);
      expect(
        ActionButtonGroup.isPlaybackMatch(
          ep2,
          jsonEncode({'urls': ['https://cdn-b/2.m3u8', 'https://bak/2.m3u8'], 'names': ['A', 'B']}),
        ),
        isTrue,
      );
      expect(ActionButtonGroup.isPlaybackMatch(ep2, 'episode_title:第2集'), isTrue);
      expect(ActionButtonGroup.isPlaybackMatch(ep2, 'episode_title:第03集'), isFalse);
    });

    test('canAutoPlayHomeDetail 在关闭多线聚合时仍遵循 autoPlayOnDetailEnter，且排除非视频规则', () async {
      final videoRule = HikerRule(id: 'v1', title: '单线影视', url: 'https://v1.example', type: 'video');
      final novelRule = HikerRule(id: 'n1', title: '小说站', url: 'https://n1.example', type: 'novel', group: '小说');
      await AppSettings.instance.setRuleAggregationOverride(videoRule.title, false);
      await AppSettings.instance.setAutoPlayOnDetailEnter(true);

      final items = [
        RuleItem(title: '第1集', url: 'https://v1.example/1.m3u8', colType: ArticleColType.flexButton),
        RuleItem(title: '第2集', url: 'https://v1.example/2.m3u8', colType: ArticleColType.flexButton),
      ];
      final frame = PageFrame(
        sessionId: 'home_s1',
        rule: videoRule,
        entry: 'detail',
        targetUrl: 'https://v1.example/vod/1',
        pageTitle: '仙逆',
        items: items,
      );

      expect(HomeDetailResumeHelper.canAutoPlayHomeDetail(frame, items, videoRule.title), isTrue);

      await AppSettings.instance.setAutoPlayOnDetailEnter(false);
      expect(HomeDetailResumeHelper.canAutoPlayHomeDetail(frame, items, videoRule.title), isFalse);

      await AppSettings.instance.setAutoPlayOnDetailEnter(true);
      final novelFrame = frame.copyWith(rule: novelRule);
      expect(HomeDetailResumeHelper.canAutoPlayHomeDetail(novelFrame, items, novelRule.title), isFalse);
    });

    testWidgets('resolveFrameResumeKey 命中跨源历史并驱动 ActionButtonGroup 胶囊高亮', (tester) async {
      final ruleB = HikerRule(id: 'rb', title: '源B', url: 'https://b.example', type: 'video');
      final itemsB = [
        RuleItem(title: '1', url: 'https://cdn-b/1.m3u8', colType: ArticleColType.flexButton),
        RuleItem(title: '2', url: 'https://cdn-b/2.m3u8', colType: ArticleColType.flexButton),
        RuleItem(title: '3', url: 'https://cdn-b/3.m3u8', colType: ArticleColType.flexButton),
      ];
      final frameB = PageFrame(
        sessionId: 'home_b1',
        rule: ruleB,
        entry: 'detail',
        targetUrl: 'https://b.example/vod/88',
        pageTitle: '仙逆',
        items: itemsB,
      );

      final resumeKey = await tester.runAsync(() async {
        await AppDatabase.instance.recordHistory(
          ruleTitle: '源A',
          seriesTitle: '仙逆',
          episodeTitle: '第03集',
          detailUrl: 'https://a.example/vod/1',
          videoUrl: 'https://cdn-a/3.m3u8',
          mediaType: 'video',
          progress: 310,
          duration: 1200,
        );
        return HomeDetailResumeHelper.resolveFrameResumeKey(frameB, itemsB);
      });
      expect(resumeKey, 'https://cdn-b/3.m3u8');

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ActionButtonGroup.buildFlexButtonGroup(
                ctx,
                itemsB,
                (_) {},
                activePlaybackUrl: resumeKey,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final text1 = tester.widget<Text>(find.text('1'));
      final text3 = tester.widget<Text>(find.text('3'));
      expect(text3.style?.fontWeight, FontWeight.bold);
      expect(text1.style?.fontWeight, FontWeight.w500);
    });
  });
}
