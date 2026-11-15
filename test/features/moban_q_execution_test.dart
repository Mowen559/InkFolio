import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/builtin_meta_templates.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔视界《模板·Q》全功能执行与 MY_RULE.pageList 专项功能测试 (规范 6.4 / 6.5)', () {
    late HikerRule mobanQRule;

    setUpAll(() {
      final file = File('test/moban_q_dump.json');
      expect(file.existsSync(), isTrue, reason: 'test/moban_q_dump.json 必须存在');
      final jsonMap = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      mobanQRule = HikerRule.fromMap(jsonMap);
    });

    test('1. 验证《模板·Q》基础元数据与 53 个子页面完整性', () {
      expect(mobanQRule.title, '模板·Q');
      expect(mobanQRule.pages, isNotNull);
      final decoded = jsonDecode(mobanQRule.pages!);
      expect(decoded is List, isTrue);
      expect((decoded as List).length, greaterThanOrEqualTo(50));
    });

    test('2. 验证折叠模式下 (isUnfolded = false) 执行 find_rule 成功', () async {
      final engine = HikerJsEngine(rule: mobanQRule);
      await engine.initSandbox(
        currentUrl: mobanQRule.url,
        page: 1,
        input: mobanQRule.url,
      );
      // 显式在沙箱中重置展开状态
      engine.jsRuntime.evaluate("putMyVar('pages-unfold', 'false');");

      final bbPage = engine.getSubPage('mo-play-load');
      print('BB Page from engine: name=${bbPage?['name']}, ruleLen=${bbPage?['rule']?.toString().length}');
      final pageListInJs = engine.jsRuntime.evaluate("JSON.stringify(MY_RULE.pageList.find(p => p.name === 'BB.二级mo-play-load'))").stringResult;
      print('BB Page in JS MY_RULE.pageList: $pageListInJs');

      final items = await engine.executeCode(mobanQRule.findRule ?? '');
      expect(items, isNotEmpty, reason: '折叠状态下应成功返回输入框和设置入口');
      expect(items.any((it) => it.title.contains('测试解析')), isTrue);
      engine.dispose();
    });

    test('3. 验证展开模式下 (isUnfolded = true) 执行 find_rule 成功且无 filter 报错', () async {
      final engine = HikerJsEngine(rule: mobanQRule);
      await engine.initSandbox(
        currentUrl: mobanQRule.url,
        page: 1,
        input: mobanQRule.url,
      );
      // 显式在沙箱中设置为展开状态
      engine.jsRuntime.evaluate("putMyVar('pages-unfold', 'true');");

      final bbPage = engine.getSubPage('mo-play-load');
      print('BB Page from engine: name=${bbPage?['name']}, ruleLen=${bbPage?['rule']?.toString().length}');
      final pageListInJs = engine.jsRuntime.evaluate("JSON.stringify(MY_RULE.pageList.find(p => p.name === 'BB.二级mo-play-load'))").stringResult;
      print('BB Page in JS MY_RULE.pageList: $pageListInJs');

      final items = await engine.executeCode(mobanQRule.findRule ?? '');
      print('=== ITEMS COUNT: ${items.length} ===');
      for (final it in items.take(15)) {
        print('ITEM: title="${it.title}", col_type="${it.colType}"');
      }
      expect(items, isNotEmpty, reason: '展开状态下应成功返回全部设置与子页面列表');

      // 验证未出现异常卡片
      final errItem = items.firstWhere(
        (it) => it.title.contains('规则执行异常'),
        orElse: () => items.first,
      );
      if (errItem.title.contains('规则执行异常')) {
        print('FOUND ERROR ITEM: ${errItem.title} | ${errItem.desc}');
      }
      expect(items.any((it) => it.title.contains('规则执行异常')), isFalse,
          reason: '严禁出现 cannot read property filter of undefined 等执行异常');

      // 验证成功解析出 validPages (点击模板可查看代码)
      expect(items.any((it) => it.title.contains('点击模板可查看代码')), isTrue);
      expect(items.any((it) => it.title.contains('AA.一级')), isTrue);
      engine.dispose();
    });

    test('4. 验证在同一个沙箱实例中折叠后连续点击展开（复用沙箱连续执行），100% 成功且无 filter 报错', () async {
      final engine = HikerJsEngine(rule: mobanQRule);
      await engine.initSandbox(
        currentUrl: mobanQRule.url,
        page: 1,
        input: mobanQRule.url,
      );

      // 阶段 1：初始折叠
      engine.jsRuntime.evaluate("putMyVar('pages-unfold', 'false');");
      final foldItems = await engine.executeCode(mobanQRule.findRule ?? '');
      expect(foldItems, isNotEmpty);
      expect(foldItems.any((it) => it.title.contains('测试解析')), isTrue);
      expect(foldItems.any((it) => it.title.contains('规则执行异常')), isFalse);

      // 阶段 2：在同一个沙箱中触发点击展开，并立即执行刷新
      engine.jsRuntime.evaluate("putMyVar('pages-unfold', 'true');");
      final unfoldItems = await engine.executeCode(mobanQRule.findRule ?? '');
      expect(unfoldItems, isNotEmpty);
      expect(unfoldItems.any((it) => it.title.contains('规则执行异常')), isFalse,
          reason: '在同一个沙箱中从折叠切换至展开，严禁出现 cannot read property filter of undefined');
      expect(unfoldItems.any((it) => it.title.contains('点击模板可查看代码')), isTrue);
      expect(unfoldItems.any((it) => it.title.contains('AA.一级')), isTrue);
      expect(unfoldItems.length, greaterThanOrEqualTo(70));

      engine.dispose();
    });

    test('5. 验证点击 BB.二级mo-play-load，能正确执行并产出包含模板源码的 long_text 卡片', () async {
      final engine = HikerJsEngine(rule: mobanQRule);
      await engine.initSandbox(
        currentUrl: mobanQRule.url,
        page: 1,
        input: mobanQRule.url,
      );
      engine.jsRuntime.evaluate("putMyVar('pages-unfold', 'true');");
      final bbPage = engine.getSubPage('mo-play-load');
      print('BB Page from engine: name=${bbPage?['name']}, ruleLen=${bbPage?['rule']?.toString().length}');
      final pageListInJs = engine.jsRuntime.evaluate("JSON.stringify(MY_RULE.pageList.find(p => p.name === 'BB.二级mo-play-load'))").stringResult;
      print('BB Page in JS MY_RULE.pageList: $pageListInJs');

      final items = await engine.executeCode(mobanQRule.findRule ?? '');
      final bbItem = items.firstWhere((it) => it.title.contains('BB.二级mo-play-load'));
      print('BB item title: ${bbItem.title}');
      print('BB item url: ${bbItem.url}');

      // 提取 @rule= 后的代码
      String codeToRun = bbItem.url ?? '';
      if (codeToRun.contains('@rule=')) {
        codeToRun = codeToRun.split('@rule=').sublist(1).join('@rule=');
      }
      codeToRun = HikerJsEngine.cleanJsCodePrefix(codeToRun);
      print('BB codeToRun: $codeToRun');

      // 初始化二级子页面沙箱
      final subEngine = HikerJsEngine(rule: mobanQRule);
      await subEngine.initSandbox(
        currentUrl: 'hiker://empty',
        page: 1,
        input: 'hiker://empty',
      );
      final subItems = await subEngine.executeCode(codeToRun);
      print('Subpage rendered items count: ${subItems.length}');
      for (final it in subItems) {
        print('  SubItem: title len=${it.title.length}, col_type=${it.colType}, desc=${it.desc}');
      }

      expect(subItems, isNotEmpty, reason: '点击模板必须渲染出包含代码的条目');
      expect(subItems.first.colType, ArticleColType.longText, reason: '必须是 long_text 展现源码');
      expect(subItems.first.title, contains('erji'), reason: '源码必须包含对应模板的真实逻辑');
      subEngine.dispose();
      engine.dispose();
    });

    test('6. 验证跨小程序通过 hiker://page/xxx?rule=模板·Q 动态调用母模板子页面', () async {
      // 注册母模板到 BuiltinMetaTemplateRegistry
      BuiltinMetaTemplateRegistry.instance.registerTemplate(mobanQRule);

      // 创建一个模拟的独立第三方小程序
      final thirdPartyRule = HikerRule(
        id: '99999999',
        title: '独立第三方壳规则',
        url: 'https://test.example.com',
        findRule: 'js:var erji = JSON.parse(fetch("hiker://page/erji?rule=模板·Q")); setResult([{ title: "已加载 " + erji.name, col_type: "text_1" }]);',
      );

      final thirdPartyEngine = HikerJsEngine(rule: thirdPartyRule);
      await thirdPartyEngine.initSandbox(
        currentUrl: thirdPartyRule.url,
        page: 1,
        input: thirdPartyRule.url,
      );

      final items = await thirdPartyEngine.executeCode(thirdPartyRule.findRule ?? '');
      expect(items, isNotEmpty, reason: '第三方规则必须能通过 fetch("hiker://page/erji?rule=模板·Q") 拿到母模板代码');
      expect(items.first.title, contains('#定位二级'));
      thirdPartyEngine.dispose();
    });

    test('7. 验证公共缓存 hiker://files/cache/ 跨规则共享与隔离一致性', () async {
      final engineA = HikerJsEngine(rule: mobanQRule);
      await engineA.initSandbox(currentUrl: mobanQRule.url, page: 1, input: mobanQRule.url);
      // 规则 A 写入公共缓存
      engineA.jsRuntime.evaluate("writeFile('hiker://files/cache/test_cross_rule.txt', 'cross_rule_share_ok');");

      final thirdPartyRule = HikerRule(
        id: '88888888',
        title: '另一款规则',
        url: 'https://other.com',
      );
      final engineB = HikerJsEngine(rule: thirdPartyRule);
      await engineB.initSandbox(currentUrl: thirdPartyRule.url, page: 1, input: thirdPartyRule.url);

      // 规则 B 读取公共缓存
      final readRes = engineB.jsRuntime.evaluate("readFile('hiker://files/cache/test_cross_rule.txt', 0)").stringResult;
      expect(readRes, 'cross_rule_share_ok', reason: '公共缓存必须允许跨规则读取');

      engineA.dispose();
      engineB.dispose();
    });
  });
}
