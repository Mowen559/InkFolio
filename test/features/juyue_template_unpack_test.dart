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

      // 验证包含 import 和 template 核心页面
      final pages = jsonDecode(hostRule.pages!) as List;
      expect(pages.any((p) => p['name'] == 'import'), true);
      expect(pages.any((p) => p['name'] == 'template'), true);
    });

    test('2. 聚阅子源独立模板插槽代码生成验证（零垫片污染与1行热拔插引用）', () {
      const code = "var parse = { host: 'https://test.com', '主页': function() { return [{ title: '测试条目', col_type: 'movie_3' }]; } };";
      final findRule = RuleImportService.buildJuyueTemplatedFindRuleForTest(code);
      expect(findRule, 'js:\$.require("hiker://page/template?rule=聚阅").home();');

      final searchRule = RuleImportService.buildJuyueTemplatedSearchRuleForTest(code);
      expect(searchRule, 'js:\$.require("hiker://page/template?rule=聚阅").search();');

      final detailRule = RuleImportService.buildJuyueTemplatedDetailRuleForTest(code, '影视');
      expect(detailRule, 'js:\$.require("hiker://page/template?rule=聚阅").detail("影视");');
    });

    test('3. 兼容半角¥及带空格的标准口令解析测试（如 ¥home_rule_v2 ¥base64://...）', () async {
      final hostRule = RuleImportService.createJuyueTemplateHostRuleForTest();
      final jsonStr = jsonEncode(hostRule.toMap());
      final b64 = base64Encode(utf8.encode(jsonStr));
      
      // 模拟图1中用户复制的真实口令形态：半角¥、空格、前缀说明
      final rawToken = '海阔视界规则分享，当前分享的是：小程序【聚阅】\n¥home_rule_v2 ¥base64://@聚阅@$b64';
      
      expect(RuleImportService.instance.isRuleCommand(rawToken), isTrue);
      expect(RuleImportService.instance.getRuleKindBadge(rawToken), '标准小程序 V2');
      expect(RuleImportService.instance.extractRuleTitlePreview(rawToken), '聚阅');

      final parsed = await RuleImportService.instance.resolveRulesFromText(rawToken);
      expect(parsed.length, 1);
      expect(parsed.first.title, '聚阅');
      expect(parsed.first.group, '聚阅');
    });
  });
}
