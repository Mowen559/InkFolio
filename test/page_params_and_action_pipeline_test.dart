import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔页面级参数 (setPageParams & getPageParams) 测试', () {
    test('沙箱支持 setPageParams 与 getPageParams 读写并同步宿主', () async {
      final rule = HikerRule(
        id: 'test_rule',
        title: '测试规则',
        url: 'hiker://empty',
        findRule: 'js:[]',
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(
        currentUrl: 'hiker://page/ali_list?p=1',
        initialPageParams: {'initKey': 'initVal'},
      );

      // 执行测试脚本：读取初始参数，写入新参数，再次读取
      final result = await engine.executeCode('''
        js:
        var before = getPageParams('initKey');
        setPageParams({ addedKey: 'addedVal', count: 123 });
        var after = getPageParams('addedKey');
        var full = getPageParams();
        setResult([{
          title: before + ' -> ' + after,
          url: 'hiker://empty',
          extra: full
        }]);
      ''');

      expect(result.isNotEmpty, isTrue);
      expect(result.first.title, equals('initVal -> addedVal'));
      expect(engine.pageParams['initKey'], equals('initVal'));
      expect(engine.pageParams['addedKey'], equals('addedVal'));
      expect(engine.pageParams['count'], equals(123));

      engine.dispose();
    });

    test(r'$.toString 正确序列化函数与捕获的参数为自执行闭包', () async {
      final rule = HikerRule(
        id: 'test_rule_dsl',
        title: '测试DSL',
        url: 'hiker://empty',
        findRule: 'js:[]',
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty');

      final result = await engine.executeCode(r'''
        js:
        var fnStr1 = $.toString(() => { return 1 + 1; });
        var fnStr2 = $.toString((title, count) => { return title + '_' + count; }, '阿里云', 88);
        setResult([
          { title: fnStr1, url: 'hiker://empty' },
          { title: fnStr2, url: 'hiker://empty' }
        ]);
      ''');

      expect(result.length, equals(2));
      // 验证无参数闭包自执行包装
      expect(result[0].title.startsWith('(') && result[0].title.endsWith(')()'), isTrue);
      // 验证携带参数的闭包自执行包装
      expect(result[1].title.contains('阿里云') && result[1].title.contains('88'), isTrue);

      engine.dispose();
    });
  });

  group('海阔动作链流水线 (splitActionPipeline) 状态机加固测试', () {
    test('输入框组件闭包自执行函数不被分号误切', () {
      const code = '(() => { putMyVar("s", input); refreshPage(); })()';
      final parts = HikerActionParser.splitActionPipeline(code);
      expect(parts.length, equals(1));
      expect(parts.first, equals(code));
    });

    test('以 js: 开头的多语句脚本不被分号误切', () {
      const script = 'js:let a = 1; let b = 2; setResult([{title: a + b}]);';
      final parts = HikerActionParser.splitActionPipeline(script);
      expect(parts.length, equals(1));
      expect(parts.first, equals(script));
    });

    test('复合动作：前置 toast 与后置脚本正确拆分且保护内部分号', () {
      const pipeline = 'toast://正在加载;js:putMyVar("search", input);refreshPage();';
      final parts = HikerActionParser.splitActionPipeline(pipeline);
      expect(parts.length, equals(2));
      expect(parts[0], equals('toast://正在加载'));
      expect(parts[1], equals('js:putMyVar("search", input);refreshPage();'));
    });

    test('JSON 协议结构内部的分号与大括号不被破坏', () {
      const jsonAction = 'input://{"title":"筛选;排序","js":"putMyVar(\'f\', 1);refreshPage();"}';
      final parts = HikerActionParser.splitActionPipeline(jsonAction);
      expect(parts.length, equals(1));
      expect(parts.first, equals(jsonAction));
    });
  });
}
