import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String _encodeRuleV2Command(Map<String, dynamic> ruleMap) {
  final title = ruleMap['title'] ?? '测试';
  final b64 = base64Encode(utf8.encode(jsonEncode(ruleMap)));
  return '海阔视界规则分享，当前分享的是：小程序【$title】\n￥home_rule_v2￥base64://@$title@$b64';
}

String _encodePageRuleCommand(Map<String, dynamic> pageMap, {String? motherTitle}) {
  final b64 = base64Encode(utf8.encode(jsonEncode(pageMap)));
  final header = motherTitle != null ? '海阔视界子页面分享，小程序【$motherTitle】\n' : '';
  return '$header￥page_rule￥base64://${motherTitle != null ? '@$motherTitle@' : ''}$b64';
}

void main() {
  late Directory tempSandboxDir;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempSandboxDir = await Directory.systemTemp.createTemp('dc_rule_import_test_');
  });

  tearDownAll(() async {
    if (await tempSandboxDir.exists()) {
      await tempSandboxDir.delete(recursive: true);
    }
  });

  setUp(() async {
    final existing = await AppDatabase.instance.getAllRules();
    for (final r in existing) {
      await AppDatabase.instance.deleteRule(r.id);
    }
  });

  group('痛点 1 修复：多小程序批量无损导入与防撞车验证', () {
    test('1. 批量导入 5 个无 ID 小程序 JSON 数组，零毫秒撞车覆盖，全部 5 个完整入库', () async {
      final batchJson = jsonEncode([
        for (int i = 1; i <= 5; i++)
          {
            'title': '批量影院_$i',
            'url': 'https://site$i.example.com',
            'find_rule': 'js:setResult([])',
            'version': '1.0',
          },
      ]);

      final result = await RuleImportService.instance.parseAndImport(batchJson);
      expect(result.success, isTrue);
      expect(result.rules.length, equals(5));

      final dbRules = await AppDatabase.instance.getAllRules();
      expect(dbRules.length, equals(5));
      expect(dbRules.map((r) => r.title).toSet(), equals({'批量影院_1', '批量影院_2', '批量影院_3', '批量影院_4', '批量影院_5'}));

      // 再次导入同名小程序更新版本，应幂等覆盖升级而不产生重复条目
      final upgradeRes = await RuleImportService.instance.parseAndImport(jsonEncode({
        'title': '批量影院_3',
        'url': 'https://site3-new.example.com',
        'find_rule': 'js:setResult([])',
        'version': '2.0',
      }));
      expect(upgradeRes.success, isTrue);
      final afterUpgrade = await AppDatabase.instance.getAllRules();
      expect(afterUpgrade.length, equals(5));
      final updated = afterUpgrade.firstWhere((r) => r.title == '批量影院_3');
      expect(updated.version, equals('2.0'));
      expect(updated.url, equals('https://site3-new.example.com'));
    });

    test('2. 一次粘贴 3 条标准 ￥home_rule_v2￥ 口令（含 1 条损坏口令），完整导入 2 条且不中断', () async {
      final cmd1 = _encodeRuleV2Command({'title': '多口令A', 'url': 'https://a.test', 'find_rule': 'js:[]'});
      final cmd2 = _encodeRuleV2Command({'title': '多口令B', 'url': 'https://b.test', 'find_rule': 'js:[]'});
      const broken = '￥home_rule_v2￥base64://@损坏@!!!NOT_VALID_BASE64!!!';

      final combined = '$cmd1\n\n$broken\n\n$cmd2';
      final result = await RuleImportService.instance.parseAndImport(combined);
      expect(result.success, isTrue);
      expect(result.rules.map((r) => r.title).toSet(), equals({'多口令A', '多口令B'}));
      expect(result.warnings, isNotEmpty);

      final dbRules = await AppDatabase.instance.getAllRules();
      expect(dbRules.map((r) => r.title).toSet(), equals({'多口令A', '多口令B'}));
    });

    test('3. 并排 JSON 对象与合集包装容器 (home_rule_list / 含字符串口令数组) 完整提取', () async {
      final sideBySide = '${jsonEncode({'title': '并排A', 'url': 'https://sa.test'})}\n'
          '${jsonEncode({'title': '并排B', 'url': 'https://sb.test'})}';
      final res1 = await RuleImportService.instance.parseAndImport(sideBySide);
      expect(res1.success, isTrue);
      expect(res1.rules.map((r) => r.title).toSet(), equals({'并排A', '并排B'}));

      final wrappedPack = jsonEncode({
        'home_rule_list': [
          {'title': '合集C', 'url': 'https://c.test'},
          _encodeRuleV2Command({'title': '合集嵌套D', 'url': 'https://d.test'}),
        ],
      });
      final res2 = await RuleImportService.instance.parseAndImport(wrappedPack);
      expect(res2.success, isTrue);
      expect(res2.rules.map((r) => r.title).toSet(), equals({'合集C', '合集嵌套D'}));
    });
  });

  group('痛点 2 修复：子口令正确导入主程序全链路验证', () {
    test('1. 乱序混合粘贴（子页面口令在前、主程序在后），两阶段拓扑自动先主后子合并进 pages', () async {
      final subPageCmd = _encodePageRuleCommand(
        {
          'name': '子页·专题',
          'path': 'topic',
          'rule': 'js:setResult([{title:"专题成功"}])',
        },
        motherTitle: '主程序壳',
      );
      final mainCmd = _encodeRuleV2Command({
        'title': '主程序壳',
        'url': 'https://main.test',
        'find_rule': 'js:setResult([])',
        'pages': [
          {'name': '原有子页', 'path': 'origin', 'rule': 'js:setResult([])'},
        ],
      });

      // 故意把子口令放在主程序之前！
      final result = await RuleImportService.instance.parseAndImport('$subPageCmd\n\n$mainCmd');
      expect(result.success, isTrue);
      expect(result.subcommandCount, equals(1));

      final mother = await AppDatabase.instance.getRuleByTitle('主程序壳');
      expect(mother, isNotNull);
      final pages = jsonDecode(mother!.pages!) as List;
      expect(pages.length, equals(2));
      expect(pages.any((p) => p['path'] == 'origin'), isTrue);
      expect(pages.any((p) => p['path'] == 'topic' && p['name'] == '子页·专题'), isTrue);

      // 再次导入同 path 子页面，应覆盖更新而非重复追加
      final updateSubCmd = _encodePageRuleCommand(
        {
          'name': '子页·专题',
          'path': 'topic',
          'rule': 'js:setResult([{title:"专题V2"}])',
        },
        motherTitle: '主程序壳',
      );
      final updateRes = await RuleImportService.instance.parseAndImport(updateSubCmd);
      expect(updateRes.success, isTrue);
      final motherV2 = await AppDatabase.instance.getRuleByTitle('主程序壳');
      final pagesV2 = jsonDecode(motherV2!.pages!) as List;
      expect(pagesV2.length, equals(2));
      final updatedTopic = pagesV2.firstWhere((p) => p['path'] == 'topic');
      expect(updatedTopic['rule'], contains('专题V2'));
    });

    test('2. js_url / file_url 依赖脚本子口令真实落地沙箱文件系统', () async {
      final jsPayload = jsonEncode({
        'path': 'hiker://files/rules/js/my_plugin.js',
        'content': r'$.exports = { ping: function(){ return "pong"; } };',
      });
      final cmd = '￥js_url￥$jsPayload';
      final result = await RuleImportService.instance.parseAndImport(
        cmd,
        ruleFilesDirectory: tempSandboxDir.path,
      );
      expect(result.success, isTrue);
      expect(result.subcommandCount, equals(1));

      final targetFile = EngineFileSystemBridge.resolveHikerFile(
        'hiker://files/rules/js/my_plugin.js',
        ruleFilesDirectory: tempSandboxDir.path,
      );
      expect(targetFile, isNotNull);
      expect(await targetFile!.exists(), isTrue);
      expect(await targetFile.readAsString(), contains('return "pong"'));
    });

    test('3. @import= 子接口提取母体名兼容多种写法，并正确执行母体写入沙箱文件', () async {
      expect(
        RuleSubcommandImporter.extractTargetMotherRule(
          r'$.require("hiker://page/import?rule=模板·Q")(input)',
          '测试源',
        ),
        equals('模板·Q'),
      );
      expect(
        RuleSubcommandImporter.extractTargetMotherRule(
          'var r = getRule("聚阅Pro");',
          '',
        ),
        equals('聚阅Pro'),
      );

      // 写入主程序 + 粘贴一条带母体标识的 @import= 子接口口令，验证 input 注入与真实文件落盘
      await AppDatabase.instance.insertOrUpdateRule(HikerRule.fromJson({
        'title': '测试母体',
        'url': 'https://mother.test',
        'find_rule': 'js:setResult([])',
      }));

      const importCmd =
          '小程序【测试母体】子源配置Payload@import=js:writeFile("hiker://files/rules/test_sub.txt", "IMPORTED:" + input);';
      final result = await RuleImportService.instance.parseAndImport(
        importCmd,
        ruleFilesDirectory: tempSandboxDir.path,
      );
      expect(result.success, isTrue, reason: result.message);
      expect(result.subcommandCount, equals(1));

      final writtenFile = EngineFileSystemBridge.resolveHikerFile(
        'hiker://files/rules/test_sub.txt',
        ruleFilesDirectory: tempSandboxDir.path,
      );
      expect(writtenFile, isNotNull);
      expect(await writtenFile!.exists(), isTrue);
      expect(await writtenFile.readAsString(), equals('IMPORTED:小程序【测试母体】子源配置Payload'));

      // 缺少母体小程序时应清晰给出依赖提示，绝不静默假成功
      const missingMotherCmd =
          '子源@import=js:\$.require("hiker://page/import?rule=不存在的母体")(input)';
      final missingRes = await RuleImportService.instance.parseAndImport(
        missingMotherCmd,
        ruleFilesDirectory: tempSandboxDir.path,
      );
      expect(missingRes.success, isFalse);
      expect(missingRes.message, contains('不存在的母体'));
    });

    test('4. HTML 实体反转义确保 cmd.im 网页剪贴板内容可正常解析 JSON', () {
      const encoded = '{&quot;title&quot;:&quot;实体测试&quot;,&quot;url&quot;:&quot;https://a.com/?x=1&amp;y=2&quot;}';
      final decoded = RuleCloudPasteResolver.decodeHtmlEntities(encoded);
      final parsed = RuleCommandSplitter.tryParseJsonPayload(decoded);
      expect(parsed, isNotNull);
      expect(parsed!.rules.single.title, equals('实体测试'));
      expect(parsed.rules.single.url, equals('https://a.com/?x=1&y=2'));
    });
  });
}
