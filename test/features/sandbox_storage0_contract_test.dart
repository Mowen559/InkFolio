import 'dart:io';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/sandbox/hiker_storage_bridge.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempSandboxDir;

  setUp(() {
    HikerStorageBridge.clearMemoryCache();
  });

  setUpAll(() async {
    tempSandboxDir = await Directory.systemTemp.createTemp('dc_storage0_test_');
  });

  tearDownAll(() async {
    HikerStorageBridge.clearMemoryCache();
    if (await tempSandboxDir.exists()) {
      await tempSandboxDir.delete(recursive: true);
    }
  });

  HikerRule createRule(String title) => HikerRule.fromJson({
        'title': title,
        'url': 'https://example.com',
        'find_rule': 'js:setResult([])',
      });

  group('SandboxStorageScript storage0 对象契约回归测试', () {
    test('未持久化键传入默认对象时返回可索引对象（还原聚阅 getThemeList/yiji 场景）', () async {
      final engine = HikerJsEngine(
        rule: createRule('聚阅测试'),
        ruleFilesDirectory: tempSandboxDir.path,
      );
      try {
        await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);
        final items = await engine.executeCode(r'''js:
          var currentTheme = storage0.getItem('currentTheme', {
            '名称': '原生主题',
            '主页图标': [
              { img: 'http://123.56.105.145/juyue/themes/078/1_切源.svg', color: '#ccc' },
              { img: 'http://123.56.105.145/juyue/themes/078/1_频道.svg', color: '#ccc' }
            ]
          });
          var icons = currentTheme['主页图标'];
          setResult([{
            title: currentTheme['名称'] + '|' + icons[0].img + '|' + icons[1].color,
            url: 'hiker://empty'
          }]);
        ''');

        expect(
          items.single.title,
          equals('原生主题|http://123.56.105.145/juyue/themes/078/1_切源.svg|#ccc'),
        );
      } finally {
        engine.dispose();
      }
    });

    test('storage0 写入对象、数组与公共对象后支持同实例及跨实例 JSON 还原', () async {
      final writer = HikerJsEngine(
        rule: createRule('聚阅跨实例'),
        ruleFilesDirectory: tempSandboxDir.path,
      );
      try {
        await writer.initSandbox(currentUrl: 'hiker://empty', page: 1);
        final sameEngineItems = await writer.executeCode(r'''js:
          storage0.putMyVar('jk_obj', { name: '播剧网', tags: ['4K', 'HDR'] });
          storage0.setItem('theme_list', [{ name: 'T1' }, { name: 'T2' }]);
          storage0.setPublicItem('pub_cfg', { enabled: true, ver: 12 });

          var sameObj = storage0.getMyVar('jk_obj');
          var rawStr = getMyVar('jk_obj');
          setResult([{
            title: sameObj.name + ':' + sameObj.tags.join(',') + '|' + typeof(rawStr),
            url: 'hiker://empty'
          }]);
        ''');

        expect(sameEngineItems.single.title, equals('播剧网:4K,HDR|string'));
      } finally {
        writer.dispose();
      }

      // 在全新 HikerJsEngine 中从宿主桥接恢复并还原对象/数组
      final reader = HikerJsEngine(
        rule: createRule('聚阅跨实例'),
        ruleFilesDirectory: tempSandboxDir.path,
      );
      try {
        await reader.initSandbox(currentUrl: 'hiker://empty', page: 1);
        final crossItems = await reader.executeCode(r'''js:
          var obj = storage0.getMyVar('jk_obj', {});
          var arr = storage0.getItem('theme_list', []);
          var pub = storage0.getPublicItem('pub_cfg', {});
          setResult([{
            title: obj.name + '|' + arr[1].name + '|' + pub.enabled + ':' + pub.ver,
            url: 'hiker://empty'
          }]);
        ''');

        expect(crossItems.single.title, equals('播剧网|T2|true:12'));
      } finally {
        reader.dispose();
      }
    });

    test('命中历史脏字符串 [object Object] 自动自愈，并兼容 storage0:my 前缀键', () async {
      HikerStorageBridge.updateVarMemoryCache(
        '聚阅自愈@currentTheme',
        '[object Object]',
        '聚阅自愈',
      );
      HikerStorageBridge.updateVarMemoryCache(
        'storage0:my:聚阅自愈:jkdatalist',
        '[{"name":"源1"}]',
        '聚阅自愈',
      );

      final engine = HikerJsEngine(
        rule: createRule('聚阅自愈'),
        ruleFilesDirectory: tempSandboxDir.path,
      );
      try {
        await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);
        final items = await engine.executeCode(r'''js:
          var theme = storage0.getItem('currentTheme', { '主页图标': [{ img: 'ok.svg' }] });
          var jk = storage0.getMyVar('jkdatalist', []);
          setResult([{
            title: theme['主页图标'][0].img + '|' + jk[0].name,
            url: 'hiker://empty'
          }]);
        ''');

        expect(items.single.title, equals('ok.svg|源1'));
      } finally {
        engine.dispose();
      }
    });
  });
}
