import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String _encodeRuleV2Command(Map<String, dynamic> ruleMap) {
  final title = ruleMap['title'] ?? '测试';
  final b64 = base64Encode(utf8.encode(jsonEncode(ruleMap)));
  return '海阔视界规则分享，当前分享的是：小程序【$title】\n￥home_rule_v2￥base64://@$title@$b64';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempSandboxDir;
  late Database rawDb;
  String? prevPersistentRoot;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempSandboxDir = await Directory.systemTemp.createTemp('dc_rule_import_test_');
    prevPersistentRoot = EngineFileSystemBridge.persistentRootDirectory;
    EngineFileSystemBridge.setPersistentRootDirectory(tempSandboxDir.path);
  });

  tearDownAll(() async {
    EngineFileSystemBridge.setPersistentRootDirectory(prevPersistentRoot);
    if (await tempSandboxDir.exists()) {
      await tempSandboxDir.delete(recursive: true);
    }
  });

  setUp(() async {
    rawDb = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 8,
        onCreate: DatabaseSchemaMigrator.createDB,
      ),
    );
    AppDatabase.instance.setDatabaseForTesting(rawDb);
  });

  tearDown(() async {
    AppDatabase.instance.setDatabaseForTesting(null);
    await rawDb.close();
  });

  group('多小程序批量无损导入与防撞车验证', () {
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
      expect(
        dbRules.map((r) => r.title).toSet(),
        equals({'批量影院_1', '批量影院_2', '批量影院_3', '批量影院_4', '批量影院_5'}),
      );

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

    test('2. 标准 ￥home_rule_v2￥ 口令导入与损坏口令安全拒绝不污染已有库', () async {
      final cmd1 = _encodeRuleV2Command({'title': '多口令A', 'url': 'https://a.test', 'find_rule': 'js:[]'});
      final cmd2 = _encodeRuleV2Command({'title': '多口令B', 'url': 'https://b.test', 'find_rule': 'js:[]'});
      const broken = '￥home_rule_v2￥base64://@损坏@!!!NOT_VALID_BASE64!!!';

      expect((await RuleImportService.instance.parseAndImport(cmd1)).success, isTrue);
      expect((await RuleImportService.instance.parseAndImport(broken)).success, isFalse);
      expect((await RuleImportService.instance.parseAndImport(cmd2)).success, isTrue);

      final dbRules = await AppDatabase.instance.getAllRules();
      expect(dbRules.map((r) => r.title).toSet(), equals({'多口令A', '多口令B'}));
    });

    test('3. 合集包装容器 (rules 数组 / 对象列表) 完整提取', () async {
      final wrappedPack = jsonEncode({
        'rules': [
          {'title': '合集C', 'url': 'https://c.test', 'find_rule': 'js:[]'},
          {'title': '合集D', 'url': 'https://d.test', 'find_rule': 'js:[]'},
        ],
      });
      final res = await RuleImportService.instance.parseAndImport(wrappedPack);
      expect(res.success, isTrue);
      expect(res.rules.map((r) => r.title).toSet(), equals({'合集C', '合集D'}));
    });
  });

  group('@import= 子接口导入与依赖护栏验证', () {
    test('1. @import= 子接口提取母体名并正确执行母体写入沙箱文件', () async {
      await AppDatabase.instance.insertOrUpdateRule(HikerRule.fromJson({
        'title': '测试母体',
        'url': 'https://mother.test',
        'find_rule': 'js:setResult([])',
      }));

      const importCmd =
          '子源配置Payload@import=js:// hiker://page/import?rule=测试母体\nwriteFile("hiker://files/rules/test_sub.txt", "IMPORTED:" + input);';
      final result = await RuleImportService.instance.parseAndImport(importCmd);
      expect(result.success, isTrue, reason: result.message);

      final writtenFile = File(p.join(tempSandboxDir.path, 'rules', 'test_sub.txt'));
      expect(await writtenFile.exists(), isTrue);
      expect(await writtenFile.readAsString(), equals('IMPORTED:子源配置Payload'));
    });

    test('2. 缺少母体小程序时清晰返回依赖提示，绝不静默假成功', () async {
      const missingMotherCmd =
          r'子源@import=js:$.require("hiker://page/import?rule=不存在的母体")(input)';
      final missingRes = await RuleImportService.instance.parseAndImport(missingMotherCmd);
      expect(missingRes.success, isFalse);
      expect(missingRes.message, contains('不存在的母体'));
    });
  });
}
