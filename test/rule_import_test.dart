import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/market/rule_command_splitter.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/core/market/rule_share_service.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class _AllowAllHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    return super.createHttpClient(context)
      ..badCertificateCallback = (cert, host, port) => true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  setUpAll(() {
    HttpOverrides.global = _AllowAllHttpOverrides();
  });

  test('测试真实生成海阔官方通用短口令并立即回环导入', () async {
    final sample = HikerRule(
      id: 'test_share_1',
      title: '短口令回环测试规则',
      author: 'Tester',
      version: '1',
      url: 'hiker://empty##test',
      colType: 'movie_3',
    );

    final shareRes = await RuleShareService.instance.generateShortCommand(sample);
    expect(shareRes.isCloudShort, isTrue);
    expect(shareRes.provider, equals(CloudPasteProvider.pasteMe));
    expect(shareRes.command, startsWith('云6oooole/xxxxxx/'));
    expect(shareRes.command, contains('\n小程序：短口令回环测试规则'));
    expect(shareRes.command.contains('￥'), isFalse, reason: '必须彻底去除【】￥前缀');

    final importRes = await RuleImportService.instance.parseAndImport(shareRes.command);
    expect(importRes.success, isTrue, reason: '生成的官方短口令必须能被成功识别导入: ${importRes.message}');
    expect(importRes.rules.isNotEmpty, isTrue);
    expect(importRes.rules.first.title, '短口令回环测试规则');
  });

  test('测试海阔云口令云60000le解析与多层解包', () async {
    const cloudCode = '云60000le/xxxxxx/9mhfkp1r8buk68ao';
    final rules = await RuleImportService.instance.resolveRulesFromText(cloudCode);
    expect(rules.isNotEmpty, true);
    final firstRule = rules.first;
    expect(firstRule.title, '影视聚合');
    expect(firstRule.author.contains('海豚'), true);
    expect(firstRule.colType, 'movie_3');
  });

  test('测试直接标准分享口令 ￥home_rule_v2￥base64://@标题@... 解包', () async {
    const rawPayload = '海阔视界规则分享，当前分享的是：小程序￥home_rule_v2￥base64://@测试规则@eyJsYXN0X2NoYXB0ZXJfcnVsZSI6IiIsInRpdGxlIjoi5rWL6K+V5b2x6KeGIiwiYXV0aG9yIjoi5rW36LGaIiwidXJsIjoiaGlrZXI6Ly9lbXB0eSIsInZlcnNpb24iOiIxLjAuMCIsImNvbF90eXBlIjoibW92aWVfMyJ9';
    final rules = await RuleImportService.instance.resolveRulesFromText(rawPayload);
    expect(rules.isNotEmpty, true);
    expect(rules.first.title, '测试影视');
  });

  test('测试合集包批量解析', () async {
    const jsonArray = '[{"title": "规则1", "url": "hiker://1"}, {"title": "规则2", "url": "hiker://2"}]';
    final rules = await RuleImportService.instance.resolveRulesFromText(jsonArray);
    expect(rules.length, 2);
    expect(rules[0].title, '规则1');
    expect(rules[1].title, '规则2');
  });

  test('测试导入带 type 字段的规则入库自愈与落库 (如鸡语2)', () async {
    final ruleWithToolType = HikerRule(
      id: 'test_tool_1',
      title: '鸡语2_测试入库',
      author: 'dalao',
      version: '7',
      url: 'hiker://empty',
      colType: 'movie_3',
      type: 'tool',
      findRule: "var 网站 = 'https://api7.gljlw.com/miyu/';",
    );

    final res = await AppDatabase.instance.insertOrUpdateRule(ruleWithToolType);
    expect(res > 0, true);

    final query = await AppDatabase.instance.getRuleByTitle('鸡语2_测试入库');
    expect(query != null, true);
    expect(query?.title, '鸡语2_测试入库');
    expect(query?.type, 'tool');
  });

  test('回归测试：700KB+ 超大单条 ￥home_rule_v2￥ 口令与多 Base64 拆分零栈溢出', () async {
    final hugeScript = List.filled(500000, 'a').join();
    final jsonPayload = jsonEncode({
      'title': '超大规则生成器回归',
      'author': 'Tester',
      'url': 'hiker://empty##test',
      'version': 66,
      'col_type': 'text_1',
      'find_rule': 'js:// $hugeScript',
    });
    final token =
        '海阔视界规则分享，当前分享的是：小程序￥home_rule_v2￥base64://@超大规则生成器回归@${base64Encode(utf8.encode(jsonPayload))}';
    expect(token.length, greaterThan(650000));

    final units = RuleCommandSplitter.splitCommandUnits(token);
    expect(units.length, 1);

    final rules = await RuleImportService.instance.resolveRulesFromText(token);
    expect(rules.length, 1);
    expect(rules.first.title, '超大规则生成器回归');

    final b1 = base64Encode(utf8.encode('{"title":"R1","url":"hiker://1"}'));
    final b2 = base64Encode(utf8.encode('{"title":"R2","url":"hiker://2"}'));
    final multiUnits = RuleCommandSplitter.splitCommandUnits('BASE64://@R1@$b1 Rule://@R2@$b2');
    expect(multiUnits.length, 2);
  });

  test('回归测试：QuarkPRO 占用 Quark.简 历史哈希 ID 时导入原版 Quark.简 不应合并覆盖而应双存', () async {
    final sharedHashId = HikerRule.generateStableId('Quark.简');
    final existingPro = HikerRule(
      id: sharedHashId,
      title: 'QuarkPRO',
      author: 'DeepCloud',
      version: '35',
      url: 'deepapp://quark-admin',
      type: 'deep_app',
      sourceJson: jsonEncode({
        'kind': 'DeepApp',
        'schemaVersion': '1.0',
        'engine': 'deep-dsl-v1',
        'app': {'id': 'quark-admin', 'name': 'QuarkPRO', 'version': 35, 'entryPage': 'shareBrowser'},
        'pages': {'shareBrowser': {'root': {'id': 'r', 'type': 'Page'}}},
      }),
    );
    await AppDatabase.instance.insertOrUpdateRulesBatch([existingPro]);

    final hikerPayload = jsonEncode({
      'title': 'Quark.简',
      'author': '@LoyDgIk',
      'version': 30,
      'url': 'hiker://empty',
      'col_type': 'movie_1_vertical_pic',
      'find_rule': 'js: setResult([]);',
    });
    final token = 'base64://@Quark.简@${base64Encode(utf8.encode(hikerPayload))}';
    final res = await RuleImportService.instance.parseAndImport(token);

    expect(res.success, isTrue);
    expect(res.rules.length, 1);
    expect(res.rules.first.title, 'Quark.简');
    expect(res.rules.first.isDeepApp, isFalse);

    final proInDb = await AppDatabase.instance.getRuleByTitle('QuarkPRO');
    final hikerInDb = await AppDatabase.instance.getRuleByTitle('Quark.简');
    expect(proInDb?.id, sharedHashId);
    expect(hikerInDb?.id, '${sharedHashId}_hiker');
    expect(hikerInDb?.isDeepApp, isFalse);
  });
}
