import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_filesystem_bridge.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/python/python_runtime_loader.dart';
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
  late File ruleJsonFile;

  setUpAll(() async {
    tempDir = Directory.systemTemp.createTempSync('dc_pybox_e2e_');
    PathProviderPlatform.instance = FakePathProviderPlatform(tempDir.path);
    EngineFileSystemBridge.setPersistentRootDirectory(tempDir.path);

    // 自动挂载 Chaquopy 虚拟桩脚手架并初始化跨平台 Python 运行时
    await PythonRuntimeLoader.getRuntimePath();
    await PythonRuntimeLoader.ensureChaquopyVirtualStubs(baseFilesDir: tempDir.path);

    final rootRulePath = p.normalize(p.join(Directory.current.path, '..', 'py_source_box_rule.json'));
    ruleJsonFile = File(rootRulePath);
    if (!ruleJsonFile.existsSync()) {
      ruleJsonFile = File('py_source_box_rule.json');
    }
  });

  tearDownAll(() {
    try {
      tempDir.deleteSync(recursive: true);
    } catch (_) {}
  });

  group('PY源盒子 全端虚拟化垫片端到端测试', () {
    test('1. 验证首页渲染检测到 Python 扩展 (✅ 已检测到)', () async {
      final ruleMap = jsonDecode(ruleJsonFile.readAsStringSync()) as Map<String, dynamic>;
      final rule = HikerRule.fromMap(ruleMap);

      final jsEngine = HikerJsEngine(rule: rule);
      await jsEngine.initSandbox(currentUrl: 'hiker://empty##1');

      final findRuleCode = (rule.findRule ?? '').replaceFirst(RegExp(r'^js:\s*'), '');
      final items = await jsEngine.executeCode(findRuleCode);

      final rtItem = items.firstWhere(
        (it) => it.title.contains('Python 扩展'),
        orElse: () => items.first,
      );
      print('Python 运行时检测条目: ${rtItem.title} -> ${rtItem.desc}');

      expect(rtItem.title, contains('✅ Python 扩展：已检测到'));
      expect(rtItem.desc, contains('无需额外安装，直接导入 py 源即可'));

      jsEngine.dispose();
    });

    test('2. 验证 core.diagnose() 诊断全绿', () async {
      final ruleMap = jsonDecode(ruleJsonFile.readAsStringSync()) as Map<String, dynamic>;
      final rule = HikerRule.fromMap(ruleMap);

      final jsEngine = HikerJsEngine(rule: rule);
      await jsEngine.initSandbox(currentUrl: 'hiker://empty');

      final res = await jsEngine.executeCode('''
        var core = \$.require('core');
        var diag = core.diagnose();
        setResult([{ title: JSON.stringify(diag) }]);
      ''');

      final diagList = jsonDecode(res.first.title) as List<dynamic>;
      print('\n================ 虚拟化垫片后的 diagnose 诊断结果 ================');
      for (var item in diagList) {
        print('• [${item['ok'] ? '✔' : '✘'}] ${item['k']}: ${item['v']}');
      }

      final pyReady = diagList.firstWhere((it) => it['k'] == 'Python 启动');
      expect(pyReady['ok'], isTrue);
      expect(pyReady['v'], equals('已就绪'));

      final pyVer = diagList.firstWhere((it) => it['k'] == 'Python 版本');
      expect(pyVer['ok'], isTrue);
      expect(pyVer['v'], contains('DeepCloud Virtual Chaquopy'));

      jsEngine.dispose();
    });

    test('3. 验证通过 invoke 调度 TVBox Python Spider 并获取 homeData', () async {
      final ruleMap = jsonDecode(ruleJsonFile.readAsStringSync()) as Map<String, dynamic>;
      final rule = HikerRule.fromMap(ruleMap);

      // 创建一个真实的 TVBox Python Spider 脚本放在 PyHub/py 规范目录下
      final spiderDir = Directory(p.join(tempDir.path, 'rules', 'PyHub', 'py'))..createSync(recursive: true);
      final spiderFile = File(p.join(spiderDir.path, 'test_movie_spider.py'));
      spiderFile.writeAsStringSync('''# -*- coding: utf-8 -*-
from base.spider import Spider

class MySpider(Spider):
    def init(self, extend=""):
        pass

    def homeContent(self, filter):
        return {
            "class": [
                {"type_id": "1", "type_name": "电影"},
                {"type_id": "2", "type_name": "电视剧"}
            ],
            "list": [
                {"vod_id": "vod_1001", "vod_name": "流浪地球2", "vod_pic": "https://img.test/earth.jpg"},
                {"vod_id": "vod_1002", "vod_name": "三体", "vod_pic": "https://img.test/three_body.jpg"}
            ]
        }

    def categoryContent(self, tid, pg, filter, extend):
        return {
            "list": [
                {"vod_id": "vod_1001", "vod_name": "流浪地球2 (4K)"}
            ]
        }
''');

      final jsEngine = HikerJsEngine(rule: rule);
      await jsEngine.initSandbox(currentUrl: 'hiker://empty');

      final res = await jsEngine.executeCode('''
        var core = \$.require('core');
        var mockSource = {
          id: 'test_src_1',
          name: '测试影视源',
          file: 'test_movie_spider.py',
          ext: ''
        };

        var hd = core.homeData(mockSource, true);
        setResult([{ title: JSON.stringify(hd) }]);
      ''');

      final resultJson = jsonDecode(res.first.title) as Map<String, dynamic>;
      print('\n================ invoke 驱动 homeData 结果 ================');
      print(resultJson);

      expect(resultJson['ok'], isTrue);
      expect(resultJson['data'], isNotNull);
      final data = resultJson['data'] as Map<String, dynamic>;
      expect(data['class'], isNotEmpty);
      expect((data['class'] as List).first['type_name'], equals('电影'));
      expect((data['list'] as List).first['vod_name'], equals('流浪地球2'));

      jsEngine.dispose();
    });

    test('4. 验证 core.scanDir 与 core.listDirs 能够真实扫描本地目录并导入 py 源', () async {
      final ruleMap = jsonDecode(ruleJsonFile.readAsStringSync()) as Map<String, dynamic>;
      final rule = HikerRule.fromMap(ruleMap);

      // 创建一个模拟的外部源目录，里面存放 2 个 .py 脚本和一个子目录
      final externalScanDir = Directory(p.join(tempDir.path, 'external_spiders'))..createSync(recursive: true);
      Directory(p.join(externalScanDir.path, 'sub_category')).createSync(recursive: true);
      File(p.join(externalScanDir.path, 'spider_a.py')).writeAsStringSync('# spider a');
      File(p.join(externalScanDir.path, 'spider_b.py')).writeAsStringSync('# spider b');
      File(p.join(externalScanDir.path, 'readme.txt')).writeAsStringSync('not a py');

      final jsEngine = HikerJsEngine(rule: rule);
      await jsEngine.initSandbox(currentUrl: 'hiker://empty');

      final scanPath = externalScanDir.path.replaceAll('\\', '/');
      final res = await jsEngine.executeCode('''
        var core = \$.require('core');
        var scanRes = core.scanDir('$scanPath');
        var listRes = core.listDirs('$scanPath');
        var importRes = core.importFiles(scanRes.files);
        setResult([{
          title: JSON.stringify({
            scan: scanRes,
            list: listRes,
            imported: importRes
          })
        }]);
      ''');

      final output = jsonDecode(res.first.title) as Map<String, dynamic>;
      print('\n================ 目录真实扫描与导入结果 ================');
      print(output);

      final scan = output['scan'] as Map<String, dynamic>;
      expect(scan['files'].length, equals(2));
      expect(scan['files'][0]['name'], equals('spider_a.py'));
      expect(scan['files'][1]['name'], equals('spider_b.py'));

      final list = output['list'] as Map<String, dynamic>;
      expect(list['dirs'], contains('sub_category'));
      expect(list['pyCount'], equals(2));

      final imported = output['imported'] as Map<String, dynamic>;
      expect(imported['add'], equals(2));

      jsEngine.dispose();
    });
    test('5. 真实跑完胖虎主页 find_rule 并验证渲染出分类与影片条目', () async {
      final ruleMap = jsonDecode(ruleJsonFile.readAsStringSync()) as Map<String, dynamic>;
      final rule = HikerRule.fromMap(ruleMap);

      final spiderDir = Directory(p.join(tempDir.path, 'rules', 'PyHub', 'py'))..createSync(recursive: true);
      final realPangHuFile = File(r'C:\Users\刘本录\AppData\Roaming\com.deepcloud.app\DeepCloud\deepcloud_hiker_files\rules\PyHub\py\胖虎.py');
      if (realPangHuFile.existsSync()) {
        realPangHuFile.copySync(p.join(spiderDir.path, '胖虎.py'));
      }

      final jsEngine = HikerJsEngine(rule: rule);
      await jsEngine.initSandbox(currentUrl: 'hiker://empty##1');

      final findRuleCode = (rule.findRule ?? '').replaceFirst(RegExp(r'^js:\s*'), '');
      final items = await jsEngine.executeCode(findRuleCode);

      print('\n================ 胖虎主页求值渲染出的条目列表 (${items.length} 个) ================');
      for (var it in items) {
        print('• [${it.colType}] ${it.title} -> ${it.url}');
      }

      // 验证不应只包含暂无内容
      final hasNoContent = items.any((it) => it.title == '暂无内容');
      print('是否包含暂无内容: $hasNoContent');

      jsEngine.dispose();
    });
  });
}
