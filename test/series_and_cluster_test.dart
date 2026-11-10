import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/series_analyzer.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/core/engine/hiker_ui_actions.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔影视剧名分析器 (SeriesAnalyzer) 测试', () {
    test('严密过滤非剧名保留字与杂质', () {
      expect(SeriesAnalyzer.isInvalidSeriesName('4K 蓝光高码率'), isTrue);
      expect(SeriesAnalyzer.isInvalidSeriesName('夸克网盘合集'), isTrue);
      expect(SeriesAnalyzer.isInvalidSeriesName('第01集'), isTrue);
      expect(SeriesAnalyzer.isInvalidSeriesName('EP02'), isTrue);
      expect(SeriesAnalyzer.isInvalidSeriesName('请完成滑动验证码人机身份验证'), isTrue);
      expect(SeriesAnalyzer.isInvalidSeriesName('搜索结果'), isTrue);
      expect(SeriesAnalyzer.isInvalidSeriesName('D-SEASON-01'), isTrue);

      // 合法影视大标题
      expect(SeriesAnalyzer.isInvalidSeriesName('凡人修仙传'), isFalse);
      expect(SeriesAnalyzer.isInvalidSeriesName('庆余年 第二季'), isFalse);
      expect(SeriesAnalyzer.isInvalidSeriesName('黑神话：悟空'), isFalse);
    });

    test('逆向智能提纯影视真正大剧名', () {
      final title1 = SeriesAnalyzer.resolveTrueSeriesTitle(
        pageTitle: '第01集',
        parentItemTitle: '““””<b><font color="#FF0000">庆余年 第二季</font></b>',
        ruleTitle: '玩偶哥哥',
      );
      expect(title1, equals('庆余年 第二季'));

      final title2 = SeriesAnalyzer.resolveTrueSeriesTitle(
        pageTitle: '4K超清资源合集',
        parentItemTitle: '凡人修仙传·重置版',
        ruleTitle: '影视汇',
      );
      expect(title2, equals('凡人修仙传·重置版'));
    });
  });

  group('选集局域聚集 (EpisodeCluster) 与多线路聚合测试', () {
    test('局域聚集算法切断推荐大卡片干扰', () {
      final items = [
        RuleItem(title: '影视海报简介', colType: ArticleColType.pic1Card, url: 'hiker://empty'),
        RuleItem(title: '第 1 集', colType: ArticleColType.flexButton, url: 'https://v.com/1.m3u8'),
        RuleItem(title: '第 2 集', colType: ArticleColType.flexButton, url: 'https://v.com/2.m3u8'),
        RuleItem(title: '第 3 集', colType: ArticleColType.flexButton, url: 'https://v.com/3.m3u8'),
        RuleItem(title: '猜你喜欢', colType: ArticleColType.textCenter1, url: 'hiker://empty'),
        RuleItem(title: '流浪地球 2', colType: ArticleColType.movie3, url: 'https://v.com/detail/100'),
      ];

      final clustered = EpisodeCluster.extractCluster(items);
      expect(clustered.length, equals(3));
      expect(clustered[0].title, equals('第 1 集'));
      expect(clustered[2].title, equals('第 3 集'));
    });

    test('多线路同名集数自动收敛折叠为 backupSources', () {
      final rawEpisodes = [
        // 线路 1
        RuleItem(title: '第 1 集', colType: ArticleColType.flexButton, url: 'https://line1.com/1.m3u8'),
        RuleItem(title: '第 2 集', colType: ArticleColType.flexButton, url: 'https://line1.com/2.m3u8'),
        // 线路 2
        RuleItem(title: '01', colType: ArticleColType.flexButton, url: 'https://line2.com/1.m3u8'),
        RuleItem(title: '02', colType: ArticleColType.flexButton, url: 'https://line2.com/2.m3u8'),
      ];

      final aggregated = EpisodeCluster.aggregateAndCollapseEpisodes(rawEpisodes);
      expect(aggregated.length, equals(2)); // 收敛为第 1 集与第 2 集
      expect(aggregated[0].episodeKey, equals('1'));
      expect(aggregated[0].lineCount, equals(2)); // 1 个主源 + 1 个备用源
      expect(aggregated[0].backupSources.length, equals(1));
      expect(aggregated[0].backupSources.first.url, equals('https://line2.com/1.m3u8'));

      expect(aggregated[1].episodeKey, equals('2'));
      expect(aggregated[1].lineCount, equals(2));
    });
  });

  group('动态 UI Actions 响应式状态机 (HikerUiActions) 测试', () {
    test('正确应用 updateItem, deleteItem 与 addItemAfter', () {
      final initialItems = [
        RuleItem(title: '条目A', extra: {'id': 'item_a'}),
        RuleItem(title: '条目B', extra: {'id': 'item_b'}),
        RuleItem(title: '条目C', extra: {'id': 'item_c'}),
      ];

      // 1. updateItem
      final actions1 = [
        HikerUiAction(
          action: 'updateItem',
          targetId: 'item_b',
          payload: {'title': '条目B (已更新)', 'extra': {'id': 'item_b'}},
        ),
      ];
      final step1 = HikerUiActions.applyActions(initialItems, actions1);
      expect(step1[1].title, equals('条目B (已更新)'));

      // 2. deleteItem
      final actions2 = [
        HikerUiAction(action: 'deleteItem', targetId: 'item_a'),
      ];
      final step2 = HikerUiActions.applyActions(step1, actions2);
      expect(step2.length, equals(2));
      expect(step2[0].title, equals('条目B (已更新)'));

      // 3. addItemAfter
      final actions3 = [
        HikerUiAction(
          action: 'addItemAfter',
          targetId: 'item_c',
          payload: [
            {'title': '条目D', 'extra': {'id': 'item_d'}},
          ],
        ),
      ];
      final step3 = HikerUiActions.applyActions(step2, actions3);
      expect(step3.length, equals(3));
      expect(step3.last.title, equals('条目D'));
    });
  });
}
