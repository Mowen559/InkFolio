import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_crypto_bridge.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('海阔大型生态与聚阅规则运行时体系完整测试', () {
    test('1. 验证规则配置 initConfig 持久化落库与沙箱重建后的无感再水化', () async {
      final testDb = await databaseFactory.openDatabase(inMemoryDatabasePath);
      AppDatabase.instance.setDatabaseForTesting(testDb);

      await testDb.execute('''
        CREATE TABLE IF NOT EXISTS hk_storage (
          storage_key TEXT PRIMARY KEY,
          storage_value TEXT,
          update_time INTEGER
        )
      ''');

      final rule = HikerRule(
        id: 'rule_jiyue_test',
        title: '聚阅测试版',
        url: 'hiker://empty##fypage',
        findRule: 'var d = []; setResult(d);',
      );

      // 1.1 初始化引擎并模拟 JS 执行 initConfig
      final engine1 = HikerJsEngine(rule: rule);
      await engine1.initSandbox(currentUrl: rule.url);

      engine1.jsRuntime.evaluate("""
        initConfig({
          '聚阅': 'https://cnb.cool/test/SrcJu.js',
          'version': 12
        });
      """);

      // 等待异步落库
      await Future.delayed(const Duration(milliseconds: 100));

      // 验证 AppDatabase 中已持久化保存配置
      final savedCfg = await AppDatabase.instance.getRuleConfig(rule.title);
      expect(savedCfg['聚阅'], 'https://cnb.cool/test/SrcJu.js');
      expect(savedCfg['version'], 12);
      engine1.dispose();

      // 1.2 模拟用户重启或二次打开页面，创建全新沙箱实例
      final engine2 = HikerJsEngine(rule: rule);
      await engine2.initSandbox(currentUrl: rule.url);

      // 验证新沙箱实例自动水化了 global.config
      final checkCfg = engine2.jsRuntime.evaluate("global.config['聚阅']");
      expect(checkCfg.stringResult, 'https://cnb.cool/test/SrcJu.js');
      engine2.dispose();

      await testDb.close();
      AppDatabase.instance.setDatabaseForTesting(null);
    });

    test('2. 验证全局单例 defaultPublicItemHandler 跨沙箱与页面无缝共享', () async {
      HikerStorageBridge.clearMemoryCache();

      // 模拟一个页面写入 PublicItem
      HikerStorageBridge.defaultPublicItemHandler('set', '聚阅', 'https://cnb.cool/share/SrcJu.js');

      // 验证无论哪个沙箱均可秒级读取到该公共变量
      final readBack = HikerStorageBridge.defaultPublicItemHandler('get', '聚阅', '');
      expect(readBack, 'https://cnb.cool/share/SrcJu.js');

      // 验证未传 publicItemHandler 的 HikerJsEngine 也会自动接管
      final rule = HikerRule(id: 'r1', title: '搜索规则', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: rule.url);

      final evalPublic = engine.jsRuntime.evaluate("getPublicItem('聚阅', '')");
      expect(evalPublic.stringResult, 'https://cnb.cool/share/SrcJu.js');
      engine.dispose();
    });

    test('3. 验证网络模块加载对非法纯文本与代理报错 (如 Invalid input.) 的防污染拦截', () async {
      final rule = HikerRule(id: 'r2', title: '测试脏响应', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: rule.url);

      // 验证通过 require 网络非法内容时被拦截为 dummy module 绝不崩溃抛错
      final res = engine.jsRuntime.evaluate("""
        (function() {
          try {
            var dummy = require('https://invalid.test/fake.js');
            return typeof dummy;
          } catch(e) {
            return 'FAIL: ' + e;
          }
        })()
      """);
      expect(res.stringResult, 'function');
      engine.dispose();
    });

    test('4. 验证选择主页源插件默认兜底为原生组件以保障 showSelectOptions 正常执行', () async {
      final rule = HikerRule(id: 'r3', title: '切源规则', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: rule.url);

      // 验证未设置时自动兜底为'原生组件'
      final fallbackPlugin = engine.jsRuntime.evaluate("getItem('选择主页源插件')");
      expect(fallbackPlugin.stringResult, '原生组件');
      engine.dispose();
    });

    test('5. 真实聚阅生态脚本加载与 yiji() 完整运行全链路验证', () async {
      final assetDir = 'D:/deepcloud/deepcloud/deepcloud-ui/native/hiker-js-core/assets';
      final srcJuFile = File('$assetDir/SrcJu.js');
      if (!srcJuFile.existsSync()) {
        print('跳过真实文件测试: 宿主未找到本地 SrcJu.js 资产包');
        return;
      }

      final fileUri = 'file:///' + assetDir.replaceAll('\\\\', '/') + '/SrcJu.js';
      final rule = HikerRule(
        id: 'real_jiyue',
        title: '真实聚阅',
        url: 'hiker://empty##fypage',
        findRule: '''js:
          require('$fileUri');
          yiji();
        ''',
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: rule.url, page: 1);

      // 预置配置
      engine.jsRuntime.evaluate("""
        initConfig({
          '聚阅': '$fileUri'
        });
      """);

      final items = await engine.executeHome();
      expect(items.isNotEmpty, isTrue);
      // 确认主页成功解析出了菜单项而不是只有一行报错
      expect(items.any((it) => it.title.contains('切源')), isTrue);
      expect(items.any((it) => it.title.contains('管理')), isTrue);
      expect(items.any((it) => it.title.contains('⚠️ 规则执行异常')), isFalse);

      engine.dispose();
    });

    test('6. 验证 fetch/request 对 file:/// 与不存在文件的原生对齐（静默返回空且不调用系统 curl 报错）', () async {
      final rule = HikerRule(id: 'r_file_test', title: '文件协议测试', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: rule.url);

      // 6.1 测试不存在的文件，确保 request(fileUri) 返回空字符串且不触发 curl exitCode: 37
      final nonExistentUri = 'file:///' + Directory.systemTemp.path.replaceAll(r'\', '/') + '/deepcloud_test_non_existent_${DateTime.now().millisecondsSinceEpoch}.json';
      final fetchNonExistent = engine.jsRuntime.evaluate("""
        (function() {
          var res = request('$nonExistentUri');
          return res;
        })()
      """);
      expect(fetchNonExistent.stringResult, '');

      // 6.2 测试真实存在的文件，确保 request(fileUri) 正常读取内容
      final tempFile = File('${Directory.systemTemp.path}${Platform.pathSeparator}deepcloud_test_file.txt');
      tempFile.writeAsStringSync('FILE_CONTENT_OK');
      final existingUri = 'file:///' + tempFile.path.replaceAll(r'\', '/');
      final fetchExisting = engine.jsRuntime.evaluate("""
        (function() {
          var res = request('$existingUri');
          return res;
        })()
      """);
      expect(fetchExisting.stringResult, 'FILE_CONTENT_OK');
      if (tempFile.existsSync()) tempFile.deleteSync();

      engine.dispose();
    });

    test('7. 验证块级作用域 let setResult 不被函数级 var 提升遮蔽，保障二级 erji() 调用成功', () async {
      final rule = HikerRule(
        id: 'r_erji_test',
        title: '二级作用域测试',
        url: 'hiker://empty##fypage',
        findRule: 'var d = []; setResult(d);',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: rule.url, page: 1);

      // 模拟聚阅 erji() 中的作用域结构：内层 if 块内包含 let setResult 局部辅助函数
      final items = await engine.executeCode('''js:
        function simulatedErji() {
          var d = [{ title: "正片第1集", url: "https://example.com/play1.m3u8", col_type: "text_1" }];
          if (false) {
            try {
              let setResult = function(d) { var resultd = d; };
            } catch(e) {}
          }
          setResult(d);
        }
        simulatedErji();
      ''');

      expect(items.isNotEmpty, isTrue);
      expect(items.first.title, '正片第1集');
      expect(items.any((it) => it.title.contains('⚠️ 规则执行异常')), isFalse);

      engine.dispose();
    });

    test('8. 验证 showSelectOptions 挂载与原生 UI Action 分发', () async {
      final rule = HikerRule(id: 'r_select_test', title: '切源弹窗测试', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: rule.url);

      // 验证全局及 window 存在 showSelectOptions 函数
      final checkFn = engine.jsRuntime.evaluate("""
        (typeof global.showSelectOptions === 'function') &&
        (typeof window.showSelectOptions === 'function') &&
        (typeof global.batchExecute === 'function')
      """);
      expect(checkFn.stringResult, 'true');

      // 执行 showSelectOptions，验证派发了 uiAction
      final res = engine.jsRuntime.evaluate("""
        showSelectOptions({
          title: '选择源',
          options: ['源1', '源2'],
          selectedIndex: 0,
          js: 'setResult("SELECTED");'
        });
      """);
      final evalActions = engine.jsRuntime.evaluate("JSON.stringify(global.__uiActions)");
      expect(evalActions.stringResult.contains('showSelectOptions'), isTrue);
      expect(res.isError, isFalse);

      engine.dispose();
    });

    test('9. 验证聚阅子页面 jiekou 内联 require 的 \$.exports 透传至外层 \$.require("jiekou")', () async {
      final tempDir = Directory.systemTemp.path.replaceAll(r'\', '/');
      final tempSub = File('$tempDir/SrcJuMethod_test.js');
      tempSub.writeAsStringSync('''
        var jiekou = {
          parse: function(it) {
            return [{ title: it.name + "_parsed", url: "https://example.com/play.m3u8" }];
          }
        };
        \$.exports = jiekou;
      ''');
      final subUri = 'file:///$tempDir/SrcJuMethod_test.js';

      final rule = HikerRule(
        id: 'r_jiekou_parity',
        title: '聚阅',
        url: 'hiker://empty',
        pages: jsonEncode([
          {
            'name': '接口代码',
            'path': 'jiekou',
            'rule': 'js: require("$subUri");'
          }
        ]),
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: rule.url);

      final evalParse = engine.jsRuntime.evaluate('''
        (function() {
          try {
            var jkMod = \$.require('jiekou');
            if (!jkMod || typeof jkMod.parse !== 'function') {
              return "ERR: parse not a function";
            }
            var parsed = jkMod.parse({ name: "TVB云播" });
            return JSON.stringify(parsed);
          } catch(e) {
            return "EX: " + e;
          }
        })()
      ''');

      expect(evalParse.stringResult.startsWith('ERR'), isFalse);
      expect(evalParse.stringResult.startsWith('EX'), isFalse);
      final parsedList = jsonDecode(evalParse.stringResult) as List;
      expect(parsedList.length, 1);
      expect(parsedList.first['title'], 'TVB云播_parsed');

      if (tempSub.existsSync()) tempSub.deleteSync();
      engine.dispose();
    });

    test('10. 验证聚阅接口口令直接导入（含 parse/erparse 生成 txt 与 Src/Ju 镜像同步）', () async {
      final testDb = await databaseFactory.openDatabase(inMemoryDatabasePath);
      AppDatabase.instance.setDatabaseForTesting(testDb);

      await testDb.execute('''
        CREATE TABLE IF NOT EXISTS hk_storage (
          storage_key TEXT PRIMARY KEY,
          storage_value TEXT,
          update_time INTEGER
        )
      ''');
      await testDb.execute('''
        CREATE TABLE IF NOT EXISTS hk_rules (
          id TEXT PRIMARY KEY,
          title TEXT NOT NULL UNIQUE,
          author TEXT,
          version TEXT,
          url TEXT,
          col_type TEXT,
          type TEXT,
          class_name TEXT,
          class_url TEXT,
          find_rule TEXT,
          search_url TEXT,
          search_find TEXT,
          detail_find_rule TEXT,
          sdetail_find_rule TEXT,
          preRule TEXT,
          pages TEXT,
          icon TEXT,
          rule_group TEXT DEFAULT '默认',
          ua TEXT,
          source_json TEXT,
          create_time INTEGER
        )
      ''');

      final motherRule = HikerRule(
        id: 'r_juyue_mother',
        title: '聚阅',
        url: 'hiker://empty',
      );
      await AppDatabase.instance.insertOrUpdateRule(motherRule);

      final rawJkJson = jsonEncode([
        {
          'id': 'test_source_101',
          'name': '笔趣阁测试源',
          'type': '小说',
          'parse': 'js: setResult([{ title: "第1章", url: "https://biquge.test/1" }]);',
        }
      ]);

      final cipher = HikerCryptoBridge.hikerAesEncode('Juyue', rawJkJson);
      final importCode = '聚阅接口￥$cipher￥@import=js:\$.require("import?rule=聚阅").import(input)';
      final importRes = await RuleImportService.instance.parseAndImport(importCode);

      expect(importRes.success, isTrue);

      // 验证 rules/Src/Juyue/jiekou.json
      final jkFile = EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/Src/Juyue/jiekou.json');
      expect(jkFile != null && jkFile.existsSync(), isTrue);
      final jkList = jsonDecode(jkFile!.readAsStringSync()) as List;
      expect(jkList.any((it) => it['id'] == 'test_source_101'), isTrue);
      final item = jkList.firstWhere((it) => it['id'] == 'test_source_101');
      expect(item['url'], 'hiker://files/rules/Src/Juyue/jiekou/test_source_101.txt');
      expect(item.containsKey('parse'), isFalse);

      // 验证对应 txt 代码落盘
      final codeFile = EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/Src/Juyue/jiekou/test_source_101.txt');
      expect(codeFile != null && codeFile.existsSync(), isTrue);
      expect(codeFile!.readAsStringSync().contains('biquge.test'), isTrue);

      // 验证 rules/Src/Ju/jiekou.json 镜像存在
      final juMirrorFile = EngineFileSystemBridge.resolveHikerFile('hiker://files/rules/Src/Ju/jiekou.json');
      expect(juMirrorFile != null && juMirrorFile.existsSync(), isTrue);

      // 清理临时文件
      try {
        jkFile.deleteSync();
        codeFile.deleteSync();
        juMirrorFile!.deleteSync();
      } catch (_) {}

      await testDb.close();
      AppDatabase.instance.setDatabaseForTesting(null);
    });
  });
}
