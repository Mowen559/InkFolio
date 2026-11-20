import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/core/player/multi_line_aggregator.dart';
import 'package:deepcloud_mobile/core/player/multi_line_racing_engine.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';

void main() {
  group('通用多线路拓扑聚合器测试 (Universal MultiLineAggregator)', () {
    test('应该能够自适应识别非标线路头，并将多条平铺线路彻底收敛为唯一一条线路', () {
      final rawItems = [
        RuleItem(title: '影片简介：这是一部震撼全网的科幻冒险巨作', desc: '评分：9.8', colType: ArticleColType.text1),
        // 线路 1: 官源 4K
        RuleItem(title: '🎬 官源 4K 超清专线', colType: ArticleColType.text1),
        RuleItem(title: '第01集', colType: ArticleColType.flexButton, url: 'https://site-a.com/1.m3u8'),
        RuleItem(title: '第02集', colType: ArticleColType.flexButton, url: 'https://site-a.com/2.m3u8'),
        // 线路 2: 卧龙资源
        RuleItem(title: '📺 卧龙极速切片源', colType: ArticleColType.text1),
        RuleItem(title: '第一集', colType: ArticleColType.flexButton, url: 'https://site-b.com/1.m3u8'),
        RuleItem(title: '第二集', colType: ArticleColType.flexButton, url: 'https://site-b.com/2.m3u8'),
        // 线路 3: 蓝光原画
        RuleItem(title: '⚡ 蓝光 1080P 直连', colType: ArticleColType.text1),
        RuleItem(title: 'EP01', colType: ArticleColType.flexButton, url: 'https://site-c.com/1.m3u8'),
        RuleItem(title: 'EP02', colType: ArticleColType.flexButton, url: 'https://site-c.com/2.m3u8'),
        // 线路 4: 备用线路
        RuleItem(title: '备用线路 4', colType: ArticleColType.text1),
        RuleItem(title: '1', colType: ArticleColType.flexButton, url: 'https://site-d.com/1.m3u8'),
        RuleItem(title: '2', colType: ArticleColType.flexButton, url: 'https://site-d.com/2.m3u8'),
        // 底部推荐与声明
        RuleItem(title: '免责声明：本站所有资源均来自互联网公开搜索', colType: ArticleColType.text1),
        RuleItem(title: '猜你喜欢', colType: ArticleColType.text1),
        RuleItem(title: '同类推荐影片 A', colType: ArticleColType.pic1Card, url: 'https://site.com/movieA'),
      ];

      final fused = MultiLineAggregator.aggregateAndCollapseEpisodes(rawItems);

      // 验证收敛为 2 集
      expect(fused.length, equals(2));
      expect(fused[0].displayTitle, contains('1'));
      expect(fused[1].displayTitle, contains('2'));

      // 验证每集聚拢了 4 条线路
      expect(fused[0].lineCount, equals(4));
      expect(fused[0].sources.length, equals(4));
      expect(fused[0].sources[0].name, contains('官源'));
      expect(fused[0].sources[1].name, contains('卧龙'));
      expect(fused[0].sources[2].name, contains('蓝光'));
      expect(fused[0].sources[3].name, contains('备用'));

      // 验证页面单线净化：剩余 items 剔除所有线路标题和冗余按钮，仅保留简介、免责声明、猜你喜欢与推荐
      final remaining = MultiLineAggregator.filterDetailRemainingItems(rawItems, fused);
      expect(remaining.length, equals(4));
      expect(remaining[0].title, contains('影片简介'));
      expect(remaining[1].title, contains('免责声明'));
      expect(remaining[2].title, contains('猜你喜欢'));
      expect(remaining[3].title, contains('同类推荐影片 A'));
    });

    test('电影单集多线路（正片 / 1080P / 原画）应该自动归一化为单集且挂载所有线路', () {
      final movieItems = [
        RuleItem(title: '超清专线', colType: ArticleColType.text1),
        RuleItem(title: '正片', colType: ArticleColType.flexButton, url: 'https://site-a.com/movie.m3u8'),
        RuleItem(title: '备用专线', colType: ArticleColType.text1),
        RuleItem(title: '1080P', colType: ArticleColType.flexButton, url: 'https://site-b.com/movie.m3u8'),
      ];

      final fused = MultiLineAggregator.aggregateAndCollapseEpisodes(movieItems);
      expect(fused.length, equals(1));
      expect(fused[0].displayTitle, equals('正片'));
      expect(fused[0].lineCount, equals(2));
      expect(fused[0].sources.length, equals(2));
    });
  });

  group('高并发秒播赛马引擎测试 (MultiLineRacingEngine)', () {
    test('单线路载荷应平滑直出', () async {
      final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
        rawPlayUrl: 'https://example.com/play.m3u8',
      );
      expect(winner.playUrl, equals('https://example.com/play.m3u8'));
      expect(winner.isMultiLine, isFalse);
    });

    test('多线路载荷中若包含敏感 Token，免探针直接保障起播', () async {
      const fused = '{"urls":["https://cdn.com/1.m3u8?token=abc","https://cdn2.com/1.m3u8"],"names":["首选","备用"]}';
      final winner = await MultiLineRacingEngine.instance.raceMultiLinePlayback(
        rawPlayUrl: fused,
      );
      expect(winner.isMultiLine, isTrue);
      expect(winner.playUrl, contains('token=abc'));
      expect(winner.lineName, equals('首选'));
    });
  });
}
