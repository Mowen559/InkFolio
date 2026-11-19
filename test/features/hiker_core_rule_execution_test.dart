import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';
import 'package:deepcloud_mobile/domain/models/rule_item.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  group('海阔规则执行核心能力对齐测试 (Hiker Core Parity Test)', () {
    test('1. 基础 DOM 提取与 HTML 注入测试 (pdfa, pdfh, pd)', () async {
      final rule = HikerRule(
        id: 'test_rule_1',
        title: '测试规则1',
        author: 'AI',
        version: '1',
        url: 'https://example.com',
        findRule: 'js:[]',
      );

      final engine = HikerJsEngine(rule: rule);
      const testHtml = '''
      <html>
        <body>
          <div class="list">
            <div class="item">
              <a href="/video/1.html">第1集</a>
              <img src="/pic/1.jpg" />
            </div>
            <div class="item">
              <a href="/video/2.html">第2集</a>
              <img src="/pic/2.jpg" />
            </div>
          </div>
        </body>
      </html>
      ''';

      await engine.initSandbox(
        currentUrl: 'https://example.com/test',
        initialHtml: testHtml,
      );

      final code = '''
        var d = [];
        var items = pdfa(html, '.list&&.item');
        for (var i = 0; i < items.length; i++) {
          var it = items[i];
          d.push({
            title: pdfh(it, 'a&&Text'),
            url: pd(it, 'a&&href', 'https://example.com'),
            pic_url: pd(it, 'img&&src', 'https://example.com'),
            col_type: 'text_2'
          });
        }
        setResult(d);
      ''';

      final result = await engine.executeCode(code);
      engine.dispose();

      expect(result.length, equals(2));
      expect(result[0].title, equals('第1集'));
      expect(result[0].url, equals('https://example.com/video/1.html'));
      expect(result[0].picUrl, equals('https://example.com/pic/1.jpg'));
      expect(result[1].title, equals('第2集'));
      expect(result[1].url, equals('https://example.com/video/2.html'));
    });

    test('2. 变量存取与双向映射测试 (putVar, getVar, putMyVar, getMyVar)', () async {
      final rule = HikerRule(
        id: 'test_rule_2',
        title: '测试规则2',
        author: 'AI',
        version: '1',
        url: 'https://example.com',
        findRule: 'js:[]',
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'https://example.com');

      final code = '''
        putVar('test_key', 'test_value_123');
        putMyVar('my_key', 'my_val_456');
        var r1 = getVar('test_key');
        var r2 = getMyVar('my_key');
        setResult([{
          title: r1 + '||' + r2,
          url: 'hiker://empty'
        }]);
      ''';

      final result = await engine.executeCode(code);
      engine.dispose();

      expect(result.length, equals(1));
      expect(result[0].title, equals('test_value_123||my_val_456'));
    });

    test('3. HikerUrlBuilder DSL 自动解包与返回测试', () async {
      final rule = HikerRule(
        id: 'test_rule_3',
        title: '测试规则3',
        author: 'AI',
        version: '1',
        url: 'https://example.com',
        findRule: 'js:[]',
      );

      final engine = HikerJsEngine(rule: rule);
      await engine.initSandbox(currentUrl: 'https://example.com');

      // 返回 HikerUrlBuilder 对象
      final code = r'''
        new $.buildUrl('https://example.com/detail').setRule('js:$.require("erji")');
      ''';

      final result = await engine.executeCode(code);
      engine.dispose();

      expect(result.isNotEmpty, isTrue);
      expect(result[0].url, contains('@rule=js:\$.require("erji")'));
    });
  });
}
