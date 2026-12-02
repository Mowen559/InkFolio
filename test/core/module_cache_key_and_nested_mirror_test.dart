import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/hiker_github_mirror_router.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('外部模块缓存键去前缀与 GitHub 嵌套反代路由测试', () {
    late Directory tempRulesDir;

    setUp(() async {
      tempRulesDir = await Directory.systemTemp.createTemp('dc_mod_cache_');
    });

    tearDown(() async {
      if (tempRulesDir.existsSync()) {
        await tempRulesDir.delete(recursive: true);
      }
    });

    test('1. 具名规则加载离线缓存外部库时，不向 cacheKey 与同源派生路径注入规则名前缀', () async {
      final rule = HikerRule(id: 'm1', title: '聚阅测试', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule, ruleFilesDirectory: tempRulesDir.path);
      await engine.initSandbox(currentUrl: rule.url);

      final ret = engine.jsRuntime.evaluate(r'''
        (function() {
          var base = 'http://8.210.207.225:8888/https://raw.githubusercontent.com/testorg/testrepo/master/';
          var methodUrl = base + 'SrcJuMethod.js';
          var publicUrl = base + 'SrcJuPublic.js';
          var entryUrl = base + 'SrcJu.js';

          var writeLib = function(u, code) {
            var hash = md5(u);
            writeFile('hiker://files/libs/' + hash + '.js', code);
            writeFile('hiker://files/libs/' + hash + '.json', JSON.stringify({ url: u, version: 1, fetchedAt: Date.now() }));
          };

          writeLib(methodUrl, 'function getYiData(name) { return "ok:" + name; } function getJuconfig(k) { return "cfg:" + k; }');
          writeLib(publicUrl, 'var loadedMsg = getYiData("voice"); $.exports = { check: function() { return loadedMsg + "|" + getJuconfig("x"); } };');
          writeLib(entryUrl, 'var pub = require("' + publicUrl + '"); $.exports = { run: function() { return typeof pub + ":" + (pub && pub.check ? pub.check() : "no_check"); } };');

          var mainMod = require(entryUrl);
          return JSON.stringify({
            runRes: mainMod.run(),
            mainKeys: mainMod ? Object.keys(mainMod) : [],
            pubCheckType: typeof (__moduleCache[publicUrl] && __moduleCache[publicUrl].check),
            yiType: typeof getYiData,
            juType: typeof getJuconfig,
            hasCleanEntry: !!__moduleCache[entryUrl],
            hasCleanPublic: !!__moduleCache[publicUrl],
            hasCleanMethod: !!__moduleCache[methodUrl],
            hasDirtyEntry: !!__moduleCache['聚阅测试@' + entryUrl],
            hasDirtyPublic: !!__moduleCache['聚阅测试@' + publicUrl],
            hasDirtyMethod: !!__moduleCache['聚阅测试@' + methodUrl],
            dirtyCurUrl: String(__currentLoadingModuleUrl || '').indexOf('聚阅测试@') !== -1
          });
        })()
      ''');

      expect(ret.isError, isFalse, reason: ret.stringResult);
      final parsed = jsonDecode(ret.stringResult) as Map<String, dynamic>;
      expect(parsed['runRes'], 'object:ok:voice|cfg:x', reason: ret.stringResult);
      expect(parsed['hasCleanEntry'], isTrue);
      expect(parsed['hasCleanPublic'], isTrue);
      expect(parsed['hasCleanMethod'], isTrue);
      expect(parsed['hasDirtyEntry'], isFalse);
      expect(parsed['hasDirtyPublic'], isFalse);
      expect(parsed['hasDirtyMethod'], isFalse);
      expect(parsed['dirtyCurUrl'], isFalse);
      engine.dispose();
    });

    test('2. 显式传入 规则名@https://... 的脏模块路径会自动剥离前置规则名并命中干净缓存', () async {
      final rule = HikerRule(id: 'm2', title: '前缀自愈', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule, ruleFilesDirectory: tempRulesDir.path);
      await engine.initSandbox(currentUrl: rule.url);

      final ret = engine.jsRuntime.evaluate(r'''
        (function() {
          var cleanUrl = 'https://cdn.example.test/libs/helper.js';
          var hash = md5(cleanUrl);
          writeFile('hiker://files/libs/' + hash + '.js', '$.exports = { ping: function() { return "pong"; } };');
          var mod = require('前缀自愈@' + cleanUrl);
          return JSON.stringify({
            pong: mod.ping(),
            cleanHit: !!__moduleCache[cleanUrl],
            dirtyHit: !!__moduleCache['前缀自愈@' + cleanUrl]
          });
        })()
      ''');

      expect(ret.isError, isFalse, reason: ret.stringResult);
      final parsed = jsonDecode(ret.stringResult) as Map<String, dynamic>;
      expect(parsed['pong'], 'pong');
      expect(parsed['cleanHit'], isTrue);
      expect(parsed['dirtyHit'], isFalse);
      engine.dispose();
    });

    test('3. HikerGithubMirrorRouter 剥离自定义嵌套反代并不产生双重套娃 URL', () {
      const nestedUrl = 'http://8.210.207.225:8888/https://raw.githubusercontent.com/org/repo/master/mod.js';
      final candidates = HikerGithubMirrorRouter.buildCandidateUrls(nestedUrl);

      expect(candidates.first, nestedUrl);
      expect(candidates.any((u) => u.contains('ghproxy.net/http://8.210.207.225')), isFalse);
      expect(candidates.any((u) => u.contains('mirror.ghproxy.com/http://8.210.207.225')), isFalse);
      expect(candidates, contains('https://ghproxy.net/https://raw.githubusercontent.com/org/repo/master/mod.js'));
      expect(candidates, contains('https://raw.gitmirror.com/org/repo/master/mod.js'));
      expect(candidates.any((u) => u.contains('raw.gitmirror.com/m/')), isFalse);

      HikerGithubMirrorRouter.markFailed('https://ghproxy.net/https://raw.githubusercontent.com/org/repo/master/mod.js');
      final afterFail = HikerGithubMirrorRouter.buildCandidateUrls(nestedUrl);
      expect(afterFail.any((u) => u.contains('ghproxy.net')), isFalse);
    });
  });
}
