import 'dart:convert';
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

  group('中立模块映射、注释导出守卫与 XmlToJson 垫片验证', () {
    late Directory tempRulesDir;

    setUp(() async {
      tempRulesDir = await Directory.systemTemp.createTemp('dc_neutral_shim_');
    });

    tearDown(() async {
      if (tempRulesDir.existsSync()) {
        await tempRulesDir.delete(recursive: true);
      }
    });

    test('1. Dollar setRoot / setLib / getLib / url 相对路径拼接与绝对路径保留', () async {
      final rule = HikerRule(id: 't1', title: '路径测试', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule, ruleFilesDirectory: tempRulesDir.path);
      await engine.initSandbox(currentUrl: rule.url);

      final ret = engine.jsRuntime.evaluate('''
        (function() {
          \$.setRoot('https://example.com/libs');
          \$.setLib({
            cms: 'cms.js',
            abs: 'https://cdn.test/a.js',
            local: 'hiker://files/libs/x.js'
          });
          return JSON.stringify({
            root: \$.getRoot(),
            urlRel: \$.url('sub.js'),
            lib: \$.getLib(),
            cfgLib: config.lib
          });
        })()
      ''');

      expect(ret.isError, isFalse);
      final parsed = jsonDecode(ret.stringResult) as Map<String, dynamic>;
      expect(parsed['root'], 'https://example.com/libs/');
      expect(parsed['urlRel'], 'https://example.com/libs/sub.js');
      expect((parsed['lib'] as Map)['cms'], 'https://example.com/libs/cms.js');
      expect((parsed['lib'] as Map)['abs'], 'https://cdn.test/a.js');
      expect((parsed['cfgLib'] as Map)['local'], 'hiker://files/libs/x.js');
      engine.dispose();
    });

    test('2. require_map 前缀映射与含注释 exports 的全局模板函数导出', () async {
      final libsDir = Directory('${tempRulesDir.path}/libs')..createSync(recursive: true);
      final mirrorDir = Directory('${libsDir.path}/mirror/js')..createSync(recursive: true);
      File('${mirrorDir.path}/zyw.js').writeAsStringSync('''
        /* legacy block comment with return \$.exports; inside */
        // line comment with module.exports = {}
        function 一级() {
          setResult([{ title: '成功命中离线模板', url: 'hiker://empty', col_type: 'text_1' }]);
        }
      ''');
      File('${libsDir.path}/require_map.json').writeAsStringSync(jsonEncode({
        '__prefixes': {
          'https://dead-git-host.invalid/repo/raw/master/': 'hiker://files/libs/mirror/',
        },
      }));

      final rule = HikerRule(
        id: 't2',
        title: '离线前缀测试',
        url: 'hiker://empty',
        preRule: "js:\ninitConfig({ 模板: 'https://dead-git-host.invalid/repo/raw/master/js/zyw.js' });",
        findRule: 'js:\nrequire(config.模板);\n一级();',
      );
      final engine = HikerJsEngine(rule: rule, ruleFilesDirectory: tempRulesDir.path);
      await engine.initSandbox(currentUrl: rule.url);
      final items = await engine.executeHome();

      expect(items, isNotEmpty);
      expect(items.first.title, '成功命中离线模板');
      engine.dispose();
    });

    test('3. XmlToJson Builder 双参数 loadJavaClass 与 xmljson.dex 短路', () async {
      final rule = HikerRule(id: 't3', title: 'XML解析测试', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule, ruleFilesDirectory: tempRulesDir.path);
      await engine.initSandbox(currentUrl: rule.url);

      const sampleXml = '''<?xml version="1.0" encoding="utf-8"?>
<rss version="5.1">
  <list page="1" pagecount="2">
    <video>
      <id>101</id>
      <name><![CDATA[测试剧集A]]></name>
      <dl><dd flag="m3u8"><![CDATA[第01集\$https://a.test/1.m3u8]]></dd></dl>
    </video>
    <video>
      <id>102</id>
      <name><![CDATA[测试剧集B]]></name>
      <dl>
        <dd flag="line1"><![CDATA[第01集\$https://b.test/1.m3u8]]></dd>
        <dd flag="line2"><![CDATA[第01集\$https://b.test/2.m3u8]]></dd>
      </dl>
    </video>
  </list>
</rss>''';

      final ret = engine.jsRuntime.evaluate('''
        (function() {
          var dex = requireDownload('https://dead-host.invalid/js/xmljson.dex', 'hiker://files/cache/xmljson.dex');
          var xml0 = loadJavaClass(dex, 'com.example.hikerview.service.parser.XmlToJson\$Builder');
          xml0.source(${jsonEncode(sampleXml)});
          return xml0.build().toString();
        })()
      ''');

      expect(ret.isError, isFalse);
      final parsed = jsonDecode(ret.stringResult) as Map<String, dynamic>;
      final videos = ((parsed['rss'] as Map)['list'] as Map)['video'] as List;
      expect(videos.length, 2);
      expect((videos[0] as Map)['name'], '测试剧集A');
      expect(((videos[0] as Map)['dl'] as Map)['dd']['flag'], 'm3u8');
      expect(((videos[0] as Map)['dl'] as Map)['dd']['content'], '第01集\$https://a.test/1.m3u8');
      expect((((videos[1] as Map)['dl'] as Map)['dd'] as List).length, 2);
      engine.dispose();
    });
  });
}
