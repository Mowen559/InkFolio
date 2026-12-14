import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('海阔 QuickJS 沙箱中立作用域、温池 preRule 与规则级依赖恢复测试', () {
    late Directory tempRulesDir;

    setUp(() async {
      tempRulesDir = await Directory.systemTemp.createTemp('dc_neutral_dep_');
    });

    tearDown(() async {
      if (tempRulesDir.existsSync()) {
        await tempRulesDir.delete(recursive: true);
      }
    });

    test(r'1. 离线 MD5 缓存含 $.exports 时 require() 放行同级作用域，$.require() 保持隔离', () async {
      final rule = HikerRule(id: 'n1', title: '中性测试规则A', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule, ruleFilesDirectory: tempRulesDir.path);
      await engine.initSandbox(currentUrl: rule.url);

      final ret = engine.jsRuntime.evaluate(r'''
        (function() {
          var libUrl = 'https://example.test/libs/common_helper.js';
          var pluginUrl = 'https://example.test/plugins/local_plugin.js';

          var writeLib = function(u, code) {
            var hash = md5(u);
            writeFile('hiker://files/libs/' + hash + '.js', code);
            writeFile('hiker://files/libs/' + hash + '.json', JSON.stringify({ url: u, version: 1, fetchedAt: Date.now() }));
          };

          writeLib(libUrl, 'function customFn(v) { return "helper:" + v; } $.exports = { customFn: customFn };');
          writeLib(pluginUrl, 'function log(x) { return "hijacked:" + x; } $.exports = { ping: function() { return log("ok"); } };');

          require(libUrl);
          var plugged = $.require(pluginUrl);
          return JSON.stringify({
            customFnType: typeof customFn,
            customFnOut: typeof customFn === 'function' ? customFn('demo') : '',
            pluginOut: plugged && plugged.ping ? plugged.ping() : '',
            hostLogIntact: typeof log === 'function' && String(log).indexOf('hijacked') === -1
          });
        })()
      ''');

      expect(ret.isError, isFalse, reason: ret.stringResult);
      expect(ret.stringResult, contains('"customFnType":"function"'));
      expect(ret.stringResult, contains('"customFnOut":"helper:demo"'));
      expect(ret.stringResult, contains('"pluginOut":"hijacked:ok"'));
      expect(ret.stringResult, contains('"hostLogIntact":true'));
    });

    test('2. 隔离二级页调用历史顶层依赖函数触发单次中立恢复；缺失模块初始化错误在外层崩溃时附带诊断', () async {
      final rule = HikerRule(id: 'n2', title: '中性测试规则B', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule, ruleFilesDirectory: tempRulesDir.path);
      await engine.initSandbox(currentUrl: rule.url);

      // 首页阶段：加载过顶层依赖与一个受损可选模块
      engine.jsRuntime.evaluate(r'''
        (function() {
          var libUrl = 'https://example.test/libs/neutral_method.js';
          var brokenUrl = 'https://example.test/libs/broken_opt.js';
          var writeLib = function(u, code) {
            var hash = md5(u);
            writeFile('hiker://files/libs/' + hash + '.js', code);
            writeFile('hiker://files/libs/' + hash + '.json', JSON.stringify({ url: u, version: 1, fetchedAt: Date.now() }));
          };
          writeLib(libUrl, 'function renderSubCategory(t) { setResult([{ title: "分类:" + t, url: "hiker://empty", col_type: "text_1" }]); } $.exports = { renderSubCategory: renderSubCategory };');
          writeLib(brokenUrl, 'throw new Error("broken_init_syntax");');
          require(libUrl);
          require(brokenUrl);
        })()
      ''');

      // 模拟进入隔离二级页：全局方法被热重置清除，仅存两行独立代码
      engine.jsRuntime.evaluate('delete globalThis.renderSubCategory;');
      final subItems = await engine.executeCode(
        'var type = getParam("type");\nrenderSubCategory("movie");',
      );
      expect(subItems, isNotEmpty);
      expect(subItems.first.title, '分类:movie');

      // 若调用根本不存在的函数，不陷入死循环并附带受损模块诊断摘要
      final failItems = await engine.executeCode('missingUnresolvableFn("x");');
      expect(failItems, isNotEmpty);
      expect(failItems.first.title, contains('missingUnresolvableFn'));
      expect(failItems.first.desc, contains('broken_init_syntax'));
    });

    test('3. 温复用下 preRule 指纹或基线失配时会强制重跑 preRule 并刷新 __baseGlobalKeys', () async {
      final ruleV1 = HikerRule(
        id: 'n3',
        title: '温池规则C',
        url: 'hiker://empty',
        preRule: 'globalThis.preVerFn = function() { return "reloaded_v1"; };',
      );
      final engine = HikerJsEngine(rule: ruleV1, ruleFilesDirectory: tempRulesDir.path);
      await engine.initSandbox(currentUrl: ruleV1.url);
      expect(engine.jsRuntime.evaluate('preVerFn()').stringResult, 'reloaded_v1');

      // 模拟温池旧基线指纹失效且函数被清除，warmReuse=true 时应触发 force executePreRule
      engine.jsRuntime.evaluate('delete globalThis.preVerFn; globalThis.__basePreRuleSig = "stale_sig";');
      await engine.initSandbox(currentUrl: ruleV1.url, warmReuse: true);
      expect(engine.jsRuntime.evaluate('preVerFn()').stringResult, 'reloaded_v1');
    });
  });
}
