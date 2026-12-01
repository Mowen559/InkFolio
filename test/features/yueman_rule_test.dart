import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/col_type.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/presentation/components/col_type_resolver.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('海阔青木模板与《阅漫》规则兼容性专项测试', () {
    test('1. JSON.parse 智能容错：直接传入对象或数组不抛出 unexpected token: object', () async {
      final rule = HikerRule(
        id: 'yueman_test',
        title: '阅漫',
        author: '青木',
        url: 'hiker://empty',
        version: '1',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      // 验证在 JS 脚本中对 Object 和 Array 执行 JSON.parse 均安全返回自身
      final checkJs = '''
        (function() {
          var testObj = { name: "全部", url: "https://example.com/all" };
          var parsedObj = JSON.parse(testObj);
          var testArr = [1, 2, 3];
          var parsedArr = JSON.parse(testArr);
          return (parsedObj.name === "全部" && Array.isArray(parsedArr) && parsedArr.length === 3) ? "PASS" : "FAIL";
        })()
      ''';
      final res = await engine.executeCode('js:$checkJs');
      expect(res.isNotEmpty, isTrue);
      expect(res.first.title, equals('PASS'));
      engine.dispose();
    });

    test('2. getMyVar / getVar 原始字符串保真与 myCollection 兜底当前规则名', () async {
      final rule = HikerRule(
        id: 'yueman_test',
        title: '阅漫',
        author: '青木',
        url: 'hiker://empty',
        version: '1',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      // 验证未设置时 myCollection 自动返回当前规则标题 '阅漫'
      final checkMyCollection = '''
        (function() {
          var coll = getMyVar('myCollection');
          return coll;
        })()
      ''';
      final resColl = await engine.executeCode('js:$checkMyCollection');
      expect(resColl.isNotEmpty, isTrue);
      expect(resColl.first.title, equals('阅漫'));

      // 验证 getVar 返回默认 JSON 字符串，随后 JSON.parse(getVar(...)) 正常解析
      final checkGetVar = '''
        (function() {
          var defaultVal = JSON.stringify({ name: "热门", url: "https://example.com/hot" });
          var rawVal = getVar("non_exist_tab", defaultVal);
          var parsed = JSON.parse(rawVal);
          return (parsed && parsed.name === "热门") ? "PASS" : "FAIL";
        })()
      ''';
      final resGetVar = await engine.executeCode('js:$checkGetVar');
      expect(resGetVar.isNotEmpty, isTrue);
      expect(resGetVar.first.title, equals('PASS'));
      engine.dispose();
    });

    test('3. 青木模板 ClassTab 分类加载与 getClass 深度自愈实测', () async {
      final rule = HikerRule(
        id: 'yueman_test',
        title: '阅漫',
        author: '青木',
        url: 'hiker://empty',
        version: '1',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      // 完整模拟 ClassTab 类与 load 逻辑（与青木模板源码 100% 同构）
      final classTabCode = '''
        (function() {
          var QING_TITLE = getMyVar('myCollection');
          var ClassTab = function(classArray, params) {
            Object.assign(this, params);
            this.arr = classArray.map(v => this.init(v));
            this.sign = '\$' + QING_TITLE + '_' + (this.name || '') + '_';
            this.color = this.color || '#12b668';
            this.boundary = this.boundary || 'blank_block';
          };
          ClassTab.prototype = {
            constructor: ClassTab,
            load: function(el) {
              var folded = this.fold && getVar('\$fold_' + this.sign, '');
              var arr = folded ? [this.arr[0]] : this.arr;
              var self = this;
              arr.forEach(function(v) {
                var id = v.id, class_name = v.class_name, class_url = v.class_url;
                var selected = JSON.stringify(self.getClass(id));
                class_name.forEach(function(name, i) {
                  var url = class_url[i];
                  var now = JSON.stringify({ name: name, url: url });
                  el.push({
                    title: selected === now ? '““””' + name : name,
                    url: selected === now ? 'hiker://empty' : ('putVar:' + self.sign + id),
                    col_type: 'scroll_button'
                  });
                });
                el.push({ col_type: self.boundary });
              });
            },
            init: function(classObject) {
              if (typeof classObject.class_name === 'string') classObject.class_name = classObject.class_name.split('&');
              if (typeof classObject.class_url === 'string') classObject.class_url = classObject.class_url.split('&').map(function(v) { return v.trim(); });
              return classObject;
            },
            getClass: function(id) {
              var self = this;
              var defaultClass = this.arr.find(function(item) { return item.id == id; });
              defaultClass = JSON.stringify(defaultClass ? {
                name: defaultClass.class_name[0],
                url: defaultClass.class_url[0]
              } : { name: 'cannot find id: ' + id, url: '' });
              return JSON.parse(getVar(this.sign + id, defaultClass));
            }
          };

          var tabHeader = new ClassTab([
            { id: 'cate', class_name: ['全部', '连载', '完结'], class_url: ['', 'status=1', 'status=2'] },
            { id: 'area', class_name: ['全部', '国漫', '日漫', '韩漫'], class_url: ['', 'area=1', 'area=2', 'area=3'] }
          ], { name: '主分类', fold: false });

          var el = [];
          tabHeader.load(el);
          return el;
        })()
      ''';

      final res = await engine.executeCode('js:$classTabCode');
      expect(res.isNotEmpty, isTrue);
      // 验证没有异常报错条目
      final errorItems = res.where((it) => it.title.contains('异常') || it.title.contains('Error')).toList();
      expect(errorItems.isEmpty, isTrue, reason: '不应该出现规则执行异常');

      // 验证分类条目生成正确
      final scrollButtons = res.where((it) => it.colType == ArticleColType.scrollButton).toList();
      expect(scrollButtons.length, equals(7)); // 3 + 4 = 7 个选项按钮
      expect(scrollButtons[0].title, contains('全部'));
      expect(scrollButtons[1].title, equals('连载'));
      expect(scrollButtons[2].title, equals('完结'));
      expect(scrollButtons[3].title, contains('全部'));
      expect(scrollButtons[4].title, equals('国漫'));
      engine.dispose();
    });

    test('4. Java 反射桩完整性与青木 hijackEnv 重写 request 深度自愈实测', () async {
      final rule = HikerRule(
        id: 'yueman_test',
        title: '阅漫',
        author: '青木',
        url: 'hiker://empty',
        version: '1',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      // 验证原生反射桩存在且可用
      final checkReflectionJs = '''
        (function() {
          if (typeof method_request === 'undefined' || typeof method_request.invoke !== 'function') return "FAIL: method_request";
          if (typeof method_require === 'undefined' || typeof method_require.invoke !== 'function') return "FAIL: method_require";
          if (typeof method_setResult === 'undefined' || typeof method_setResult.invoke !== 'function') return "FAIL: method_setResult";
          if (typeof javaContext === 'undefined') return "FAIL: javaContext";
          return "PASS";
        })()
      ''';
      final resRef = await engine.executeCode('js:$checkReflectionJs');
      expect(resRef.isNotEmpty, isTrue);
      expect(resRef.first.title, equals('PASS'));

      // 模拟青木模板 hijackEnv 中的真实重写：在 request 内部调用 method_request.invoke(javaContext, ...)
      final hijackEnvSimulationJs = '''
        (function() {
          // 模拟青木模板 hijackEnv 模块
          var origRequest = request;
          request = function(url, opt) {
            // 劫持层逻辑：加上自定义请求头
            opt = opt || {};
            opt.headers = opt.headers || {};
            opt.headers['X-Hijack-Test'] = 'QingMu';
            return method_request.invoke(javaContext, url, opt);
          };

          // 执行被重写后的 request，请求内部页面或本地数据
          var resp = request('hiker://page/bookshelf');
          return (typeof resp === 'string' && resp.length > 0) ? 'PASS_REQUEST' : 'FAIL_REQUEST';
        })()
      ''';
      final resHijack = await engine.executeCode('js:$hijackEnvSimulationJs');
      expect(resHijack.isNotEmpty, isTrue);
      expect(resHijack.first.title, equals('PASS_REQUEST'));
      engine.dispose();
    });

    test('5. setResult 与 method_setResult 解耦防递归：彻底根除 too many arguments 爆栈 (条目 #440)', () async {
      final rule = HikerRule(
        id: 'yueman_test',
        title: '阅漫',
        author: '青木',
        url: 'hiker://empty',
        version: '1',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      // 模拟青木模板 hijackEnv 对 setResult 的劫持重写（其内部调用 method_setResult.invoke）
      final hijackSetResultJs = '''
        (function() {
          var origSetResult = setResult;
          setResult = function(data) {
            // 青木模板标准重写结构：对数据清洗后通过反射桩保存
            return method_setResult.invoke(javaContext, data);
          };

          // 触发 setResult，验证底层 standardSetResult 直通生效，绝不产生 too many arguments 递归爆栈
          setResult([{ title: "RECURSION_SAFE_PASS", col_type: "text_1" }]);
          return "OK";
        })()
      ''';
      final res = await engine.executeCode('js:$hijackSetResultJs');
      expect(res.isNotEmpty, isTrue);
      expect(res.any((it) => it.title == 'RECURSION_SAFE_PASS'), isTrue);
      engine.dispose();
    });

    test('6. gateFetch 全局网关与 JSON.parse 空串防呆：彻底杜绝 unexpected end of input', () async {
      final rule = HikerRule(
        id: 'yueman_test',
        title: '阅漫',
        author: '青木',
        url: 'hiker://empty',
        version: '1',
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      // 验证 gateFetch 存在且等于 fetch
      final checkGateFetchJs = '''
        (function() {
          if (typeof gateFetch !== 'function') return "FAIL: gateFetch not function";
          if (typeof global.gateFetch !== 'function') return "FAIL: global.gateFetch not function";
          
          // 验证 JSON.parse 对各种空值和非合法 JSON 安全放行，绝不抛出 unexpected end of input
          var p1 = JSON.parse("");
          var p2 = JSON.parse("   ");
          var p3 = JSON.parse("undefined");
          var p4 = JSON.parse("null");
          var p5 = JSON.parse(undefined);
          var p6 = JSON.parse(null);
          if (typeof p1 !== 'object' || typeof p2 !== 'object') return "FAIL: empty string parse";
          return "PASS_GATE_AND_PARSE";
        })()
      ''';
      final res = await engine.executeCode('js:$checkGateFetchJs');
      expect(res.isNotEmpty, isTrue);
      expect(res.first.title, equals('PASS_GATE_AND_PARSE'));
      engine.dispose();
    });

    test('7. 合集沙箱动态切换 MY_RULE.pages 时 fetch 与 \$.require 优先命中当前子站且按规则标题隔离缓存', () async {
      final outerRule = HikerRule(
        id: 'synth_coll_test',
        title: '合成测试合集',
        author: '测试作者',
        url: 'hiker://empty',
        version: '1',
        pagesJson: jsonEncode([
          {
            'name': '函数',
            'path': 'hs',
            'rule': '$.exports = { tag: function() { return "OUTER_HS"; } }; "OUTER_FETCH";',
          }
        ]),
      );
      final engine = HikerJsEngine(rule: outerRule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      final dynamicSwitchJs = '''
        (function() {
          var subA = {
            title: '合成子站A',
            pages: [{
              name: '子站函数A',
              path: 'hs',
              rule: '$.exports = { tag: function() { return "SUB_A_HS"; } }; "SUB_A_FETCH";'
            }]
          };
          var subB = {
            title: '合成子站B',
            pages: [{
              name: '子站函数B',
              path: 'hs',
              rule: '$.exports = { tag: function() { return "SUB_B_HS"; } }; "SUB_B_FETCH";'
            }]
          };

          MY_RULE = subA;
          var fetchA = String(fetch('hiker://page/hs') || '');
          var modA = \$.require('hiker://page/hs').tag();
          var explicitOuter = String(fetch('hiker://page/hs?rule=合成测试合集') || '');

          MY_RULE = subB;
          var fetchB = String(fetch('hiker://page/hs') || '');
          var modB = \$.require('hiker://page/hs').tag();

          return [fetchA.indexOf('SUB_A_FETCH') !== -1, modA, explicitOuter.indexOf('OUTER_FETCH') !== -1, fetchB.indexOf('SUB_B_FETCH') !== -1, modB].join('|');
        })()
      ''';
      final res = await engine.executeCode('js:$dynamicSwitchJs');
      expect(res.isNotEmpty, isTrue);
      expect(res.first.title, equals('true|SUB_A_HS|true|true|SUB_B_HS'));
      engine.dispose();
    });

    test('8. x5ui.show 升级 banner_carousel 时保留 cfg.mark 锚点后缀', () async {
      final rule = HikerRule(
        id: 'synth_x5ui_test',
        title: '合成测试影视',
        author: '测试作者',
        url: 'hiker://empty',
        version: '1',
        pagesJson: jsonEncode([
          {
            'name': 'x5ui',
            'path': 'x5ui',
            'rule': '$.exports = { sdata: {}, show: function() {} };',
          }
        ]),
      );
      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'hiker://empty', page: 1);

      final carouselJs = '''
        (function() {
          var x5ui = \$.require('hiker://page/x5ui');
          var arr = [];
          x5ui.show(arr, [
            { title: '轮播A', img: 'https://example.com/a.jpg', url: 'https://example.com/v/1', desc: '更新中' }
          ], {
            url: 'hiker://page/erji?rule=合成子站&url={url}',
            mark: '#immersiveTheme#'
          });
          return arr;
        })()
      ''';
      final res = await engine.executeCode('js:$carouselJs');
      expect(res.isNotEmpty, isTrue);
      final banner = res.firstWhere((it) => it.colType == ArticleColType.bannerCarousel);
      expect(banner.url, equals('hiker://page/erji?rule=合成子站&url=https://example.com/v/1#immersiveTheme#'));
      final slides = banner.extra['slides'] as List;
      expect(slides.length, equals(1));
      expect((slides.first as Map)['url'], equals('hiker://page/erji?rule=合成子站&url=https://example.com/v/1#immersiveTheme#'));
      engine.dispose();
    });

    testWidgets('9. SlideX x5_webview_single 升级渲染轮播时点击应触发 onItemTap 导航回调', (tester) async {
      RuleItem? tappedItem;
      final webviewBanner = RuleItem(
        title: '推荐轮播',
        colType: ArticleColType.x5WebviewSingle,
        url: 'hiker://files/rules/zetalpha/SlideX.html',
        desc: '190&&list',
        extra: {
          'cls': 'elelist',
          'id': 'x5_db_poster',
          'slides': [
            {
              'title': '合成轮播条目',
              'desc': '全12集',
              'img': '',
              'url': 'hiker://page/erji?id=101#immersiveTheme#',
            },
          ],
        },
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => ColTypeResolver.buildItemWidget(
                context: context,
                item: webviewBanner,
                onTap: () => tappedItem = webviewBanner,
                onItemTapWithParam: (it) => tappedItem = it,
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('立即播放'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(tappedItem, isNotNull);
      expect(tappedItem!.title, equals('合成轮播条目'));
      expect(tappedItem!.url, equals('hiker://page/erji?id=101#immersiveTheme#'));
    });
  });
}
