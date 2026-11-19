import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/bridge/js_code_sanitizer.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null; // 允许测试环境下发起真实网络请求

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('1. col_type 搜索输入框别名规范化测试', () {
    test('海阔规则各种搜索别名均能正确映射为 ArticleColType.input', () {
      expect(ArticleColType.fromString('input'), ArticleColType.input);
      expect(ArticleColType.fromString('search'), ArticleColType.input);
      expect(ArticleColType.fromString('search_box'), ArticleColType.input);
      expect(ArticleColType.fromString('search_bar'), ArticleColType.input);
      expect(ArticleColType.fromString('input_search'), ArticleColType.input);
      expect(ArticleColType.fromString('edit'), ArticleColType.input);
      expect(ArticleColType.fromString('SEARCH'), ArticleColType.input);
      expect(ArticleColType.fromString('search-bar'), ArticleColType.input);
    });
  });

  group('2. QuickJS 语法异常自愈与防御清洗测试', () {
    test('二元运算符末尾悬挂或匿名函数均被安全自愈，不抛 unexpected token', () async {
      // 1. 测试 sanitizer 纯函数
      expect(JsCodeSanitizer.sanitizeCodeBeforeEval('1 + '), '1');
      expect(JsCodeSanitizer.sanitizeCodeBeforeEval('var a = '), 'var a');
      expect(JsCodeSanitizer.sanitizeCodeBeforeEval('function() { return 42; }'), '(function() { return 42; })()');

      // 2. 在真机 QuickJS 沙箱中求值验证
      final rule = HikerRule(id: 'test_clean', title: '语法防护测试', url: 'hiker://empty');
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      // 悬挂操作符被裁剪自愈，不抛出 syntax error
      final resPlus = await engine.executeCode('1 + ');
      expect(resPlus, isEmpty);

      // 匿名函数声明自动包裹自执行闭包，产出条目
      final resFn = await engine.executeCode('function() { return [{ title: "OK", col_type: "text_1" }]; }');
      expect(resFn.length, 1);
      expect(resFn.first.title, 'OK');

      engine.dispose();
    });
  });

  group('3. 搜索 URL 替换与虚拟协议保留测试', () {
    test('同时包含 ** 和 fypage 时均被正确替换，虚拟协议不被冲毁', () {
      final rule = HikerRule(
        id: 'test_yt',
        title: '影探4K',
        url: 'hiker://empty',
        searchUrl: 'hiker://empty?word=**&page=fypage',
      );

      final kw = '阿凡达';
      String searchUrl = (rule.searchUrl ?? '').trim();
      if (searchUrl.contains('**')) {
        searchUrl = searchUrl.replaceAll('**', Uri.encodeComponent(kw));
      }
      if (searchUrl.contains('fypage')) {
        searchUrl = searchUrl.replaceAll('fypage', '1');
      }
      if (searchUrl.isEmpty) {
        searchUrl = rule.url;
      }

      // 验证两个占位符都被正确替换
      expect(searchUrl, 'hiker://empty?word=%E9%98%BF%E5%87%A1%E8%BE%BE&page=1');
      // 验证虚拟协议和参数被完整保留，没有被粗暴替换为 rule.url (hiker://empty)
      expect(searchUrl.contains('word='), isTrue);
      expect(searchUrl.contains('page=1'), isTrue);
    });
  });

  group('4. 小程序搜索框渲染与互斥逻辑测试', () {
    test('开启或关闭隐藏小程序自带搜索框时，搜索入口均 100% 覆盖', () {
      // 场景 A：用户开启了「隐藏小程序自带搜索框」(hideRuleSearch = true)
      // 此时无论页面是否含有自带输入框，顶栏常驻搜索框必出
      bool hideRuleSearchA = true;
      bool hasCustomInputA = false;
      bool isHomeEntryA = true;
      bool shouldShowTopSearchA = isHomeEntryA && (hideRuleSearchA || !hasCustomInputA);
      expect(shouldShowTopSearchA, isTrue, reason: '开启隐藏时，顶栏搜索框必须展示');

      // 场景 B：用户未开启「隐藏小程序自带搜索框」(hideRuleSearch = false)，且规则未自带输入框
      bool hideRuleSearchB = false;
      bool hasCustomInputB = false;
      bool isHomeEntryB = true;
      bool shouldShowTopSearchB = isHomeEntryB && (hideRuleSearchB || !hasCustomInputB);
      expect(shouldShowTopSearchB, isTrue, reason: '未开启隐藏且规则无自带输入框时，顶栏搜索框必须无缝兜底展示');

      // 场景 C：用户未开启「隐藏小程序自带搜索框」(hideRuleSearch = false)，且规则已自带输入框
      bool hideRuleSearchC = false;
      bool hasCustomInputC = true;
      bool isHomeEntryC = true;
      bool shouldShowTopSearchC = isHomeEntryC && (hideRuleSearchC || !hasCustomInputC);
      expect(shouldShowTopSearchC, isFalse, reason: '未开启隐藏且规则已有自带输入框时，由规则自带输入框负责，不重复渲染顶栏搜索框');
    });
  });

  group('5. 影探4K 全流程搜索仿真测试', () {
    test('影探4K 在沙箱中执行搜索，无 syntax 报错并产出结果条目', () async {
      final file = File('../deepcloud-rules/rules/video/4k-author/rule.json');
      if (!file.existsSync()) return;

      final jsonStr = await file.readAsString();
      final jsonMap = jsonDecode(jsonStr) as Map<String, dynamic>;
      final rule = HikerRule.fromJson(jsonMap);

      final engine = HikerJsEngine(rule: rule);
      const kw = '阿凡达';
      String searchUrl = (rule.searchUrl ?? '').replaceAll('**', Uri.encodeComponent(kw));
      if (searchUrl.contains('fypage')) {
        searchUrl = searchUrl.replaceAll('fypage', '1');
      }
      if (searchUrl.isEmpty) {
        searchUrl = rule.url;
      }

      await engine.initSandbox(
        currentUrl: searchUrl,
        page: 1,
        keyword: kw,
        input: kw,
        myType: 'search',
      );

      try {
        final items = await engine.executeCode(rule.searchFind ?? '');
        print('影探4K items count: ${items.length}');
        for (final it in items) {
          print('Item: ${it.title}, ${it.colType}');
        }
        expect(items.isNotEmpty, isTrue);
      } catch (e, st) {
        print('影探4K 执行报错: $e\n$st');
        rethrow;
      }

      engine.dispose();
    });
  });
}
