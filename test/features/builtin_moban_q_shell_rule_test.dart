import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/core/engine/builtin_meta_templates.dart';
import 'package:deepcloud_mobile/core/database/app_database.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    await AppDatabase.instance.database;

    // 确保内置元模板注册表在测试环境中正确载入
    final assetPath = File('assets/rules/moban_q.json').existsSync()
        ? 'assets/rules/moban_q.json'
        : (File('deepcloud-mobile/assets/rules/moban_q.json').existsSync()
            ? 'deepcloud-mobile/assets/rules/moban_q.json'
            : 'test/moban_q_dump.json');
    await BuiltinMetaTemplateRegistry.instance.ensureInitialized(assetPath: assetPath);
  });

  group('阶段一：模板·Q壳规则在未安装元模板时的内置解析能力测试', () {
    // 构造一个典型的模板·Q壳规则，pages 为 null，未安装 模板·Q 规则实体
    late HikerRule shellRule;

    setUp(() {
      shellRule = HikerRule(
        id: 'shell_test_001',
        title: '测试·无依赖壳规则',
        author: '发粪涂墙',
        version: '1.0.0',
        url: 'hiker://empty##fypage',
        colType: 'movie_3',
        group: '模板·Q',
        pages: null, // 没有任何内置 pages
        findRule: '''js:
          putVar('mq-ctx-home-rid123', 'https://example.com');
          var H = getResCode();
          var R = \$.require("hiker://page/auto?rule=模板·Q&k=rid123");
          R.autoPage(H);
        ''',
      );
    });

    test('验证 1: 跨规则 \$.require("hiker://page/auto?rule=模板·Q&k=rid123") 能够被内置元模板命中并导出 autoPage', () async {
      final engine = HikerJsEngine(rule: shellRule);
      await engine.initSandbox(currentUrl: shellRule.url, page: 1, initialHtml: '<html></html>');

      const testScript = '''
        var mod = \$.require("hiker://page/auto?rule=模板·Q&k=rid123");
        var res = {
          hasMod: !!mod,
          hasAutoPage: typeof (mod ? mod.autoPage : undefined) === 'function',
          isDummy: !mod || !mod.autoPage
        };
        JSON.stringify(res);
      ''';

      final resultStr = await engine.evaluateRaw(testScript);
      print('[测试 1] auto 模块返回: $resultStr');

      expect(resultStr, isNotNull);
      final json = jsonDecode(resultStr.toString());
      expect(json['hasMod'], isTrue);
      expect(json['hasAutoPage'], isTrue, reason: '必须成功导出 autoPage 函数');
      expect(json['isDummy'], isFalse, reason: '绝不可退化为 dummy module');
    });

    test('验证 2: 跨规则 \$.require("hiker://page/dtfl2?rule=模板·Q&k=rid123") 成功导出动态分类 run 函数', () async {
      final engine = HikerJsEngine(rule: shellRule);
      await engine.initSandbox(currentUrl: shellRule.url, page: 1, initialHtml: '<html></html>');

      const testScript = '''
        var R = \$.require("hiker://page/dtfl2?rule=模板·Q&k=rid123");
        var res = {
          hasR: !!R,
          hasRun: typeof R.run === 'function',
          isDummy: !R || typeof R.run !== 'function'
        };
        JSON.stringify(res);
      ''';

      final resultStr = await engine.evaluateRaw(testScript);
      print('[测试 2] dtfl2 动态分类模块返回: $resultStr');

      expect(resultStr, isNotNull);
      final json = jsonDecode(resultStr.toString());
      expect(json['hasR'], isTrue);
      expect(json['hasRun'], isTrue, reason: 'dtfl2 必须导出 run 函数');
      expect(json['isDummy'], isFalse);
    });

    test('验证 3: 跨规则 \$.require("hiker://page/Mapping?rule=模板·Q") 成功导出 CMS 特征映射库', () async {
      final engine = HikerJsEngine(rule: shellRule);
      await engine.initSandbox(currentUrl: shellRule.url, page: 1, initialHtml: '<html></html>');

      const testScript = '''
        var mapping = \$.require("hiker://page/Mapping?rule=模板·Q");
        var res = {
          hasMapping: !!mapping,
          hasHome: !!(mapping && mapping.home),
          hasSearch: !!(mapping && mapping.search),
          hasDetail: !!(mapping && mapping.detail)
        };
        JSON.stringify(res);
      ''';

      final resultStr = await engine.evaluateRaw(testScript);
      print('[测试 3] Mapping 特征库返回: $resultStr');

      expect(resultStr, isNotNull);
      final json = jsonDecode(resultStr.toString());
      expect(json['hasMapping'], isTrue);
      expect(json['hasHome'], isTrue, reason: 'Mapping 必须包含 home 特征');
      expect(json['hasSearch'], isTrue, reason: 'Mapping 必须包含 search 特征');
    });

    test('验证 4: fetch("hiker://page/auto?rule=模板·Q") 正确拦截并返回完整 page 定义', () async {
      final engine = HikerJsEngine(rule: shellRule);
      await engine.initSandbox(currentUrl: shellRule.url, page: 1, initialHtml: '<html></html>');

      const testScript = '''
        var rawJson = fetch("hiker://page/auto?rule=模板·Q");
        var parsed = JSON.parse(rawJson);
        var res = {
          path: parsed.path,
          hasRule: typeof parsed.rule === 'string' && parsed.rule.length > 500
        };
        JSON.stringify(res);
      ''';

      final resultStr = await engine.evaluateRaw(testScript);
      print('[测试 4] fetch hiker://page 返回: $resultStr');

      expect(resultStr, isNotNull);
      final json = jsonDecode(resultStr.toString());
      expect(json['path'], equals('auto'));
      expect(json['hasRule'], isTrue, reason: 'fetch 必须能拿到真实的 page 源码');
    });

    test('验证 5: 真实壳规则调度闭环 - 通过内置元模板 autoPage 成功解析标准 CMS HTML 列表', () async {
      // 模拟一个典型的 MacCMS/Mxpro 页面片段 (字符数 > 1000 字节，包含标准头部与 module-items)
      const sampleHtml = '''
        <!DOCTYPE html>
        <html>
        <head>
          <meta charset="utf-8">
          <title>最新电影 - 影视快线</title>
        </head>
        <body>
          <header class="header">
            <nav><a href="/">首页</a><a href="/vodtype/1.html">电影</a></nav>
          </header>
          <div class="module-items">
            <div class="module-item">
              <div class="module-item-title">流浪地球 2</div>
              <div class="module-item-note">HD国语中字</div>
              <a href="/voddetail/123.html" title="流浪地球 2"></a>
              <img src="https://img.example.com/poster1.jpg" />
            </div>
            <div class="module-item">
              <div class="module-item-title">奥本海默</div>
              <div class="module-item-note">BD中英双字</div>
              <a href="/voddetail/456.html" title="奥本海默"></a>
              <img src="https://img.example.com/poster2.jpg" />
            </div>
            <div class="module-item">
              <div class="module-item-title">星际穿越</div>
              <div class="module-item-note">4K超清中字</div>
              <a href="/voddetail/789.html" title="星际穿越"></a>
              <img src="https://img.example.com/poster3.jpg" />
            </div>
          </div>
          <footer><p>Copyright © 2026 DeepCloud Media</p></footer>
        </body>
        </html>
      ''';

      final engine = HikerJsEngine(rule: shellRule);
      await engine.initSandbox(
        currentUrl: shellRule.url,
        page: 1,
        initialHtml: sampleHtml,
        myType: 'home',
      );

      // 壳规则标准的列表调用方式：autoPage 内部通过 setResult 回传数据至 global.d
      final shellListCall = '''
        putVar('mq-ctx-home-rid123', 'https://example.com');
        var H = getResCode();
        var R = \$.require("hiker://page/auto?rule=模板·Q&k=rid123");
        R.autoPage(H);
        var items = (typeof d !== 'undefined' && Array.isArray(d)) ? d : (global.d || []);
        JSON.stringify({
          isArray: Array.isArray(items),
          itemCount: items.length,
          firstTitle: items.length > 0 ? (items[0].title || '') : ''
        });
      ''';

      final execRes = await engine.evaluateRaw(shellListCall);
      print('[测试 5] 壳规则 autoPage 执行原始返回值: \$execRes');

      expect(execRes, isNotNull);
      dynamic json;
      try {
        json = jsonDecode(execRes.toString());
      } catch (e) {
        fail('execRes 解析 JSON 失败: \$e, 原始返回: \$execRes');
      }
      expect(json['isArray'], isTrue, reason: 'autoPage 必须产出数组');
      expect(json['itemCount'], greaterThan(0), reason: '必须成功解析出影片列表条目');
      final itemCount = json['itemCount'];
      final firstTitle = json['firstTitle'];
      print('✓ [测试 5] 成功通过内置模板·Q解析出 \$itemCount 条影片，首条标题: \$firstTitle');
    });

    test('验证 6: 移动端 executeHome() 端到端全链路闭环验证 (List<RuleItem> 原生实体转化)', () async {
      const sampleHtml = '''
        <!DOCTYPE html>
        <html>
        <head>
          <meta charset="utf-8">
          <title>最新电影 - 影视快线</title>
        </head>
        <body>
          <div class="module-items">
            <div class="module-item">
              <div class="module-item-title">流浪地球 2</div>
              <div class="module-item-note">HD国语中字</div>
              <a href="/voddetail/123.html" title="流浪地球 2"></a>
              <img src="https://img.example.com/poster1.jpg" />
            </div>
            <div class="module-item">
              <div class="module-item-title">奥本海默</div>
              <div class="module-item-note">BD中英双字</div>
              <a href="/voddetail/456.html" title="奥本海默"></a>
              <img src="https://img.example.com/poster2.jpg" />
            </div>
          </div>
        </body>
        </html>
      ''';

      final engine = HikerJsEngine(rule: shellRule);
      await engine.initSandbox(
        currentUrl: shellRule.url,
        page: 1,
        initialHtml: sampleHtml,
        myType: 'home',
      );

      final items = await engine.executeHome();
      print('[测试 6] executeHome 返回条目数: \${items.length}');
      expect(items, isNotEmpty, reason: '必须解析出至少 1 个 RuleItem');
      expect(items.any((it) => it.title.contains('流浪地球') || it.title.contains('奥本海默')), isTrue,
          reason: '必须包含流浪地球或奥本海默影视条目');
      print('✓ [测试 6] 成功通过 executeHome() 拿到 \${items.length} 条业务实体，首条标题: \${items.first.title}');
    });
  });
}
