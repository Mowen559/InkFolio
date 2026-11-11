import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('云盘君多源引擎配置初始化与语法执行验证', () async {
    final rulesJsonFile = File('../backend/engine-service/src/main/resources/hiker-rules/all_rules.json');
    final rulesList = jsonDecode(rulesJsonFile.readAsStringSync()) as List;
    final yunPanMap = rulesList.firstWhere((r) => r['title'] == '云盘君.简');
    final rule = HikerRule.fromJson(Map<String, dynamic>.from(yunPanMap));

    final engine = HikerJsEngine(rule: rule);

    await engine.initSandbox(
      currentUrl: 'hiker://empty##fypage',
      page: 1,
    );

    final testRun = engine.jsRuntime.evaluate('''
      (function() {
        var path = "hiker://files/rules/LoyDgIk/aliSimpleRules.json";
        deleteFile(path);
        delete global.__moduleCache["configs"];
        delete global.__moduleCache["data"];
        
        var configs = \$.require("configs");
        var useful = configs.getUsefulJson();
        var dataMod = \$.require("data");
        
        var engines = [];
        for (var i = 0; i < useful.length; i++) {
          engines.push({
            name: useful[i].name,
            ruleType: useful[i].ruleType,
            hasFind: typeof useful[i].find === 'string' || typeof useful[i].find === 'function'
          });
        }
        
        return JSON.stringify({
          totalUseful: useful.length,
          fileExistAfterSave: fileExist(path),
          engines: engines.slice(0, 5)
        });
      })()
    ''');

    print('Engine config test result: ${testRun.stringResult}');
    final parsed = jsonDecode(testRun.stringResult) as Map<String, dynamic>;
    expect(parsed['totalUseful'], equals(21));
    expect(parsed['fileExistAfterSave'], isTrue);
  }, timeout: const Timeout(Duration(minutes: 1)));
}
