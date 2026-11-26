import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/pages/detail/detail_auto_play_resolver.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('Phase 3: Detail & Home Auto-Play Resume with Multi-Line Payload', () {
    final sampleEpisodes = [
      {'title': '第 1 集', 'url': '{"urls":["https://4k.example/1.m3u8","https://sd.example/1.m3u8"],"names":["4K原画","备用"]}'},
      {'title': '第 2 集', 'url': '{"urls":["https://4k.example/2.m3u8","https://sd.example/2.m3u8"],"names":["4K原画","备用"]}'},
      {'title': '第 3 集', 'url': '{"urls":["https://4k.example/3.m3u8","https://sd.example/3.m3u8"],"names":["4K原画","备用"]}'},
    ];

    int simpleMatch(List<Map<String, String>> eps, String title) =>
        eps.indexWhere((e) => e['title'] == title || e['title']!.contains('3') && title.contains('3'));

    test('3.1 DetailAutoPlayResolver resumes matched episode & progress from history', () async {
      await AppDatabase.instance.recordHistory(
        ruleTitle: 'DemoCinema',
        seriesTitle: '测试科幻剧',
        episodeTitle: '第 3 集',
        detailUrl: 'https://vod.example/detail/100',
        videoUrl: 'https://4k.example/3.m3u8',
        progress: 145,
        duration: 1800,
      );

      final target = await DetailAutoPlayResolver.resolveDetailTarget(
        ruleTitle: 'DemoCinema',
        detailUrl: 'https://vod.example/detail/100',
        episodes: sampleEpisodes,
        findMatchingEpisodeIndex: simpleMatch,
      );

      expect(target, isNotNull);
      expect(target!.fromHistory, isTrue);
      expect(target.episodeIndex, equals(2));
      expect(target.initialPosition, equals(const Duration(seconds: 145)));
      expect(target.url, contains('4k.example/3.m3u8'));
      expect(target.url, contains('sd.example/3.m3u8'));
    });

    test('3.1b DetailAutoPlayResolver defaults to episode 1 when no history exists', () async {
      final target = await DetailAutoPlayResolver.resolveDetailTarget(
        ruleTitle: 'DemoCinema',
        detailUrl: 'https://vod.example/detail/never-watched',
        episodes: sampleEpisodes,
        findMatchingEpisodeIndex: simpleMatch,
      );

      expect(target, isNotNull);
      expect(target!.fromHistory, isFalse);
      expect(target.episodeIndex, equals(0));
      expect(target.initialPosition, isNull);
    });

    test('3.2 HomeFrameAutoPlayTarget carries full multi-line fused payload and resumes saved progress', () async {
      final rawItems = [
        RuleItem(title: '普通备用', url: 'hiker://empty', colType: ArticleColType.text1),
        RuleItem(title: '第1集', url: 'https://sd.example/h1.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '第2集', url: 'https://sd.example/h2.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '4K原画专线', url: 'hiker://empty', colType: ArticleColType.text1),
        RuleItem(title: '第1集', url: 'https://4k.example/h1.m3u8', colType: ArticleColType.text4),
        RuleItem(title: '第2集', url: 'https://4k.example/h2.m3u8', colType: ArticleColType.text4),
      ];

      final homeTarget = await DetailAutoPlayResolver.resolveHomeFrameTarget(
        ruleTitle: 'DemoCinema',
        detailUrl: 'https://vod.example/home/200',
        items: rawItems,
        multiLineAggregation: true,
        historyLookupOverride: (_, __) async => {'episode_title': '第2集', 'progress': 88},
      );

      expect(homeTarget, isNotNull);
      expect(homeTarget!.fromHistory, isTrue);
      expect(homeTarget.episodeIndex, equals(1));
      expect(homeTarget.initialPosition, equals(const Duration(seconds: 88)));
      expect(homeTarget.episodes.length, equals(2));

      final fused = jsonDecode(homeTarget.fusedUrl) as Map<String, dynamic>;
      expect((fused['urls'] as List).first, equals('https://4k.example/h2.m3u8'));
      expect((fused['urls'] as List).length, equals(2));
      expect((fused['names'] as List).first, equals('4K原画专线'));

      // No history -> episode 0 (index 0) still retains fused 4K-first multi-line payload
      final defaultTarget = await DetailAutoPlayResolver.resolveHomeFrameTarget(
        ruleTitle: 'DemoCinema',
        detailUrl: 'https://vod.example/home/fresh',
        items: rawItems,
        multiLineAggregation: true,
        historyLookupOverride: (_, __) async => null,
      );
      expect(defaultTarget, isNotNull);
      expect(defaultTarget!.episodeIndex, equals(0));
      expect(defaultTarget.initialPosition, isNull);
      expect(defaultTarget.fusedUrl, contains('4k.example/h1.m3u8'));
      expect(defaultTarget.fusedUrl, contains('sd.example/h1.m3u8'));
    });
  });
}
