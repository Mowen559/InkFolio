import 'dart:convert';
import 'dart:io';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/database/database_schema_migrator.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_system_bridge.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/crypto/hiker_crypto_algorithms.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/core/market/rule_key_vault_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempSandboxDir;
  late Database rawDb;
  String? prevPersistentRoot;

  const spiderToken =
      '云口令：蜘蛛🕷️￥SoNKdfN97Cfr1F2xtjfaBvhqZpnPtNFGfB9iD4JcYH1rySCox2keFlJnMyqDuRvCR￥短剧星球[优](云剪贴板6)@import=js:writeFile("hiker://files/zz_clip.txt",input);"hiker://page/zimp?rule=蜘蛛🕷️";';

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempSandboxDir = await Directory.systemTemp.createTemp('dc_auto_import_test_');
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

  test('1. 缺少母体「蜘蛛🕷️」时阻断导入并明确提示依赖', () async {
    final res = await RuleImportService.instance.parseAndImport(
      spiderToken,
      ruleFilesDirectory: tempSandboxDir.path,
    );
    expect(res.success, isFalse);
    expect(res.message, contains('蜘蛛🕷️'));
  });

  test('2. 蜘蛛同款 @import=js:writeFile(...);"hiker://page/zimp?rule=蜘蛛🕷️"; 写文件不被 import 子页抢占且保留跳转路由', () async {
    await AppDatabase.instance.insertOrUpdateRule(
      HikerRule.fromJson({
        'title': '蜘蛛🕷️',
        'url': 'hiker://empty',
        'find_rule': 'js:setResult([])',
        'pages': jsonEncode([
          {
            'name': 'import',
            'path': 'import',
            'rule': r'js:$.exports = function() { throw new Error("should not hijack explicit importCode"); };',
          },
          {
            'name': '云口令导入',
            'path': 'zimp',
            'rule': 'js:setResult([{title: readFile("hiker://files/zz_clip.txt"), url: "hiker://empty"}]);',
          },
        ]),
      }),
    );

    final res = await RuleImportService.instance.parseAndImport(
      spiderToken,
      ruleFilesDirectory: tempSandboxDir.path,
    );
    expect(res.success, isTrue, reason: res.message);
    expect(res.targetPageUrl, equals('hiker://page/zimp?rule=蜘蛛🕷️'));
    expect(res.rules.first.title, equals('蜘蛛🕷️'));

    final clipFile = File(p.join(tempSandboxDir.path, 'zz_clip.txt'));
    expect(await clipFile.exists(), isTrue);
    expect(
      await clipFile.readAsString(),
      equals('云口令：蜘蛛🕷️￥SoNKdfN97Cfr1F2xtjfaBvhqZpnPtNFGfB9iD4JcYH1rySCox2keFlJnMyqDuRvCR￥短剧星球[优](云剪贴板6)'),
    );
  });

  test('3. 多行前缀取最后一行作 input、兼容 .js: 前缀、支持无母体独立口令执行', () async {
    const standaloneCmd =
        '云口令，复制整条口令打开软件即可导入\nhttps://example.test/plugin.js@import=.js:writeFile("hiker://files/cache/standalone.txt", input)';
    expect(RuleImportService.instance.isRuleCommand(standaloneCmd), isTrue);

    final res = await RuleImportService.instance.parseAndImport(
      standaloneCmd,
      ruleFilesDirectory: tempSandboxDir.path,
    );
    expect(res.success, isTrue, reason: res.message);

    final written = File(p.join(tempSandboxDir.path, 'cache', 'standalone.txt'));
    expect(await written.exists(), isTrue);
    expect(await written.readAsString(), equals('https://example.test/plugin.js'));
  });

  test('4. 返回值分发对齐原生海阔：error: 失败、toast:// 轻提示、x5:// 页面与规则文本递归导入', () async {
    final errRes = await RuleImportService.instance.parseAndImport(
      '测试载荷@import=js:"error:签名校验未通过"',
      ruleFilesDirectory: tempSandboxDir.path,
    );
    expect(errRes.success, isFalse);
    expect(errRes.message, contains('签名校验未通过'));

    final toastRes = await RuleImportService.instance.parseAndImport(
      '测试载荷@import=js:"toast://%E5%B7%B2%E6%9B%B4%E6%96%B0%E9%85%8D%E7%BD%AE"',
      ruleFilesDirectory: tempSandboxDir.path,
    );
    expect(toastRes.success, isTrue);
    expect(toastRes.rules, isEmpty);
    expect(toastRes.message, equals('已更新配置'));

    final x5Res = await RuleImportService.instance.parseAndImport(
      '测试载荷@import=js:"x5://https://example.com/guide"',
      ruleFilesDirectory: tempSandboxDir.path,
    );
    expect(x5Res.success, isTrue);
    expect(x5Res.targetPageUrl, equals('x5://https://example.com/guide'));

    final nestedRuleJson = jsonEncode({
      'title': '递归导入测试规则',
      'url': 'https://nested.example.test',
      'find_rule': 'js:setResult([])',
    });
    final nestedCmd = '测试载荷@import=js:${jsonEncode('￥home_rule￥$nestedRuleJson')}';
    final nestedRes = await RuleImportService.instance.parseAndImport(
      nestedCmd,
      ruleFilesDirectory: tempSandboxDir.path,
    );
    expect(nestedRes.success, isTrue, reason: nestedRes.message);
    expect(nestedRes.rules.any((r) => r.title == '递归导入测试规则'), isTrue);
    expect(await AppDatabase.instance.getRuleByTitle('递归导入测试规则'), isNotNull);
  });

  test('5. evalPrivateJS 不被前置占位遮蔽，且 @import 写文件后子页 zimp 可在隔离 Worker 中解密并读取剪切板', () async {
    final encryptedPreRuleHelper = HikerCryptoAlgorithms.hikerAesEncode(
      'hk6666666109',
      'global.__zimpDecodeMarker = "DECODED_OK"; function decodeClipToken(raw) { return raw.indexOf("￥") !== -1 ? "PARSED_TOKEN" : "NO_TOKEN"; }',
    );
    final encryptedSubpageExpr = HikerCryptoAlgorithms.hikerAesEncode(
      '1234567890kkkk',
      'var __subEvalOk = "PRIVATE_SUB_OK"; __subEvalOk;',
    );

    final motherRule = HikerRule.fromJson({
      'title': '蜘蛛测试母体',
      'url': 'hiker://empty',
      'preRule': 'js:evalPrivateJS("$encryptedPreRuleHelper");',
      'find_rule': 'js:setResult([])',
      'pages': jsonEncode([
        {
          'name': '导入站点',
          'path': 'zimp',
          'rule': '''js:
var fileClip = readFile("hiker://files/zz_clip.txt");
var clipDirect = getClipboard();
var clipCopy = getCopy();
var subPriv = evalPrivateJS("$encryptedSubpageExpr");
var decoded = typeof decodeClipToken === "function" ? decodeClipToken(fileClip) : "MISSING_HELPER";
setResult([{
  title: [decoded, global.__zimpDecodeMarker || "NO_MARKER", String(subPriv), clipDirect, clipCopy].join("|"),
  url: "hiker://empty"
}]);''',
        },
      ]),
    });
    await AppDatabase.instance.insertOrUpdateRule(motherRule);

    const cmd =
        '云口令：蜘蛛测试母体￥SoNKdfN97Cfr1F2xtjfaBvhqZpnPtNFGfB9iD4JcYH1rySCox2keFlJnMyqDuRvCR￥测试(云剪贴板6)@import=js:writeFile("hiker://files/zz_clip.txt",input);"hiker://page/zimp?rule=蜘蛛测试母体";';
    final importRes = await RuleImportService.instance.parseAndImport(
      cmd,
      ruleFilesDirectory: tempSandboxDir.path,
    );
    expect(importRes.success, isTrue, reason: importRes.message);
    expect(importRes.targetPageUrl, equals('hiker://page/zimp?rule=蜘蛛测试母体'));

    EngineSystemBridge.setClipboardCache('CLIP_BRIDGE_OK');
    final items = await HikerIsolateRunner.execute(
      rule: motherRule,
      currentUrl: importRes.targetPageUrl!,
      input: importRes.targetPageUrl!,
      codeToExecute: jsonDecode(motherRule.pages!)[0]['rule'] as String,
    );
    expect(items, isNotEmpty);
    expect(
      items.first.title,
      equals('PARSED_TOKEN|DECODED_OK|PRIVATE_SUB_OK|CLIP_BRIDGE_OK|CLIP_BRIDGE_OK'),
    );
  });

  test('6. 预热池 Worker 复用时刷新 evalPrivateJS 动态密钥且命名 setPrivateJS 仍可用', () async {
    const customVaultKey = 'CustomWarmVaultKey99';
    final encryptedWithWarmKey = HikerCryptoAlgorithms.hikerAesEncode(
      customVaultKey,
      'global.__warmKeyHit = "WARM_OK"; "WARM_OK";',
    );
    final warmRule = HikerRule.fromJson({
      'title': '热池密钥测试规则',
      'url': 'hiker://empty',
      'find_rule': 'js:setResult([{ title: String(evalPrivateJS("$encryptedWithWarmKey")), url: "hiker://empty" }])',
    });
    await AppDatabase.instance.insertOrUpdateRule(warmRule);
    HikerIsolateRunner.invalidateRulePool(warmRule.title);

    // 首次执行写入温热池（此时密钥尚未加入 RuleKeyVaultService）
    final firstItems = await HikerIsolateRunner.execute(
      rule: warmRule,
      currentUrl: 'hiker://empty',
    );
    expect(firstItems.first.title, equals('null'));

    // 动态补充密钥后复用同一温热 Worker，并校验命名 setPrivateJS + setClipboard 跨 Isolate 回传
    RuleKeyVaultService.instance.updateEvalPrivateKeys([customVaultKey]);
    final runner = HikerIsolateRunner.acquire(rule: warmRule);
    try {
      await runner.initSandbox(currentUrl: 'hiker://empty');
      final secondItems = await runner.executeCode('''js:
setPrivateJS("named_snippet", "12 + 30");
setClip("FROM_WORKER");
var namedVal = evalPrivateJS("named_snippet");
var warmVal = evalPrivateJS("$encryptedWithWarmKey");
setResult([{ title: [warmVal, namedVal, getClip(), getClipText()].join("|"), url: "hiker://empty" }]);
''');
      expect(secondItems, isNotEmpty);
      expect(secondItems.first.title, equals('WARM_OK|42|FROM_WORKER|FROM_WORKER'));
      expect(EngineSystemBridge.clipboardCache, equals('FROM_WORKER'));
    } finally {
      runner.recycleOrDispose();
      HikerIsolateRunner.invalidateRulePool(warmRule.title);
    }
  });

  test('7. getCryptoJS() 局部赋值不覆写全局 CryptoJS、parsePaste 剥离多行及 getContent 且支持双参 evalPrivateJS', () async {
    final encryptedLocalAccessor = HikerCryptoAlgorithms.hikerAesEncode(
      'hk6666666109',
      'localSecretVal + "|OK"',
    );
    final compatRule = HikerRule.fromJson({
      'title': '蜘蛛兼容加固测试',
      'url': 'hiker://empty',
      'find_rule': '''js:
function runCheck() {
  var CryptoJS = eval(getCryptoJS());
  var hash = CryptoJS ? CryptoJS.MD5("abc").toString().slice(0, 6) : "BROKEN";
  var localSecretVal = "LEXICAL";
  var twoArg = evalPrivateJS("$encryptedLocalAccessor", function(c) { return eval(c); });
  var fetchedUrl = "";
  var origFetch = global.fetch;
  global.fetch = function(u, opt) {
    fetchedUrl = u + "|" + (opt && opt.headers ? opt.headers.Referer : "");
    return JSON.stringify({ data: "PASTE_OK" });
  };
  var pasteRes = parsePaste("https://pasteme.tyrantg.com/api/getContent/demoId\\n短剧星球[优](云剪贴板6)");
  global.fetch = origFetch;
  return [hash, String(twoArg), pasteRes, fetchedUrl].join("::");
}
setResult([{ title: runCheck(), url: "hiker://empty" }]);
''',
    });
    await AppDatabase.instance.insertOrUpdateRule(compatRule);
    final items = await HikerIsolateRunner.execute(
      rule: compatRule,
      currentUrl: 'hiker://empty',
    );
    expect(items, isNotEmpty);
    expect(
      items.first.title,
      equals('900150::LEXICAL|OK::PASTE_OK::https://pasteme.tyrantg.com/api/getContent/demoId|https://pasteme.tyrantg.com/'),
    );
  });
}
