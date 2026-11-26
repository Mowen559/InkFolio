import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:deepcloud_mobile/core/config/app_settings.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/player/racing_quality_policy.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_episode_grid.dart';
import 'package:deepcloud_mobile/presentation/pages/sync/aggregation_settings_section.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await AppDatabase.instance.clearVar(AppSettings.keyEnableMultiLineAggregation);
    await AppDatabase.instance.clearVar(AppSettings.keyRuleAggregationOverrides);
    await AppSettings.instance.init();
  });

  tearDown(() {
    AppSettings.debugVarWriterOverride = null;
    MultiLineRacingEngine.instance.debugResolveOverride = null;
    MultiLineRacingEngine.instance.debugHttpProbeOverride = null;
  });

  tearDownAll(() async {
    await AppSettings.instance.setEnableMultiLineAggregation(false);
    await AppSettings.instance.setAutoPlayOnDetailEnter(true);
    await AppSettings.instance.setRuleAggregationOverride('TestRuleA', null);
    await AppSettings.instance.setRuleAggregationOverride('TestRuleB', null);
  });

  group('Phase 1 & 2: Aggregation Settings, Toggle Pill, Quality Ranking & Line Racing', () {
    test('1.1a AppSettings defaults aggregation OFF and persists global + per-rule overrides', () async {
      expect(AppSettings.instance.enableMultiLineAggregation, isFalse);

      await AppSettings.instance.setEnableMultiLineAggregation(true);
      expect(AppSettings.instance.enableMultiLineAggregation, isTrue);

      await AppSettings.instance.setEnableMultiLineAggregation(false);
      await AppSettings.instance.setRuleAggregationOverride('TestRuleA', true);
      expect(AppSettings.instance.isAggregationEnabledForRule('TestRuleA'), isTrue);
      expect(AppSettings.instance.isAggregationEnabledForRule('TestRuleB'), isFalse);

      await AppSettings.instance.setRuleAggregationOverride('TestRuleA', null);
      expect(AppSettings.instance.isAggregationEnabledForRule('TestRuleA'), isFalse);
    });

    testWidgets('1.1b/1.2 Sync section renders switches & Detail pill stays visible when disabled', (tester) async {
      AppSettings.debugVarWriterOverride = (_, __) async {};
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(body: AggregationSettingsSection(isDark: false)),
        ),
      );
      expect(find.text('多线路自动聚合模式'), findsOneWidget);
      expect(find.text('聚合模式进入详情直接播放'), findsOneWidget);

      await tester.tap(find.text('多线路自动聚合模式'));
      await tester.pump();
      expect(AppSettings.instance.enableMultiLineAggregation, isTrue);

      // Reset synchronously in-memory before rendering DetailEpisodeGrid
      AppSettings.instance.setRuleAggregationOverride('TestRuleB', false);

      var toggled = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DetailEpisodeGrid(
              episodes: const [
                {'title': '第1集', 'url': 'https://a/1.m3u8'},
                {'title': '第2集', 'url': 'https://a/2.m3u8'},
              ],
              isEpisodesReversed: false,
              maxLineCount: 2,
              ruleTitle: 'TestRuleB',
              isNovel: false,
              isComic: false,
              isAudio: false,
              isOpeningMedia: false,
              openingEpisodeIndex: null,
              onToggleReversed: () {},
              onOpenBatchDownload: () {},
              onToggleMultiLineAggregation: () => toggled = true,
              onSelectEpisode: (_, __) {},
            ),
          ),
        ),
      );

      expect(find.text('单线原始'), findsOneWidget);
      await tester.tap(find.text('单线原始'));
      expect(toggled, isTrue);
    });

    test('2.1 MultiLineAggregator sorts primary candidate by descending quality score and collapses page-range noise', () {
      final rawItems = [
        RuleItem(title: '备用线路', url: 'hiker://empty', colType: ArticleColType.text1),
        RuleItem(title: '第1集', url: 'https://low.example/1.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '第2集', url: 'https://low.example/2.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '1-2', url: 'hiker://empty', colType: ArticleColType.scrollButton),
        RuleItem(title: '4K原画专线', url: 'hiker://empty', colType: ArticleColType.text1),
        RuleItem(title: '第1集', url: 'https://4k.example/1.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '第2集', url: 'https://4k.example/2.m3u8', colType: ArticleColType.text4),
      ];

      expect(EpisodeCluster.countPotentialLines(rawItems), equals(2));

      final fused = MultiLineAggregator.aggregateAndCollapseEpisodes(rawItems, enabled: true);
      expect(fused.length, equals(2));
      expect(fused.first.primaryUrl, equals('https://4k.example/1.m3u8'));
      expect(fused.first.sources.first.name, equals('4K原画专线'));
      expect(fused.first.sources.last.name, equals('备用线路'));

      final remaining = MultiLineAggregator.filterDetailRemainingItems(rawItems, fused);
      expect(remaining.any((r) => r.title == '1-2'), isFalse);
      expect(remaining, isEmpty);
    });

    test('2.2 MultiLineRacingEngine rejects fake 200 HTML and promotes 4K within grace window', () async {
      expect(
        RacingQualityPolicy.isValidMediaProbeResponse(
          200,
          utf8.encode('<!DOCTYPE html><html>404 Not Found</html>'),
          contentType: 'text/html',
        ),
        isFalse,
      );

      final engine = MultiLineRacingEngine.instance;
      engine.debugResolveOverride = (url) async => url;
      engine.debugHttpProbeOverride = (url, headers, cancelToken) async {
        if (url.contains('fake_fast')) {
          return (
            statusCode: 200,
            data: utf8.encode('<html><body>AccessDenied</body></html>'),
            contentType: 'text/html',
          );
        }
        if (url.contains('backup_sd')) {
          await Future.delayed(const Duration(milliseconds: 10));
          return (
            statusCode: 206,
            data: utf8.encode('#EXTM3U\n#EXTINF:5'),
            contentType: 'application/vnd.apple.mpegurl',
          );
        }
        await Future.delayed(const Duration(milliseconds: 60));
        return (
          statusCode: 206,
          data: utf8.encode('#EXTM3U\n#EXTINF:5'),
          contentType: 'application/vnd.apple.mpegurl',
        );
      };

      final payload = jsonEncode({
        'names': ['4K原画专线', '极速假源', '普通备用'],
        'urls': [
          'https://cdn.example/4k_master.m3u8',
          'https://cdn.example/fake_fast.m3u8',
          'https://cdn.example/backup_sd.m3u8',
        ],
      });

      final winner = await engine.raceMultiLinePlayback(
        rawPlayUrl: payload,
        staggerIntervalMs: 5,
        qualityGraceWindowMs: 220,
        overallTimeoutMs: 1500,
      );

      expect(winner.lineName, equals('4K原画专线'));
      expect(winner.playUrl, equals('https://cdn.example/4k_master.m3u8'));
    });

    test('2.2b MultiLineRacingEngine falls back immediately when high-quality line fails', () async {
      final engine = MultiLineRacingEngine.instance;
      engine.debugResolveOverride = (url) async => url;
      engine.debugHttpProbeOverride = (url, headers, cancelToken) async {
        if (url.contains('4k_dead')) {
          await Future.delayed(const Duration(milliseconds: 25));
          return (statusCode: 404, data: utf8.encode('Not Found'), contentType: 'text/plain');
        }
        await Future.delayed(const Duration(milliseconds: 5));
        return (
          statusCode: 206,
          data: utf8.encode('#EXTM3U\n#EXTINF:5'),
          contentType: 'application/vnd.apple.mpegurl',
        );
      };

      final payload = jsonEncode({
        'names': ['4K原画专线', '普通备用'],
        'urls': [
          'https://cdn.example/4k_dead.m3u8',
          'https://cdn.example/sd_ok.m3u8',
        ],
      });

      final sw = Stopwatch()..start();
      final winner = await engine.raceMultiLinePlayback(
        rawPlayUrl: payload,
        staggerIntervalMs: 5,
        qualityGraceWindowMs: 500,
        overallTimeoutMs: 1500,
      );
      sw.stop();

      expect(winner.lineName, equals('普通备用'));
      expect(winner.playUrl, equals('https://cdn.example/sd_ok.m3u8'));
      expect(sw.elapsedMilliseconds, lessThan(200));
    });
  });
}
