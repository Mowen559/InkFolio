import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HikerUrlBuilder 与二级详情导航流转测试 (fix-mobile-urlbuilder-detail-navigation)', () {
    test('HikerActionParser 正确放行带有英文单引号的协议 URL 前缀', () {
      final act1 = HikerActionParser.parseRuleAction(
        "hiker://page/detail?title=Don't Cry&id=123@rule=js:setResult([])",
      );
      expect(act1, isNotNull);
      expect(act1!.targetUrl, equals("hiker://page/detail?title=Don't Cry&id=123"));
      expect(act1.inlineRule, equals("js:setResult([])"));

      final act2 = HikerActionParser.parseRuleAction(
        r"https://music.site/song?title=Don't Look Back@rule=js:$.require('fn').detail()",
      );
      expect(act2, isNotNull);
      expect(act2!.targetUrl, equals("https://music.site/song?title=Don't Look Back"));
      expect(act2.inlineRule, equals(r"js:$.require('fn').detail()"));

      final actLazy = HikerActionParser.parseScriptAction(
        "https://play.site/stream?title=Rock 'n' Roll@lazyRule=.js:input",
      );
      expect(actLazy, isNotNull);
      expect(actLazy!.baseUrl, equals("https://play.site/stream?title=Rock 'n' Roll"));
      expect(actLazy.code, equals("input"));
    });

    test('HikerJsEngine 正确解包返回 HikerUrlBuilder 的脚本为有效条目', () async {
      final rule = HikerRule(
        id: '999',
        title: '测试规则',
        url: 'https://example.com',
        findRule: 'setResult([]);',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty');

      // 模拟飞鸟轻音中的点击执行代码：(function() { return $(detailUrl).rule(callback); })()
      const clickScript = '''
        (function() {
          var target = 'hiker://page/detail?id=song_123';
          return \$(target).rule(function() {
            setResult([{ title: '播放', col_type: 'text_1' }]);
          });
        })()
      ''';

      final items = await engine.executeCode(clickScript, fromAction: true);
      expect(items, isNotEmpty);
      expect(items.length, equals(1));
      expect(items.first.url, contains('hiker://page/detail?id=song_123'));
      expect(items.first.url, contains('@rule='));
      expect(items.first.url, contains('setResult'));

      engine.dispose();
    });

    test('RuleItem.fromJson 防御性兼容未序列化的 HikerUrlBuilder Map 结构', () {
      final json = {
        'title': '示例',
        'url': {
          '__hikerUrl': true,
          'url': 'https://example.com/item/1',
          'actions': [
            ['rule', 'js:setResult([])']
          ]
        }
      };
      final item = RuleItem.fromJson(json);
      expect(item.url, equals('https://example.com/item/1@rule=js:setResult([])'));
    });
  });
}
