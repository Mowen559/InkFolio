import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
// ignore: depend_on_referenced_packages
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/hiker_isolate_runner.dart';
import 'package:deepcloud_mobile/core/engine/python/python_runtime_loader.dart';
import 'package:deepcloud_mobile/core/engine/python/tvbox_spider_adapter.dart';
import 'package:deepcloud_mobile/core/engine/python/hiker_python_runner.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

class FakePathProviderPlatform extends PathProviderPlatform {
  final String dirPath;
  FakePathProviderPlatform(this.dirPath);

  @override
  Future<String?> getApplicationSupportPath() async => dirPath;

  @override
  Future<String?> getTemporaryPath() async => dirPath;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDir = Directory.systemTemp.createTempSync('dc_python_test_');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir.path);
  });

  tearDownAll(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('TvBoxSpiderAdapter 契约规范与归一化测试', () {
    test('normalizeHomeContent 规范化字段格式', () {
      final raw = {
        'class': [{'type_id': '1', 'type_name': '电影'}],
        'list': [{'vod_id': '101', 'vod_name': '测试影视'}],
        'filters': {'1': [{'key': 'year', 'name': '年份'}]}
      };
      final normalized = TvBoxSpiderAdapter.normalizeHomeContent(raw);
      expect(normalized['class'], isA<List>());
      expect((normalized['class'] as List).length, equals(1));
      expect(normalized['list'], isA<List>());
      expect((normalized['list'] as List).length, equals(1));
      expect(normalized['filters'], isA<Map>());
    });

    test('normalizeSearchContent 规范化字段格式', () {
      final raw = {
        'list': [{'vod_id': '201', 'vod_name': '搜索结果'}]
      };
      final normalized = TvBoxSpiderAdapter.normalizeSearchContent(raw);
      expect(normalized['list'], isA<List>());
      expect((normalized['list'] as List).first['vod_id'], equals('201'));
    });

    test('createErrorFallback 生成兜底条目', () {
      final fallback = TvBoxSpiderAdapter.createErrorFallback(
        method: TvBoxSpiderAdapter.methodHomeContent,
        errorMessage: 'Connection refused',
      );
      expect(fallback['class'], isNotEmpty);
      expect(fallback['list'], isNotEmpty);
      expect(fallback['list'][0]['vod_id'], equals('err_notice'));
    });
  });

  group('PythonRuntimeLoader 双源运行时初始化测试', () {
    test('正确生成 base/spider.py 与 pyspider_entry.py 脚手架', () async {
      final runtimePath = await PythonRuntimeLoader.getRuntimePath();
      expect(runtimePath, isNotEmpty);
      expect(Directory(runtimePath).existsSync(), isTrue);

      final baseSpider = File(p.join(runtimePath, 'base', 'spider.py'));
      expect(baseSpider.existsSync(), isTrue);
      expect(baseSpider.readAsStringSync(), contains('class BaseSpider'));

      final entryScript = File(p.join(runtimePath, 'pyspider_entry.py'));
      expect(entryScript.existsSync(), isTrue);
      expect(entryScript.readAsStringSync(), contains('def _load_and_run'));
    });
  });

  group('TVBox Python Spider 端到端调度与 QuickJS 垫片测试', () {
    late File mockSpiderFile;

    setUp(() {
      final spiderDir = Directory(p.join(tempDir.path, 'test_spiders'))..createSync(recursive: true);
      mockSpiderFile = File(p.join(spiderDir.path, 'mock_spider.py'));
      mockSpiderFile.writeAsStringSync('''# -*- coding: utf-8 -*-
from base.spider import Spider

class MySpider(Spider):
    def init(self, extend=""):
        pass

    def homeContent(self, filter):
        return {
            "class": [{"type_id": "tv", "type_name": "电视剧"}],
            "list": [{"vod_id": "test_vod_1", "vod_name": "黑神话：悟空", "vod_pic": "https://img.test/pic.jpg"}]
        }

    def searchContent(self, key, quick, pg="1"):
        return {
            "list": [{"vod_id": "test_search_1", "vod_name": f"结果: {key}", "vod_remarks": "超清"}]
        }
''');
    });

    test('通过 HikerPythonRunner.dispatch 调度 homeContent 和 searchContent', () async {
      final homeRes = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': mockSpiderFile.path,
        'method': 'homeContent',
        'args': [true],
      });

      expect(homeRes, isNotNull);
      final homeMap = TvBoxSpiderAdapter.safeMap(homeRes);
      expect(homeMap['class'], isNotEmpty);
      expect(homeMap['list'], isNotEmpty);
      expect(homeMap['list'][0]['vod_name'], equals('黑神话：悟空'));

      final searchRes = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': mockSpiderFile.path,
        'method': 'searchContent',
        'args': ['仙剑', false],
      });

      expect(searchRes, isNotNull);
      final searchMap = TvBoxSpiderAdapter.safeMap(searchRes);
      expect(searchMap['list'], isNotEmpty);
      expect(searchMap['list'][0]['vod_name'], contains('结果: 仙剑'));
    });

    test('QuickJS 沙箱内通过 PythonHiker 垫片无缝调用 Spider', () async {
      final rule = HikerRule(
        id: '9999',
        title: 'PythonSpider测试源',
        author: 'DeepCloud',
        url: 'hiker://empty',
        version: '1',
      );

      final jsEngine = HikerJsEngine(rule: rule);
      await jsEngine.initSandbox(currentUrl: 'hiker://empty');

      final escapedPath = mockSpiderFile.path.replaceAll('\\', '/');

      final resultItems = await jsEngine.executeCode('''
        var spider = PythonHiker.runPy("$escapedPath");
        var home = PythonHiker.callFunc(spider, "homeContent", true);
        var items = [];
        if (home && home.list) {
          for (var i = 0; i < home.list.length; i++) {
            var v = home.list[i];
            items.push({
              title: v.vod_name,
              url: "hiker://detail/" + v.vod_id,
              pic_url: v.vod_pic,
              col_type: "movie_1"
            });
          }
        }
        setResult(items);
      ''');

      expect(resultItems, isNotEmpty);
      expect(resultItems.first.title, equals('黑神话：悟空'));
      expect(resultItems.first.url, equals('hiker://detail/test_vod_1'));

      jsEngine.dispose();
    });

    test('支持含字面 % 与中文目录的 Python 爬虫路径解析，且 dispatchSync 透传 File not found', () async {
      await PythonRuntimeLoader.getRuntimePath();
      final literalDir = Directory(p.join(tempDir.path, '测试中文', '50%pybox'))..createSync(recursive: true);
      final literalPy = File(p.join(literalDir.path, 'spider%20raw.py'))
        ..writeAsStringSync('''# -*- coding: utf-8 -*-
from base.spider import Spider

class LiteralSpider(Spider):
    def homeContent(self, filter):
        return {
            "class": [{"type_id": "1", "type_name": "测试"}],
            "list": [{"vod_id": "lit_1", "vod_name": "字面百分号脚本"}]
        }
''');

      final res = await HikerPythonRunner.dispatch({
        'action': 'invoke',
        'pyPath': literalPy.path,
        'method': 'homeContent',
        'args': [true],
      });
      final map = TvBoxSpiderAdapter.safeMap(res);
      expect(map['list'], isNotEmpty);
      expect((map['list'] as List).first['vod_name'], equals('字面百分号脚本'));

      final missingRes = HikerPythonRunner.dispatchSync({
        'action': 'invoke',
        'pyPath': p.join(literalDir.path, 'not_found_script.py'),
        'method': 'homeContent',
        'args': [true],
      });
      final missMap = TvBoxSpiderAdapter.safeMap(missingRes);
      expect((missMap['list'] as List).first['vod_remarks'], contains('File not found:'));
      expect(missMap['__err']?.toString(), contains('File not found:'));

      final nonHomeErr = TvBoxSpiderAdapter.createErrorFallback(
        method: TvBoxSpiderAdapter.methodSearchContent,
        errorMessage: '详细搜索异常上下文',
      );
      expect(nonHomeErr['__err'], equals('详细搜索异常上下文'));
    });

    test('PY源盒子 Chaquopy 兼容层透传 extend/候选签名/UTF-8输出/__err/probe/many/stat/libs_py', () async {
      await PythonRuntimeLoader.getRuntimePath();
      final cnFilesRoot = Directory(p.join(tempDir.path, '刘本录', '墨海云笈', 'deepcloud_hiker_files'))
        ..createSync(recursive: true);
      final libsPyDir = Directory(p.join(cnFilesRoot.path, 'data', 'DemoBox', 'plug', 'chaquopy', 'libs_py'))
        ..createSync(recursive: true);
      File(p.join(libsPyDir.path, 'custom_neutral_helper.py')).writeAsStringSync('TAG = "neutral_lib_ok"\n');

      final pyBoxDir = Directory(p.join(cnFilesRoot.path, 'rules', 'PyHub', 'py'))
        ..createSync(recursive: true);
      final spiderFile = File(p.join(pyBoxDir.path, 'demo_compat.py'))
        ..writeAsStringSync('''# -*- coding: utf-8 -*-
import base.hiker
import custom_neutral_helper
from base.spider import Spider

class DemoCompatSpider(Spider):
    def init(self, extend=""):
        self.ext = extend

    def homeContent(self):
        print("中文UTF8调试输出")
        return {
            "class": [{"type_id": "1", "type_name": f"分类:{custom_neutral_helper.TAG}"}],
            "list": [{"vod_id": "v1", "vod_name": f"视频:{self.ext}"}]
        }

    def categoryContent(self, tid, pg, filter, extend):
        return {"list": [{"vod_id": f"cat_{tid}", "vod_name": "分类测试"}]}

    def searchContent(self, key, quick):
        return {"list": [{"vod_id": "s1", "vod_name": f"搜:{key}:{quick}:{self.ext}"}]}
''');

      final rule = HikerRule(
        id: 'py_compat_e2e',
        title: 'PyCompatE2E',
        url: 'hiker://empty',
      );
      final engine = HikerJsEngine(rule: rule, ruleFilesDirectory: cnFilesRoot.path);
      await engine.initSandbox(currentUrl: 'hiker://empty');

      final resultItems = await engine.executeCode('''
        var Python = findJavaClass('com.chaquo.python.Python');
        var py = Python.getInstance();
        var rt = py.getModule('pyhub_rt');
        var missingInvoke = JSON.parse(rt.callAttr('invoke', 's_miss', 'hiker://files/rules/PyHub/py/no_such.py', '', '', JSON.stringify(['homeContent']), JSON.stringify([[true]])));
        var okHome = JSON.parse(rt.callAttr('invoke', 's_ok', 'hiker://files/rules/PyHub/py/demo_compat.py', 'cfg_扩展', '', JSON.stringify(['homeContent', 'getHomeContent']), JSON.stringify([[true], []])));
        var okSearch = JSON.parse(rt.callAttr('invoke', 's_ok', 'hiker://files/rules/PyHub/py/demo_compat.py', 'cfg_扩展', '', JSON.stringify(['searchContentPage', 'searchContent']), JSON.stringify([['三体', false, '1'], ['三体', false]])));
        var probed = JSON.parse(rt.callAttr('probe_json', 's_ok', 'hiker://files/rules/PyHub/py/demo_compat.py', 'cfg_扩展', ''));
        var batched = JSON.parse(rt.callAttr('many', JSON.stringify([
          { mode: 'probe', sid: 's_ok', path: 'hiker://files/rules/PyHub/py/demo_compat.py', ext: 'cfg_扩展' },
          { mode: 'call', sid: 's_ok', path: 'hiker://files/rules/PyHub/py/demo_compat.py', ext: 'cfg_扩展', names: ['searchContentPage', 'searchContent'], cands: [['三体', false, '1']] }
        ]), '8', '2', '0', ''));
        var stat = JSON.parse(rt.callAttr('stat'));
        var inspected = JSON.parse(rt.callAttr('inspect_file', 'hiker://files/rules/PyHub/py/demo_compat.py'));
        setResult([{
          title: JSON.stringify({
            missingErr: missingInvoke.__err || '',
            homeClass: okHome['class'] && okHome['class'][0] && okHome['class'][0].type_name,
            homeVod: okHome.list && okHome.list[0] && okHome.list[0].vod_name,
            searchVod: okSearch.list && okSearch.list[0] && okSearch.list[0].vod_name,
            probeOk: probed.ok,
            batchProbeOk: batched[0] && batched[0].res && batched[0].res.ok,
            batchSearchRaw: batched[1] && batched[1].raw,
            statVer: stat.ver,
            inspectSyntax: inspected.syntax
          })
        }]);
      ''');

      final summary = jsonDecode(resultItems.single.title) as Map<String, dynamic>;
      expect(summary['missingErr'], contains('File not found:'));
      expect(summary['homeClass'], equals('分类:neutral_lib_ok'));
      expect(summary['homeVod'], equals('视频:cfg_扩展'));
      expect(summary['searchVod'], equals('搜:三体:False:cfg_扩展'));
      expect(summary['probeOk'], isTrue);
      expect(summary['batchProbeOk'], isTrue);
      expect(summary['batchSearchRaw'], contains('搜:三体:False:cfg_扩展'));
      expect(summary['statVer'], contains('DeepCloud Virtual Chaquopy'));
      expect(summary['inspectSyntax'], isNull);

      engine.dispose();

      // 验证 Isolate Worker -> Host RPC 透传自定义 ruleFilesDirectory 解析相对 hiker://files/*.py 路径
      final isoRunner = HikerIsolateRunner(
        rule: rule,
        ruleFilesDirectory: cnFilesRoot.path,
      );
      await isoRunner.initSandbox(currentUrl: 'hiker://empty');
      final isoRes = await isoRunner.executeCode('''
        var Python = findJavaClass('com.chaquo.python.Python');
        var rt = Python.getInstance().getModule('pyhub_rt');
        var res = rt.callAttr('invoke', 's_iso', 'hiker://files/rules/PyHub/py/${p.basename(spiderFile.path)}', 'iso_ext', '', '["homeContent"]', '[[true]]');
        setResult([{ title: String(res) }]);
      ''');
      isoRunner.dispose();

      final isoMap = jsonDecode(isoRes.single.title) as Map<String, dynamic>;
      expect((isoMap['list'] as List).first['vod_name'], equals('视频:iso_ext'));
    });
  });
}
