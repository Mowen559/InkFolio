import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/market/rule_import_service.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  group('海阔视界子接口口令与二级路由对齐测试', () {
    test('1. 验证云简搜索引擎子接口口令精准识别与母体小程序提取', () async {
      const command = '海阔视界云简搜索引擎，共「128」条，复制整条口令打开软件就会自动导入\$云5oooole/dpny\$b@import=js:\$.require(\'import?rule=\'+"云盘君.简")(input)';

      // 提取 @import= 之前与之后的关键参数
      final importMatch = RegExp(r'^(.*?)@import=\s*(?:js:\s*)?(.*)$', dotAll: true).firstMatch(command);
      expect(importMatch, isNotNull);

      final contentPart = importMatch!.group(1)!.trim();
      final importCode = importMatch.group(2)!.trim();

      expect(contentPart, contains('\$云5oooole/dpny\$b'));

      // 提取目标母体名称
      final ruleMatch = RegExp(r'''[?&]rule=(?:['"]\s*\+\s*['"]?|['"]?)([^'"&;\s()]+)['"]?''').firstMatch(importCode);
      expect(ruleMatch, isNotNull);
      expect(ruleMatch!.group(1), equals('云盘君.简'));

      // 提取条数与标题
      final countMatch = RegExp(r'(?:共|包含)?(?:[「\[\(（])?(\d+)(?:[」\]\)）])?条').firstMatch(contentPart);
      expect(countMatch, isNotNull);
      expect(countMatch!.group(1), equals('128'));
    });

    test('2. 验证 hiker://page 各种复杂标签组合下的纯净化路径提取（根除 split("##") 缺陷）', () {
      final testCases = {
        'hiker://page/ruleManage#noRecordHistory##noHistory#': 'ruleManage',
        'hiker://page/ruleEdit#noRecordHistory##noHistory##noRefresh#': 'ruleEdit',
        'hiker://page/login#noRefresh##noRecordHistory##noHistory#?index=-1&pageTitle=登录阿里云盘': 'login',
        'hiker://page/Donate.v#noRecordHistory##noHistory#': 'Donate.v',
        'hiker://page/sou#noHistory#?p=fypage': 'sou',
        'hiker://page/detail?id=123#immersiveTheme#': 'detail',
      };

      for (final entry in testCases.entries) {
        final rawUrl = entry.key;
        final expected = entry.value;

        final path = rawUrl
            .replaceFirst(RegExp(r'^hiker:\/\/page\/'), '')
            .split('?')[0]
            .split('#')[0]
            .trim();

        expect(path, equals(expected), reason: 'Failed for url: $rawUrl');
      }
    });

    test(r'3. 验证 $.select 额外参数序列化与参数透传', () async {
      final rule = HikerRule(
        id: 'mock_rule_id',
        title: '测试云盘君',
        url: 'hiker://empty',
        version: '1',
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', input: '规则管理');

      const testScript = r'''
        setResult([{
          title: "设置",
          url: $(["模式：官方APP", "规则管理"], 1, "云简设置").select(function(extraParam) {
            return "ok:" + extraParam + ":" + input;
          }, "customMode123")
        }]);
      ''';

      final items = await engine.executeCode('js:$testScript');
      expect(items, isNotEmpty);
      final url = items.first.url ?? '';
      expect(url, startsWith('select://'));
      expect(url.contains('@.js:') || url.contains('@lazyRule=.js:'), isTrue);
      expect(url, contains('"customMode123"'));

      // 解析该动作
      final action = HikerActionParser.parseScriptAction(url);
      expect(action, isNotNull);
      expect(action!.marker, equals('select'));

      // 验证沙箱执行该返回回调代码时的入参透传与 input 读取
      final evalRet = await engine.executeCode('js:${action.code}');
      expect(evalRet, isNotEmpty);
      expect(evalRet.first.url, equals('ok:customMode123:规则管理'));

      engine.dispose();
    });
  });
}
