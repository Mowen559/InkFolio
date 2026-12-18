import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/market/import/rule_command_classifier.dart';
import 'package:deepcloud_mobile/core/market/import/rule_interface_importer.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/core/market/rule_subcommand_importer.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('RuleImportService JSON 防劫持与 @import= 转义母体名清洗回归测试', () {
    test('内嵌 @import= 与转义 rule=歌词适配 的完整规则 JSON 不得被劫持为子接口', () async {
      final jsonPayload = jsonEncode({
        'title': '歌词适配_防劫持测试',
        'author': 'Tester',
        'version': '1',
        'url': 'hiker://empty',
        'col_type': 'movie_3',
        'find_rule':
            'js:var d=[]; var cmd="扩展@import=js:\\"hiker://page/import?rule=歌词适配_防劫持测试\\\\\\"\\""; setResult(d);',
      });

      expect(RuleCommandClassifier.getRuleKindBadge(jsonPayload), equals('JSON 规则'));
      final res = await RuleImportService.instance.parseAndImport(jsonPayload);
      expect(res.success, isTrue, reason: '完整规则 JSON 不应误报母体缺失: ${res.message}');
      expect(res.rules.any((r) => r.title == '歌词适配_防劫持测试'), isTrue);
    });

    test('主程序口令 ￥home_rule_v2￥ 包裹 JSON 时同样不被内部 @import= 劫持', () async {
      final innerJson = jsonEncode({
        'title': '主程序口令内嵌import测试',
        'author': 'Tester',
        'version': '2',
        'url': 'hiker://empty',
        'find_rule': 'js:var s="子项@import=js:hiker://page/import?rule=不存在母体"; setResult([]);',
      });
      final cmd = '海阔视界，当前分享的是：小程序￥home_rule_v2￥$innerJson';

      final res = await RuleImportService.instance.parseAndImport(cmd);
      expect(res.success, isTrue, reason: '带 home_rule_v2 标签的主程序不应走子接口导入: ${res.message}');
      expect(res.rules.any((r) => r.title == '主程序口令内嵌import测试'), isTrue);
    });

    test('提取真实 @import= 子口令中的母体名时自动剔除 JSON 转义反斜杠', () {
      const escapedCode =
          r'''"hiker://page/import?rule=歌词适配\\\"+"#ext"''';
      expect(
        RuleInterfaceImporter.extractTargetRuleForTest(escapedCode, '音乐接口'),
        equals('歌词适配'),
      );
      expect(
        RuleSubcommandImporter.extractTargetMotherRule(escapedCode, '音乐接口'),
        equals('歌词适配'),
      );

      const escapedFnCode = r'''fetch(getRule(\"歌词适配\"))''';
      expect(
        RuleInterfaceImporter.extractTargetRuleForTest(escapedFnCode, ''),
        equals('歌词适配'),
      );
      expect(
        RuleSubcommandImporter.extractTargetMotherRule(escapedFnCode, ''),
        equals('歌词适配'),
      );
    });
  });
}
