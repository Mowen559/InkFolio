import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/market/import/rule_command_classifier.dart';
import 'package:deepcloud_mobile/core/market/import/rule_text_resolver.dart';
import 'package:deepcloud_mobile/core/market/rule_command_splitter.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String _encodeRuleV2(String title, {String type = 'video'}) {
  final jsonMap = {
    'title': title,
    'url': 'https://${title.hashCode.abs()}.example.test',
    'find_rule': 'js:setResult([])',
    'type': type,
    'version': '1',
  };
  final b64 = base64Encode(utf8.encode(jsonEncode(jsonMap)));
  return '￥home_rule_v2￥base64://@$title@$b64';
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempSandboxDir;
  late Database rawDb;
  String? prevPersistentRoot;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempSandboxDir = await Directory.systemTemp.createTemp('dc_multi_short_test_');
    prevPersistentRoot = EngineFileSystemBridge.persistentRootDirectory;
    EngineFileSystemBridge.setPersistentRootDirectory(tempSandboxDir.path);
  });

  tearDownAll(() async {
    HttpOverrides.global = null;
    EngineFileSystemBridge.setPersistentRootDirectory(prevPersistentRoot);
    if (await tempSandboxDir.exists()) {
      await tempSandboxDir.delete(recursive: true);
    }
  });

  setUp(() async {
    rawDb = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(version: 8, onCreate: DatabaseSchemaMigrator.createDB),
    );
    AppDatabase.instance.setDatabaseForTesting(rawDb);
  });

  tearDown(() async {
    HttpOverrides.global = null;
    AppDatabase.instance.setDatabaseForTesting(null);
    await rawDb.close();
  });

  group('多短口令双向配对拆分与预览识别', () {
    const sampleBatch = '''
云6oooole/xxxxxx/yvdh7df9tqr80ki2
小程序：Auete影视（搜索需要过验证）
云6oooole/xxxxxx/ddbo5pfwvlb7eonv
小程序：BV剧院
云6oooole/xxxxxx/0ciym6rceogasxkr
小程序：番茄酱影视
云6oooole/xxxxxx/t0lgbfiebp5ovakh
小程序：快点播（需要过验证）''';

    test('1. 精准拆解「云6oooole + 下行小程序说明」4 组配对且不错位', () {
      final units = RuleCommandSplitter.splitCommandUnits(sampleBatch);
      expect(units.length, 4);
      expect(units[0], contains('yvdh7df9tqr80ki2'));
      expect(units[0], contains('Auete影视'));
      expect(units[1], contains('ddbo5pfwvlb7eonv'));
      expect(units[1], contains('BV剧院'));
      expect(units[2], contains('0ciym6rceogasxkr'));
      expect(units[2], contains('番茄酱影视'));
      expect(units[3], contains('t0lgbfiebp5ovakh'));
      expect(units[3], contains('快点播'));

      expect(RuleCommandClassifier.isRuleCommand(sampleBatch), isTrue);
      expect(RuleCommandClassifier.getRuleKindBadge(sampleBatch), '批量口令 (4条)');
      expect(
        RuleCommandClassifier.extractRuleTitlePreview(sampleBatch),
        'Auete影视（搜索需要过验证） 等 4 个口令',
      );
    });

    test('2. 兼容同行空格并排的多个云短口令与「标题在前+口令在后」格式', () {
      const sameLine = '云6oooole/xxxxxx/aaa111 云6oooole/xxxxxx/bbb222 云5oooole/ccc333';
      final inlineUnits = RuleCommandSplitter.splitCommandUnits(sameLine);
      expect(inlineUnits, [
        '云6oooole/xxxxxx/aaa111',
        '云6oooole/xxxxxx/bbb222',
        '云5oooole/ccc333',
      ]);

      const headerFirst = '''
小程序：规则甲
云6oooole/xxxxxx/id1
小程序：规则乙
云6oooole/xxxxxx/id2''';
      final hUnits = RuleCommandSplitter.splitCommandUnits(headerFirst);
      expect(hUnits.length, 2);
      expect(hUnits[0], contains('规则甲'));
      expect(hUnits[0], contains('id1'));
      expect(hUnits[1], contains('规则乙'));
      expect(hUnits[1], contains('id2'));
    });
  });

  group('多短口令批量解包与局部容错入库', () {
    test('3. 一次导入多条 ￥home_rule_v2￥ 口令 + 损坏条目局部容错', () async {
      final combined = [
        _encodeRuleV2('批量片源A'),
        '￥home_rule_v2￥base64://@失效口令@!!!BROKEN!!!',
        _encodeRuleV2('批量片源B'),
        _encodeRuleV2('批量工具C', type: 'tool'),
      ].join('\n');

      final res = await RuleImportService.instance.parseAndImport(
        combined,
        useAutoGroupRecommendation: true,
      );
      expect(res.success, isTrue, reason: res.message);
      expect(res.rules.map((r) => r.title).toSet(), {'批量片源A', '批量片源B', '批量工具C'});
      expect(res.warnings.length, 1);
      expect(res.warnings.first, contains('失效口令'));

      final all = await AppDatabase.instance.getAllRules();
      expect(all.length, 3);
    });

    test('4. 混合「云短口令 + @import= 子接口」同批导入与桌面端 parser-core.js 验证', () async {
      await AppDatabase.instance.insertOrUpdateRule(HikerRule.fromJson({
        'title': '测试母体',
        'url': 'https://mother.example.test',
        'find_rule': 'js:setResult([])',
      }));

      final mixed = [
        _encodeRuleV2('独立影视X'),
        '扩展条目Y@import=js:// hiker://page/import?rule=测试母体\nwriteFile("hiker://files/rules/mixed_sub.txt", input);',
        _encodeRuleV2('独立影视Z'),
      ].join('\n');

      final res = await RuleImportService.instance.parseAndImport(mixed);
      expect(res.success, isTrue, reason: res.message);
      expect(res.rules.any((r) => r.title == '独立影视X'), isTrue);
      expect(res.rules.any((r) => r.title == '独立影视Z'), isTrue);
      expect(res.rules.any((r) => r.title == '测试母体'), isTrue);

      final desktopCheck = await Process.run(
        'node',
        [
          '-e',
          r'''
const { splitMultiCommandUnits, parseHikerRuleText } = require('./deepcloud-ui/native/runtime/rule-parser/parser-core.js');
(async () => {
  const out1 = splitMultiCommandUnits(process.env.DC_BATCH_1);
  const out2 = splitMultiCommandUnits(process.env.DC_BATCH_2);
  const parsedBatch = await parseHikerRuleText(process.env.DC_BATCH_3);
  console.log(JSON.stringify({ out1, out2, ruleCount: parsedBatch.ruleCount, titles: (parsedBatch.ruleData || []).map(x => x.title) }));
})();
''',
        ],
        workingDirectory: Directory.current.parent.path,
        stdoutEncoding: utf8,
        environment: {
          'DC_BATCH_1': '云6oooole/xxxxxx/a1\n小程序：片源1\n云6oooole/xxxxxx/a2\n小程序：片源2',
          'DC_BATCH_2': '云6oooole/xxxxxx/b1 云6oooole/xxxxxx/b2',
          'DC_BATCH_3': '${_encodeRuleV2('桌面A')}\n${_encodeRuleV2('桌面B')}',
        },
      );
      expect(desktopCheck.exitCode, 0, reason: '${desktopCheck.stderr}');
      final parsed = jsonDecode((desktopCheck.stdout as String).trim()) as Map<String, dynamic>;
      expect(parsed['out1'], ['云6oooole/xxxxxx/a1', '云6oooole/xxxxxx/a2']);
      expect(parsed['out2'], ['云6oooole/xxxxxx/b1', '云6oooole/xxxxxx/b2']);
      expect(parsed['ruleCount'], 2);
      expect(parsed['titles'], ['桌面A', '桌面B']);
    });

    test('5. RuleTextResolver.resolveBatchWithErrors 端到端并行拉取云6口令批量还原全部规则', () async {
      // 直接验证 Splitter -> Resolver 对多条云6口令全量迭代，而不是 firstMatch 截断
      const multi = '''
云6oooole/xxxxxx/id_alpha
小程序：Auete影视
云6oooole/xxxxxx/id_beta
小程序：BV剧院
云6oooole/xxxxxx/id_gamma
小程序：番茄酱影视
云6oooole/xxxxxx/id_delta
小程序：快点播''';
      final resolved = await RuleTextResolver.resolveBatchWithErrors(multi);
      // 即使网络离线，4 条口令必须全部尝试并各自产出带准确标题的错误（证明没有任何一条被 firstMatch 吞掉）
      expect(resolved.errors.length, 4);
      expect(resolved.errors.join('|'), contains('Auete影视'));
      expect(resolved.errors.join('|'), contains('BV剧院'));
      expect(resolved.errors.join('|'), contains('番茄酱影视'));
      expect(resolved.errors.join('|'), contains('快点播'));
    });
  });
}
