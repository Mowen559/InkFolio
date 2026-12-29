import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/router/hiker_action_parser.dart';
import 'package:deepcloud_mobile/core/engine/hiker_ui_actions.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔多动作流水线 (Action Pipeline) 切分与协议扩展测试', () {
    test('正确切分包含分号的多动作管道，且保护 @lazyRule 内部 JS 分号', () {
      // 1. toast + lazyRule 复合管道
      const pipe1 = 'toast://正在全力解析，请稍候;@lazyRule=.js:var a = 10; var b = 20; return a + b;';
      final res1 = HikerActionParser.splitActionPipeline(pipe1);
      expect(res1.length, equals(2));
      expect(res1[0], equals('toast://正在全力解析，请稍候'));
      expect(res1[1], equals('@lazyRule=.js:var a = 10; var b = 20; return a + b;'));

      // 2. copy + toast 复合管道
      const pipe2 = 'copy://magnet:?xt=urn:btih:12345;toast://磁力链接已复制到剪贴板';
      final res2 = HikerActionParser.splitActionPipeline(pipe2);
      expect(res2.length, equals(2));
      expect(res2[0], equals('copy://magnet:?xt=urn:btih:12345'));
      expect(res2[1], equals('toast://磁力链接已复制到剪贴板'));

      // 3. 单一动作不被过度拆分
      const single1 = 'lazyRule=.js:var x = 1; return x;';
      final res3 = HikerActionParser.splitActionPipeline(single1);
      expect(res3.length, equals(1));
      expect(res3[0], equals(single1));

      // 4. 三段连续管道
      const pipe3 = 'toast://第一步;copy://https://example.com;toast://第二步已完成';
      final res4 = HikerActionParser.splitActionPipeline(pipe3);
      expect(res4.length, equals(3));
      expect(res4[0], equals('toast://第一步'));
      expect(res4[1], equals('copy://https://example.com'));
      expect(res4[2], equals('toast://第二步已完成'));
    });

    test('正确解析 copy://, share://, pics:// 等多媒体与交互协议', () {
      // copy://
      final navCopy = HikerActionParser.parseNavigation('copy://https://deepcloud.app/share/token123');
      expect(navCopy.kind, equals(HikerNavKind.copy));
      expect(navCopy.url, equals('https://deepcloud.app/share/token123'));

      // share://
      final navShare = HikerActionParser.parseNavigation('share://【海阔规则】云盘君 https://pan.quark.cn');
      expect(navShare.kind, equals(HikerNavKind.share));
      expect(navShare.url, equals('【海阔规则】云盘君 https://pan.quark.cn'));

      // pics://
      final navPics = HikerActionParser.parseNavigation('pics://https://img.com/1.jpg&&https://img.com/2.png&&https://img.com/3.webp');
      expect(navPics.kind, equals(HikerNavKind.pics));
      expect(navPics.picUrls, isNotNull);
      expect(navPics.picUrls!.length, equals(3));
      expect(navPics.picUrls![0], equals('https://img.com/1.jpg'));
      expect(navPics.picUrls![1], equals('https://img.com/2.png'));
      expect(navPics.picUrls![2], equals('https://img.com/3.webp'));
    });
  });

  group('海阔动态 UI Actions 响应式状态机测试', () {
    final initialItems = [
      RuleItem(title: '标题1', url: 'http://1', extra: {'id': 'item_1'}),
      RuleItem(title: '标题2', url: 'http://2', extra: {'id': 'item_2', 'cls': 'group_a'}),
      RuleItem(title: '标题3', url: 'http://3', extra: {'id': 'item_3', 'cls': 'group_a'}),
    ];

    test('addItemBefore 与 addItemAfter 精准定位插入', () {
      final actBefore = HikerUiAction(
        action: 'addItemBefore',
        targetId: 'item_2',
        payload: {'title': '插入在2之前', 'url': 'http://before', 'extra': {'id': 'item_before'}},
      );
      final r1 = HikerUiActions.applyActions(initialItems, [actBefore]);
      expect(r1.length, equals(4));
      expect(r1[1].title, equals('插入在2之前'));
      expect(r1[2].title, equals('标题2'));

      final actAfter = HikerUiAction(
        action: 'addItemAfter',
        targetId: 'item_2',
        payload: {'title': '插入在2之后', 'url': 'http://after', 'extra': {'id': 'item_after'}},
      );
      final r2 = HikerUiActions.applyActions(initialItems, [actAfter]);
      expect(r2.length, equals(4));
      expect(r2[1].title, equals('标题2'));
      expect(r2[2].title, equals('插入在2之后'));
    });

    test('updateItem 增量更新已存在条目且继承原有属性', () {
      final actUpdate = HikerUiAction(
        action: 'updateItem',
        targetId: 'item_2',
        payload: {
          'title': '标题2已更新',
          'desc': '新增描述文本',
          'extra': {'selected': true},
        },
      );
      final r = HikerUiActions.applyActions(initialItems, [actUpdate]);
      expect(r.length, equals(3));
      expect(r[1].title, equals('标题2已更新'));
      expect(r[1].desc, equals('新增描述文本'));
      expect(r[1].url, equals('http://2')); // 原有 URL 保持继承
      expect(r[1].extra?['selected'], isTrue);
      expect(r[1].extra?['id'], equals('item_2')); // 原有 ID 保持继承
    });

    test('updateItem 支持 pic_url/picture/cover 图片别名更新', () {
      final actUpdate = HikerUiAction(
        action: 'updateItem',
        targetId: 'item_2',
        payload: {
          'pic_url': 'https://av-league.com/image/act/39408/39408-0.jpg',
          'extra': {'id': 'item_2'},
        },
      );
      final r = HikerUiActions.applyActions(initialItems, [actUpdate]);
      expect(r[1].img, 'https://av-league.com/image/act/39408/39408-0.jpg');
      expect(r[1].title, '标题2');
      expect(r[1].extra['id'], 'item_2');
    });

    test('deleteItem 与 deleteItemByCls 准确移除条目', () {
      // 1. deleteItem
      final actDel = HikerUiAction(action: 'deleteItem', targetId: 'item_2');
      final r1 = HikerUiActions.applyActions(initialItems, [actDel]);
      expect(r1.length, equals(2));
      expect(r1.any((it) => it.title == '标题2'), isFalse);

      // 2. deleteItemByCls 批量移除
      final actDelCls = HikerUiAction(action: 'deleteItemByCls', cls: 'group_a');
      final r2 = HikerUiActions.applyActions(initialItems, [actDelCls]);
      expect(r2.length, equals(1));
      expect(r2[0].title, equals('标题1'));
    });
  });

  group('HikerJsEngine 沙箱内动态 UI Action 派发与闭环测试', () {
    test('沙箱脚本调用 addItemBefore 能正确回调 onUiAction', () async {
      final rule = HikerRule(
        id: 'test_rule_1',
        title: '测试规则',
        url: 'https://test.com',
        findRule: 'js:[]',
      );
      final engine = HikerJsEngine(rule: rule);

      final List<HikerUiAction> receivedActions = [];
      engine.onUiAction = (act) {
        receivedActions.add(act);
      };

      await engine.initSandbox(currentUrl: 'https://test.com', page: 1, input: '');

      // 执行调用 addItemBefore 的 JS 脚本
      const jsCode = '''
        addItemBefore('target_id', {
          title: '动态插入的新卡片',
          url: 'http://test.com/new',
          col_type: 'movie_1',
          extra: { id: 'card_999' }
        });
        updateItem('target_id', {
          title: '已变更标题'
        });
      ''';

      await engine.executeCode('js:$jsCode');

      expect(receivedActions.length, equals(2));
      expect(receivedActions[0].action, equals('addItemBefore'));
      expect(receivedActions[0].targetId, equals('target_id'));
      expect(((receivedActions[0].payload as List).first as Map)['title'], equals('动态插入的新卡片'));

      expect(receivedActions[1].action, equals('updateItem'));
      expect(receivedActions[1].targetId, equals('target_id'));
      expect((receivedActions[1].payload as Map)['title'], equals('已变更标题'));

      engine.dispose();
    });
  });

  group('海阔输入框 (ArticleColType.input) 与纯 JS 脚本协议执行测试', () {
    test(r'纯 JS 闭包代码与 $.toString 生成的自执行函数能被正确解析为 eval 脚本动作', () {
      const closureScript = r'''(() => {
        input = input.trim();
        if ($.require("alitest").test(input)) {
            clearMyVar("s");
            return "hiker://page/aliyun?page=fypage&realurl=" + encodeURIComponent(input) + "&sharePwd=";
        }
        putMyVar("s", input);
        refreshPage();
        return "hiker://empty";
      })()''';

      final scriptAct = HikerActionParser.parseScriptAction(closureScript);
      expect(scriptAct, isNotNull);
      expect(scriptAct!.marker, equals('eval'));
      expect(scriptAct.code, contains('putMyVar("s", input)'));
      expect(scriptAct.baseUrl, equals('hiker://empty'));
    });

    test('以 js: 或 JS 语法关键字开头的独立代码片段均被识别为 eval 脚本', () {
      const code1 = 'js:putMyVar("test", 123); refreshPage(); return "hiker://empty";';
      final act1 = HikerActionParser.parseScriptAction(code1);
      expect(act1, isNotNull);
      expect(act1!.marker, equals('eval'));
      expect(act1.code, equals('putMyVar("test", 123); refreshPage(); return "hiker://empty";'));

      const code2 = 'var a = 1; let b = 2; refreshPage();';
      final act2 = HikerActionParser.parseScriptAction(code2);
      expect(act2, isNotNull);
      expect(act2!.marker, equals('eval'));
      expect(act2.code, equals(code2));
    });

    test('沙箱执行纯 eval 闭包脚本并正确透传 input 变量', () async {
      final rule = HikerRule(
        id: 'test_rule_search',
        title: '云盘君.简测试',
        url: 'hiker://empty##fypage',
        findRule: 'js:[]',
      );
      final engine = HikerJsEngine(rule: rule);

      bool refreshCalled = false;
      engine.onRefresh = () {
        refreshCalled = true;
      };

      String savedKey = '';
      String savedVal = '';
      engine.onVarChanged = (k, v) {
        savedKey = k;
        savedVal = v;
      };

      // 模拟用户在输入框输入 "凡人修仙传"
      const userInput = '  凡人修仙传  ';
      await engine.initSandbox(
        currentUrl: 'hiker://empty',
        page: 1,
        input: userInput,
      );

      const searchScript = '''(() => {
        input = input.trim();
        putMyVar("s", input);
        refreshPage();
        return "hiker://empty";
      })()''';

      final res = await engine.executeCode('js:$searchScript');

      expect(refreshCalled, isTrue);
      expect(savedKey, equals('云盘君.简测试@s'));
      expect(savedVal, equals('凡人修仙传'));
      expect(res.isEmpty, isTrue);

      engine.dispose();
    });
  });
}
