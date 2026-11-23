import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Flutter Juyue Template Unpack & Mother Rule Shield Test', () {
    test('1. 生成纯白盒聚阅模板中枢母体规则验证', () {
      final hostRule = RuleImportService.createJuyueTemplateHostRuleForTest();
      expect(hostRule.title, '聚阅');
      expect(hostRule.group, '聚阅');
      expect(hostRule.colType, 'text_1');
      expect(hostRule.findRule!.contains('text_center_1'), true);
      expect(hostRule.findRule!.contains('pic_1'), false); // 绝对不能有 pic_1 避免触发巨幕海报
    });

    test('2. 聚阅子源独立模板插槽代码生成验证', () {
      const code = "var parse = { host: 'https://test.com', '主页': function() { return [{ title: '测试条目', col_type: 'movie_3' }]; } };";
      final findRule = RuleImportService.buildJuyueTemplatedFindRuleForTest(code);
      expect(findRule.startsWith('js:\n'), true);
      expect(findRule.contains('_resolveJuSource'), true);
      expect(findRule.contains("s['主页']"), true);

      final searchRule = RuleImportService.buildJuyueTemplatedSearchRuleForTest(code);
      expect(searchRule.contains("s['搜索']"), true);

      final detailRule = RuleImportService.buildJuyueTemplatedDetailRuleForTest(code, '影视');
      expect(detailRule.contains("s['二级']"), true);
      expect(detailRule.contains('@lazyRule='), true);
    });
  });
}
