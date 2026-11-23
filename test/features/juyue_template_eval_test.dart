import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/builtin_meta_templates.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('聚阅子规则通过母体模板热拔插求值端到端测试', () {
    test('子源具备 extstr/parse 时，通过模板 home() 正常解析并返回条目', () async {
      // 1. 构造母体《聚阅》规则并注册
      final hostRule = RuleImportService.createJuyueTemplateHostRuleForTest();
      BuiltinMetaTemplateRegistry.instance.registerTemplate(hostRule);

      // 2. 构造一个包含主页函数的解耦子规则
      const sampleExtstr = r'''
let parse = {
  '作者': '测试作者',
  '主页': function() {
    return [
      { title: '测试条目1', url: 'https://example.com/1', col_type: 'movie_3' },
      { title: '测试条目2', url: 'https://example.com/2', col_type: 'movie_3' }
    ];
  }
};
''';

      final childRule = HikerRule(
        id: 'test_child_juyue',
        title: '聚阅 · 测试源',
        url: 'hiker://empty',
        findRule: r'js:$.require("hiker://page/template?rule=聚阅").home();',
        sourceJson: jsonEncode({
          'name': '测试源',
          'type': '影视',
          'extstr': sampleExtstr,
        }),
      );

      // 3. 执行规则
      final engine = HikerJsEngine(rule: childRule);
      await engine.initSandbox(currentUrl: childRule.url, page: 1);
      final items = await engine.executeHome();

      expect(items, isNotEmpty);
      expect(items.length, 2);
      expect(items[0].title, '测试条目1');
      expect(items[1].title, '测试条目2');
    });

    test('子源未定义主页函数时，模板壳子优雅兜底展示提示而不是返回0个空条目', () async {
      final hostRule = RuleImportService.createJuyueTemplateHostRuleForTest();
      BuiltinMetaTemplateRegistry.instance.registerTemplate(hostRule);

      final childRule = HikerRule(
        id: 'test_empty_home_child',
        title: '聚阅 · 纯搜索源',
        url: 'hiker://empty',
        findRule: r'js:$.require("hiker://page/template?rule=聚阅").home();',
        sourceJson: jsonEncode({
          'name': '纯搜索源',
          'type': '影视',
          'extstr': 'let parse = { 搜索: function(kw) { return []; } };',
        }),
      );

      final engine = HikerJsEngine(rule: childRule);
      await engine.initSandbox(currentUrl: childRule.url, page: 1);
      final items = await engine.executeHome();

      expect(items, isNotEmpty);
      expect(items[0].title, contains('聚阅 · 纯搜索源'));
      expect(items[0].desc, contains('该源未提供独立首页'));
    });

    test('聚阅子源二级详情与选集 lazy 播放直链解析闭环验证', () async {
      final hostRule = RuleImportService.createJuyueTemplateHostRuleForTest();
      BuiltinMetaTemplateRegistry.instance.registerTemplate(hostRule);

      const sampleExtstr = r'''
let parse = {
  '作者': '有声作者',
  '二级': function(url) {
    return {
      detail1: '有声小说详情',
      img: 'https://img.example.com/cover.jpg',
      list: [
        { title: '第1回', url: 'album100$1' },
        { title: '第2回', url: 'album100$2' }
      ]
    };
  },
  '解析': function(input) {
    return 'https://stream.example.com/' + input + '.mp3;{Referer@https://example.com}';
  }
};
''';

      final childRule = HikerRule(
        id: 'test_detail_lazy_child',
        title: '聚阅 · 听书源',
        url: 'hiker://empty',
        detailFindRule: r'js:$.require("hiker://page/template?rule=聚阅").detail("音频");',
        sourceJson: jsonEncode({
          'name': '听书源',
          'type': '音频',
          'extstr': sampleExtstr,
        }),
      );

      final engine = HikerJsEngine(rule: childRule);
      await engine.initSandbox(currentUrl: 'https://example.com/album/100', page: 1);
      final detailItems = await engine.executeCode(childRule.detailFindRule!);

      expect(detailItems, isNotEmpty);
      // 应包含封面卡片与两个选集
      final episodeItems = detailItems.where((it) => it.title.startsWith('第')).toList();
      expect(episodeItems.length, 2);
      expect(episodeItems[0].title, '第1回');
      expect(episodeItems[0].url, contains('@lazyRule='));
      expect(episodeItems[0].url, contains(r'$.require("hiker://page/template?rule=聚阅").lazy(input)'));

      // 验证执行 lazy 时的解析正确性
      final lazyResult = await engine.executeCode(
        r'js:$.require("hiker://page/template?rule=聚阅").lazy("album100$1");',
      );
      expect(lazyResult, isNotEmpty);
      expect(lazyResult.first.url, contains('https://stream.example.com/album100\$1.mp3'));
      engine.dispose();
    });
  });
}
