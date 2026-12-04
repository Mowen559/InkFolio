import 'package:deepcloud_mobile/core/market/market_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MarketService.findInstalledRule & isRuleUpdateAvailable', () {
    test('matches renamed rule by slug ID when title changes', () {
      final installed = HikerRule(
        id: 'ysc-vod-matrix',
        title: '影视仓多源直连矩阵',
        version: '3',
        url: 'hiker://empty',
        findRule: '',
      );
      final installedMap = {installed.title: installed};

      final remoteItem = MarketRuleItem(
        id: 'video:ysc-vod-matrix',
        title: '影仓',
        author: 'Lightconer & DeepCloud',
        version: '4',
        category: 'video',
        description: '多源直连聚合影视',
        icon: '',
        ruleUrl: 'https://example.com/rule.json',
      );

      final matched = MarketService.findInstalledRule(remoteItem, installedMap);
      expect(matched, isNotNull);
      expect(matched!.id, 'ysc-vod-matrix');
      expect(
        MarketService.isRuleUpdateAvailable(
          remoteItem,
          installedMap: installedMap,
          installedInterfaces: const {},
        ),
        isTrue,
      );
    });

    test('falls back to title match when rule_id differs', () {
      final installed = HikerRule(
        id: 'custom_local_123',
        title: '测试规则',
        version: '1',
        url: 'hiker://empty',
        findRule: '',
      );
      final installedMap = {installed.title: installed};

      final remoteItem = MarketRuleItem(
        id: 'video:test-rule',
        title: '测试规则',
        author: '社区',
        version: '2',
        category: 'video',
        description: '',
        icon: '',
        ruleUrl: 'https://example.com/rule.json',
      );

      expect(MarketService.findInstalledRule(remoteItem, installedMap), installed);
      expect(
        MarketService.isRuleUpdateAvailable(
          remoteItem,
          installedMap: installedMap,
          installedInterfaces: const {},
        ),
        isTrue,
      );
    });
  });
}
