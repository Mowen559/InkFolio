import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('规则执行后动作协议解析测试 (HikerActionParser Enhancement)', () {
    test('back:// 回退上一级协议正确解析', () {
      final nav1 = HikerActionParser.parseNavigation('back://');
      expect(nav1.kind, HikerNavKind.back);

      final nav2 = HikerActionParser.parseNavigation('back://true');
      expect(nav2.kind, HikerNavKind.back);

      final nav3 = HikerActionParser.parseNavigation('back');
      expect(nav3.kind, HikerNavKind.back);
    });

    test('rule:// 规则跳转协议及分类参数精确提取', () {
      final nav1 = HikerActionParser.parseNavigation('rule://聚阅√');
      expect(nav1.kind, HikerNavKind.rule);
      expect(nav1.ruleTitle, '聚阅√');
      expect(nav1.filterValue, isNull);

      final nav2 = HikerActionParser.parseNavigation('rule://模板汇盒@国产热剧');
      expect(nav2.kind, HikerNavKind.rule);
      expect(nav2.ruleTitle, '模板汇盒');
      expect(nav2.filterValue, '国产热剧');

      final nav3 = HikerActionParser.parseNavigation('hiker://home@模板汇盒');
      expect(nav3.kind, HikerNavKind.rule);
      expect(nav3.ruleTitle, '模板汇盒');
    });

    test('hiker://search 搜索参数解析与跳转兼容', () {
      final nav1 = HikerActionParser.parseNavigation('hiker://search?s=凡人修仙传');
      expect(nav1.kind, HikerNavKind.search);
      expect(nav1.keyword, '凡人修仙传');

      final nav2 = HikerActionParser.parseNavigation('hiker://search/完美世界@模板汇盒');
      expect(nav2.kind, HikerNavKind.search);
      expect(nav2.keyword, '完美世界');
      expect(nav2.ruleTitle, '模板汇盒');
    });
  });

  group('规则执行后多线路选集聚合与折叠测试 (EpisodeCluster)', () {
    test('多线路同名选集自动折叠并挂载 backupSources', () {
      final rawItems = [
        RuleItem(title: '第01集', url: 'https://line1.com/1.m3u8', colType: ArticleColType.flexButton),
        RuleItem(title: '第02集', url: 'https://line1.com/2.m3u8', colType: ArticleColType.flexButton),
        // 第二条备选线路
        RuleItem(title: '第01集', url: 'https://line2.com/1.m3u8', colType: ArticleColType.flexButton),
        RuleItem(title: '第02集', url: 'https://line2.com/2.m3u8', colType: ArticleColType.flexButton),
      ];

      final clustered = EpisodeCluster.aggregateAndCollapseEpisodes(rawItems);
      expect(clustered.length, 2);

      // 第一集
      expect(clustered[0].displayTitle, '第01集');
      expect(clustered[0].primaryUrl, 'https://line1.com/1.m3u8');
      expect(clustered[0].backupSources.length, 1);
      expect(clustered[0].backupSources.first.url, 'https://line2.com/1.m3u8');

      // 第二集
      expect(clustered[1].displayTitle, '第02集');
      expect(clustered[1].primaryUrl, 'https://line1.com/2.m3u8');
      expect(clustered[1].backupSources.length, 1);
      expect(clustered[1].backupSources.first.url, 'https://line2.com/2.m3u8');
    });

    test('选集局域聚集截断：有效隔离非选集推荐卡片', () {
      final mixedItems = [
        RuleItem(title: '播放源一', url: 'hiker://empty', colType: ArticleColType.text1),
        RuleItem(title: '第1集', url: '@lazyRule=.js:1', colType: ArticleColType.flexButton),
        RuleItem(title: '第2集', url: '@lazyRule=.js:2', colType: ArticleColType.flexButton),
        // 推荐截断
        RuleItem(title: '同类推荐', url: 'hiker://empty', colType: ArticleColType.text1),
        RuleItem(title: '流浪地球2', url: 'https://movie.com/2', colType: ArticleColType.movie3),
      ];

      final cluster = EpisodeCluster.extractCluster(mixedItems);
      expect(cluster.length, 2);
      expect(cluster[0].title, '第1集');
      expect(cluster[1].title, '第2集');
    });
  });
}
