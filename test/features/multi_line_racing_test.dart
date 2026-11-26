import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/player/video_fast_loader_service.dart';

void main() {
  group('多线路自动聚合与净化 (EpisodeCluster Multi-Line Aggregation)', () {
    test('应该能够从多线路平铺列表中自动聚合为单套剧集，并正确提取所属线路名称', () {
      final mockItems = [
        RuleItem(title: '极速秒播专线', colType: ArticleColType.text1, url: 'hiker://empty'),
        RuleItem(title: '第01集', colType: ArticleColType.flexButton, url: 'https://site-a.com/play/1.m3u8'),
        RuleItem(title: '第02集', colType: ArticleColType.flexButton, url: 'https://site-a.com/play/2.m3u8'),
        RuleItem(title: '第03集', colType: ArticleColType.flexButton, url: 'https://site-a.com/play/3.m3u8'),

        RuleItem(title: '量子备用专线', colType: ArticleColType.text1, url: 'hiker://empty'),
        RuleItem(title: '1', colType: ArticleColType.flexButton, url: 'https://site-b.com/play/1.m3u8'),
        RuleItem(title: '2', colType: ArticleColType.flexButton, url: 'https://site-b.com/play/2.m3u8'),
        RuleItem(title: '3', colType: ArticleColType.flexButton, url: 'https://site-b.com/play/3.m3u8'),

        RuleItem(title: '蓝光1080P直连', colType: ArticleColType.text1, url: 'hiker://empty'),
        RuleItem(title: 'EP01', colType: ArticleColType.flexButton, url: 'https://site-c.com/play/1.m3u8'),
        RuleItem(title: 'EP02', colType: ArticleColType.flexButton, url: 'https://site-c.com/play/2.m3u8'),
        RuleItem(title: 'EP03', colType: ArticleColType.flexButton, url: 'https://site-c.com/play/3.m3u8'),
      ];

      final clustered = EpisodeCluster.aggregateAndCollapseEpisodes(mockItems);

      // 验证收敛后的选集数量：只有 3 集（第1集、第2集、第3集）
      expect(clustered.length, equals(3));

      // 验证第 1 集的多线路聚合（按质量评分：蓝光1080P > 极速秒播 > 量子备用）
      final ep1 = clustered[0];
      expect(ep1.episodeKey, equals('1'));
      expect(ep1.displayTitle, contains('1'));
      expect(ep1.primaryUrl, equals('https://site-c.com/play/1.m3u8'));

      // 验证汇聚了 3 条线路
      expect(ep1.lineCount, equals(3));
      expect(ep1.sources.length, equals(3));
      expect(ep1.sources[0].name, equals('蓝光1080P直连'));
      expect(ep1.sources[0].url, equals('https://site-c.com/play/1.m3u8'));

      expect(ep1.sources[1].name, equals('极速秒播专线'));
      expect(ep1.sources[1].url, equals('https://site-a.com/play/1.m3u8'));

      expect(ep1.sources[2].name, equals('量子备用专线'));
      expect(ep1.sources[2].url, equals('https://site-b.com/play/1.m3u8'));

      // 验证多线路融合播放载荷输出
      final fusedPayload = ep1.toFusedPlaybackPayload();
      expect(fusedPayload.startsWith('{'), isTrue);
      final parsedEntries = HikerActionParser.parsePlaybackPayload(fusedPayload);
      expect(parsedEntries.length, equals(3));
      expect(parsedEntries[0].label, equals('蓝光1080P直连'));
      expect(parsedEntries[1].label, equals('极速秒播专线'));
      expect(parsedEntries[2].label, equals('量子备用专线'));
    });

    test('filterDetailRemainingItems 应该彻底剔除已被收纳的剧集按钮和线路标题，只保留影视介绍与相关推荐', () {
      final ep1 = RuleItem(title: '第01集', colType: ArticleColType.flexButton, url: 'https://site-a.com/1.m3u8');
      final ep2 = RuleItem(title: '第02集', colType: ArticleColType.flexButton, url: 'https://site-a.com/2.m3u8');
      final line1Header = RuleItem(title: '【极速专线】', colType: ArticleColType.text1, url: 'hiker://empty');
      final line2Header = RuleItem(title: '【蓝光专线】', colType: ArticleColType.text1, url: 'hiker://empty');

      final recommendMovie1 = RuleItem(
        title: '同类推荐电影',
        colType: ArticleColType.pic1Card,
        url: 'https://site.com/detail/123.html',
        img: 'https://site.com/poster.jpg',
      );
      final synopsisDesc = RuleItem(
        title: '剧情简介',
        desc: '这是一部非常精彩的科幻冒险电视剧...',
        colType: ArticleColType.text1,
      );

      final allItems = [
        synopsisDesc,
        line1Header,
        ep1,
        line2Header,
        ep2,
        recommendMovie1,
      ];

      final clustered = EpisodeCluster.aggregateAndCollapseEpisodes([ep1, ep2]);
      final remaining = EpisodeCluster.filterDetailRemainingItems(allItems, clustered);

      // 应该只保留剧情简介与相关推荐电影，其余选集按钮和线路标题被全部净化！
      expect(remaining.length, equals(2));
      expect(remaining.contains(synopsisDesc), isTrue);
      expect(remaining.contains(recommendMovie1), isTrue);
      expect(remaining.contains(line1Header), isFalse);
      expect(remaining.contains(line2Header), isFalse);
      expect(remaining.contains(ep1), isFalse);
      expect(remaining.contains(ep2), isFalse);
    });
  });

  group('多线路并发秒播引擎 (MultiLine Fast Loader Racing)', () {
    test('单线路或非 JSON 载荷应能够平滑解析且不发生异常', () async {
      const singleUrl = 'https://example.com/live/stream.m3u8;{Referer@https://example.com}';
      final result = await VideoFastLoaderService.instance.raceMultiLinePlayback(
        rawPlayUrl: singleUrl,
      );

      expect(result.playUrl, equals('https://example.com/live/stream.m3u8'));
      expect(result.headers['Referer'], equals('https://example.com'));
      expect(result.isMultiLine, isFalse);
    });

    test('多线路融合载荷中若包含敏感一次性 Token，应免探针直接保障起播', () async {
      const fusedWithToken = '{"urls":["https://cdn.example.com/video.m3u8?token=xyz123","https://backup.example.com/video.m3u8"],"names":["鉴权专线","备用线路"]}';
      final result = await VideoFastLoaderService.instance.raceMultiLinePlayback(
        rawPlayUrl: fusedWithToken,
      );

      expect(result.isMultiLine, isTrue);
      expect(result.playUrl, contains('token=xyz123'));
      expect(result.lineName, equals('鉴权专线'));
      expect(result.candidateTracks.length, equals(2));
    });
  });
}
