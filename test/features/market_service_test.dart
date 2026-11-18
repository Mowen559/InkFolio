import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/market/market_service.dart';

void main() {
  group('MarketService 规则仓库能力测试', () {
    test('MarketRuleItem.fromJson 正确解析 rules-index.json 条目与分类映射', () {
      final item = MarketRuleItem.fromJson({
        'id': 'video:fengye-cinema',
        'name': '枫叶影院',
        'title': '枫叶影院',
        'author': 'WorkBuddy',
        'version': '202611136',
        'category': 'video',
        'description': '枫叶影院影视聚合小程序',
        'ruleUrl': 'https://fastly.jsdelivr.net/gh/cloudcat223/deepcloud-rules@main/rules/video/fengye-cinema/rule.json',
      });

      expect(item.id, 'video:fengye-cinema');
      expect(item.title, '枫叶影院');
      expect(item.author, 'WorkBuddy');
      expect(item.version, '202611136');
      expect(item.category, '影视');
      expect(item.rawCategory, 'video');
      expect(item.ruleUrl, contains('fengye-cinema/rule.json'));
    });

    test('compareVersions 正确比较版本号', () {
      expect(MarketService.compareVersions('202611136', '202611121'), greaterThan(0));
      expect(MarketService.compareVersions('1.2.0', '1.1.9'), greaterThan(0));
      expect(MarketService.compareVersions('10', '10'), 0);
      expect(MarketService.compareVersions('1.0.0', '1.0.1'), lessThan(0));
    });
  });
}
