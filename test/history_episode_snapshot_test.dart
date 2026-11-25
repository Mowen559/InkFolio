import 'package:deepcloud_mobile/core/history/history_display_formatter.dart';
import 'package:deepcloud_mobile/core/history/history_episode_snapshot.dart';
import 'package:deepcloud_mobile/core/history/history_replay_service.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('HistoryEpisodeSnapshot', () {
    test('encodes and restores full episode list, episode index, inlineRule, and detailExtra', () {
      final episodes = [
        {'title': '第01集', 'url': 'ep1@lazyRule=.js:input'},
        {'title': '第02集', 'url': 'ep2@lazyRule=.js:input'},
        {'title': '第03集', 'url': 'ep3@lazyRule=.js:input'},
      ];
      final encoded = HistoryEpisodeSnapshot.encodeVideoExtra(
        episodes: episodes,
        episodeIndex: 1,
        inlineRule: 'js:setResult([]);',
        detailExtra: {'vodId': '10086', 'line': 2},
      );

      final extra = HistoryReplayService.parseExtraJson(encoded);
      final restoredEps = HistoryEpisodeSnapshot.extractEpisodes(extra);
      expect(restoredEps.length, 3);
      expect(restoredEps[1]['title'], '第02集');
      expect(restoredEps[1]['url'], 'ep2@lazyRule=.js:input');
      expect(HistoryEpisodeSnapshot.extractInlineRule(extra), 'js:setResult([]);');
      expect(HistoryEpisodeSnapshot.extractDetailExtra(extra), {'vodId': '10086', 'line': 2});

      final idx = HistoryEpisodeSnapshot.resolveEpisodeIndex(
        extra,
        episodes: restoredEps,
        episodeTitle: '第02集',
        sourceUrl: 'ep2@lazyRule=.js:input',
      );
      expect(idx, 1);
    });

    test('builds /player and /detail route arguments carrying full episodes and detail context', () {
      final encoded = HistoryEpisodeSnapshot.encodeVideoExtra(
        episodes: [
          {'title': '第1集', 'url': 'u1@lazyRule=.js:input'},
          {'title': '第2集', 'url': 'u2@lazyRule=.js:input'},
          {'title': '第3集', 'url': 'u3@lazyRule=.js:input'},
        ],
        episodeIndex: 2,
        inlineRule: 'js:evalDetail();',
        detailExtra: {'id': 'abc'},
      );
      final extra = HistoryReplayService.parseExtraJson(encoded);

      final playerArgs = HistoryEpisodeSnapshot.buildPlayerRouteArgs(
        targetUrl: 'u3@lazyRule=.js:input',
        displayTitle: '遮天 - 第3集',
        seriesTitle: '遮天',
        ruleTitle: '测试影视',
        detailUrl: '',
        episodeTitle: '第3集',
        sourceUrl: 'u3@lazyRule=.js:input',
        initialPosition: const Duration(seconds: 240),
        extra: extra,
      );
      expect((playerArgs['episodes'] as List).length, 3);
      expect(playerArgs['initialEpisodeIndex'], 2);
      expect(playerArgs['detailInlineRule'], 'js:evalDetail();');
      expect(playerArgs['detailExtra'], {'id': 'abc'});

      final detailArgs = HistoryEpisodeSnapshot.buildDetailRouteArgs(
        matchedRule: HikerRule(id: 'r1', title: '测试影视', url: 'https://example.com'),
        ruleTitle: '测试影视',
        seriesTitle: '遮天',
        detailUrl: 'https://example.com/vod/1',
        episodeTitle: '第3集',
        progressSec: 240,
        sourceUrl: 'u3@lazyRule=.js:input',
        extra: extra,
      );
      expect(detailArgs['inlineRule'], 'js:evalDetail();');
      expect((detailArgs['item'] as RuleItem).extra, {'id': 'abc'});
      expect((detailArgs['fallbackEpisodes'] as List).length, 3);
      expect(detailArgs['fallbackEpisodeIndex'], 2);
    });

    test('HistoryDisplayFormatter updates series and episode titles cleanly across continuous episode switches', () {
      // Case 1: DetailPage passes "凡人修仙传 - 第01集" as initial title, then auto-plays Episode 2
      final ep2 = HistoryDisplayFormatter.extractSeriesAndEpisode(
        rawTitle: '凡人修仙传 - 第01集',
        episodeTitle: '第02集',
        initialEpisodeTitle: '第01集',
        episodeIndex: 1,
        episodeCount: 24,
      );
      expect(ep2.seriesTitle, '凡人修仙传');
      expect(ep2.episodeTitle, '第02集');

      // Case 2: Separator-delimited numeric initial title ("凡人修仙传 - 01") advancing to Episode 3 ("03")
      final ep3 = HistoryDisplayFormatter.extractSeriesAndEpisode(
        rawTitle: '凡人修仙传 - 01',
        episodeTitle: '03',
        episodeIndex: 2,
        episodeCount: 24,
      );
      expect(ep3.seriesTitle, '凡人修仙传');
      expect(ep3.episodeTitle, '03');

      // Case 3: Standalone numeric movie title without separator is preserved
      final movie = HistoryDisplayFormatter.extractSeriesAndEpisode(
        rawTitle: '2012',
        episodeTitle: '正片',
        episodeIndex: 0,
        episodeCount: 1,
      );
      expect(movie.seriesTitle, '2012');
      expect(movie.episodeTitle, '正片');
    });

    test('restores persisted __coverUrl and __desc onto RuleItem while keeping sandbox extra clean', () {
      final encoded = HistoryEpisodeSnapshot.encodeVideoExtra(
        episodes: [
          {'title': '正片', 'url': 'https://cdn.example.com/movie.m3u8'},
        ],
        episodeIndex: 0,
        inlineRule: 'js:setResult([{title:"正片",url:"https://cdn.example.com/movie.m3u8"}]);',
        detailExtra: {
          'vodId': '9527',
          '__coverUrl': 'https://img.example.com/poster.jpg',
          '__desc': '高清科幻动作大片',
        },
      );
      final extra = HistoryReplayService.parseExtraJson(encoded);

      expect(HistoryEpisodeSnapshot.extractPersistedCoverUrl(extra), 'https://img.example.com/poster.jpg');
      expect(HistoryEpisodeSnapshot.extractPersistedDesc(extra), '高清科幻动作大片');
      expect(HistoryEpisodeSnapshot.extractDetailExtra(extra), {'vodId': '9527'});

      final item = HistoryEpisodeSnapshot.buildDetailRuleItem(
        title: '星际穿越',
        detailUrl: 'hiker://empty',
        extra: extra,
      );
      expect(item.img, 'https://img.example.com/poster.jpg');
      expect(item.desc, '高清科幻动作大片');
      expect(item.colType, ArticleColType.movie1VerticalPic);
      expect(item.extra, {'vodId': '9527'});
    });

    test('HistoryReplayService mounts DetailPage (openDetailAutoPlay) for hiker://empty @rule= and snapshot records', () {
      final rule = HikerRule(id: 'r-inline', title: '内联影视', url: 'https://inline.example.com');
      final encoded = HistoryEpisodeSnapshot.encodeVideoExtra(
        episodes: [
          {'title': '第01集', 'url': 'ep1@lazyRule=.js:input'},
          {'title': '第02集', 'url': 'ep2@lazyRule=.js:input'},
        ],
        episodeIndex: 1,
        inlineRule: 'js:evalInlineDetail();',
        detailExtra: {'id': '777', '__coverUrl': 'https://img.example.com/cover.png'},
      );

      final plan = HistoryReplayService.planReplay(
        {
          'rule_title': '内联影视',
          'video_url': 'https://cdn.example.com/ep2.m3u8',
          'source_url': 'ep2@lazyRule=.js:input',
          'detail_url': 'hiker://empty',
          'series_title': '沧元图',
          'episode_title': '第02集',
          'video_title': '沧元图 - 第02集',
          'pic_url': '',
          'progress': 185,
          'extra_json': encoded,
        },
        matchedRule: rule,
      );

      expect(plan.strategy, HistoryReplayStrategy.openDetailAutoPlay);
      expect(plan.detailUrl, 'hiker://empty');
      expect(plan.picUrl, 'https://img.example.com/cover.png');

      final detailArgs = HistoryEpisodeSnapshot.buildDetailRouteArgs(
        matchedRule: plan.matchedRule,
        ruleTitle: plan.ruleTitle,
        seriesTitle: plan.seriesTitle,
        detailUrl: plan.detailUrl,
        episodeTitle: plan.episodeTitle,
        progressSec: plan.progressSec,
        sourceUrl: plan.sourceUrl,
        picUrl: plan.picUrl,
        extra: plan.extra,
      );
      expect(detailArgs['inlineRule'], 'js:evalInlineDetail();');
      expect((detailArgs['fallbackEpisodes'] as List).length, 2);
      expect(detailArgs['fallbackEpisodeIndex'], 1);
      expect((detailArgs['item'] as RuleItem).img, 'https://img.example.com/cover.png');
    });
  });
}
