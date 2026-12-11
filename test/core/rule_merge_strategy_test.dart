import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/isolate/isolate_warm_pool.dart';
import 'package:deepcloud_mobile/core/market/rule_merge_strategy.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  group('RuleMergeStrategy Tests', () {
    test('Non-destructive merge preserves user custom group and ID', () {
      final existing = HikerRule(
        id: 'rule_fixed_123',
        title: '我的影视源',
        group: '精选VIP',
        url: 'https://old.com',
        findRule: 'old_find_rule',
        version: '1.0.0',
        author: '作者A',
      );

      final incoming = HikerRule(
        id: 'rule_temp_incoming',
        title: '我的影视源',
        group: '默认',
        url: 'https://new.com',
        findRule: 'new_find_rule',
        version: '2.0.0',
        author: '作者B',
      );

      final merged = RuleMergeStrategy.merge(
        incoming: incoming,
        existing: existing,
      );

      expect(merged.id, equals('rule_fixed_123'));
      expect(merged.title, equals('我的影视源'));
      expect(merged.group, equals('精选VIP'), reason: '用户自定义分组必须被保留');
      expect(merged.version, equals('2.0.0'));
      expect(merged.findRule, equals('new_find_rule'));
      expect(merged.url, equals('https://new.com'));
    });

    test('Incoming rule without existing record returns incoming as-is', () {
      final incoming = HikerRule(
        id: 'rule_fresh_999',
        title: '新站点',
        group: '动漫',
        url: 'https://anime.com',
      );

      final merged = RuleMergeStrategy.merge(
        incoming: incoming,
        existing: null,
      );

      expect(merged.id, equals('rule_fresh_999'));
      expect(merged.group, equals('动漫'));
    });

    test('hasDefinitionChanged detects version/script/group updates on same ID and invalidates warm pool generation', () {
      final oldRule = HikerRule(
        id: 'video:rule-author',
        title: '闪剧',
        author: '爱妃',
        version: '1',
        group: 'AI生成',
        url: 'http://110.42.56.152:894/v1/index',
        findRule: "js:\$.require('sj').home()",
      );
      final sameRule = HikerRule(
        id: 'video:rule-author',
        title: '闪剧',
        author: '爱妃',
        version: '1',
        group: 'AI生成',
        url: 'http://110.42.56.152:894/v1/index',
        findRule: "js:\$.require('sj').home()",
      );
      final updatedRule = oldRule.copyWith(version: '2', findRule: "js:\$.require('sj').homeV2()");

      expect(RuleMergeStrategy.hasDefinitionChanged(oldRule, sameRule), isFalse);
      expect(RuleMergeStrategy.hasDefinitionChanged(oldRule, updatedRule), isTrue);

      final beforeGen = HikerIsolateWarmPool.instance.currentGeneration('闪剧');
      HikerIsolateWarmPool.instance.invalidateRule('闪剧');
      final afterGen = HikerIsolateWarmPool.instance.currentGeneration('闪剧');
      expect(afterGen.$2, greaterThan(beforeGen.$2));
    });
  });
}
