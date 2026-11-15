import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/episode_cluster.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  group('播放器剧集列表聚类与当前集索引提取测试', () {
    test('1. 按线路边界精准截取当前集所属剧集列表并计算 initialIndex', () {
      final items = [
        RuleItem(title: '剧名：测试大剧', url: 'hiker://empty', colType: ArticleColType.pic1Card),
        RuleItem(title: '线路一 (蓝光)', url: 'hiker://empty', colType: ArticleColType.text1),
        RuleItem(title: '1', url: 'https://a.com/1@lazyRule=.js:input', colType: ArticleColType.text3),
        RuleItem(title: '2', url: 'https://a.com/2@lazyRule=.js:input', colType: ArticleColType.text3),
        RuleItem(title: '3', url: 'https://a.com/3@lazyRule=.js:input', colType: ArticleColType.text3),
        RuleItem(title: '线路二 (备用)', url: 'hiker://empty', colType: ArticleColType.text1),
        RuleItem(title: '1', url: 'https://b.com/1@lazyRule=.js:input', colType: ArticleColType.text3),
        RuleItem(title: '2', url: 'https://b.com/2@lazyRule=.js:input', colType: ArticleColType.text3),
      ];

      final playlist = EpisodeCluster.buildPlayerPlaylist(items, items[3]);
      expect(playlist.episodes.length, equals(3));
      expect(playlist.initialIndex, equals(1));
      expect(playlist.episodes[0]['title'], equals('1'));
      expect(playlist.episodes[1]['url'], equals('https://a.com/2@lazyRule=.js:input'));
      expect(playlist.episodes[2]['title'], equals('3'));
    });

    test('2. 兼容无 @ 的 lazyRule= 及过滤非选集功能按钮', () {
      final items = [
        RuleItem(title: '搜索', url: 'https://a.com/search@lazyRule=.js:input', colType: ArticleColType.flexButton),
        RuleItem(title: '第01集', url: 'https://a.com/ep1;lazyRule=.js:input', colType: ArticleColType.flexButton),
        RuleItem(title: '第02集', url: 'https://a.com/ep2;lazyRule=.js:input', colType: ArticleColType.flexButton),
      ];

      final playlist = EpisodeCluster.buildPlayerPlaylist(items, items[1]);
      expect(playlist.episodes.length, equals(2));
      expect(playlist.initialIndex, equals(0));
      expect(playlist.episodes.map((e) => e['title']), equals(['第01集', '第02集']));
    });
  });
}
