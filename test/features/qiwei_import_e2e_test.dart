import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/builtin_meta_templates.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test('云5聚阅子接口口令端到端导入与模板化执行', () async {
    const rawCommand = '云口令：聚阅接口￥tDzTCJIRqpriCxKi/BkDgA==￥七味网⚓🐹(云5)@import=js:\$.require("hiker://page/import?rule=聚阅");';

    // 1. 导入口令
    final result = await RuleImportService.instance.parseAndImport(rawCommand);
    expect(result.success, isTrue, reason: result.message);
    expect(result.rules, isNotEmpty);

    final importedRule = result.rules.first;
    expect(importedRule.title, '聚阅 · 七味网⚓🐹');
    expect(importedRule.group, '聚阅');
    expect(importedRule.findRule, contains('hiker://page/template?rule=聚阅'));

    // 2. 注册模板元规则
    final hostRule = RuleImportService.createJuyueTemplateHostRuleForTest();
    BuiltinMetaTemplateRegistry.instance.registerTemplate(hostRule);

    // 3. 运行主页
    final engine = HikerJsEngine(rule: importedRule);
    await engine.initSandbox(currentUrl: importedRule.url, page: 1);
    final homeItems = await engine.executeHome();

    expect(homeItems, isNotEmpty);
    print('Home items count: ${homeItems.length}, first item: ${homeItems.first.title}');
  });
}
