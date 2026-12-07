import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:deepcloud_mobile/core/engine/js_engine.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  group('跨端垫片与规则执行内核对齐验证 (Cross-Platform Shims Alignment Suite)', () {
    late HikerRule dummyRule;

    setUp(() {
      dummyRule = HikerRule(
        id: '9999',
        title: '对齐测试规则',
        url: 'hiker://empty',
        findRule: '',
      );
    });

    test('1. CryptoUtil 与加解密跨端对齐', () async {
      final engine = HikerJsEngine(rule: dummyRule);
      await engine.initSandbox(currentUrl: dummyRule.url);

      final jsRuntime = engine.jsRuntime;
      final ret = jsRuntime.evaluate('''
        (function() {
          var md5Res = typeof md5 === 'function' ? md5('hello deepcloud') : '';
          var b64Enc = (typeof base64Encode === 'function') ? base64Encode('hello') : '';
          var b64Dec = (typeof base64Decode === 'function') ? base64Decode(b64Enc) : '';
          var hasCryptoUtil = (typeof CryptoUtil !== 'undefined' && CryptoUtil.AES);
          var hasAndroidBase64 = (typeof android !== 'undefined' && android.util && android.util.Base64);
          var hasJavaBase64 = (typeof java !== 'undefined' && java.util && java.util.Base64);

          return JSON.stringify({
            md5Res: md5Res,
            b64Enc: b64Enc,
            b64Dec: b64Dec,
            hasCryptoUtil: Boolean(hasCryptoUtil),
            hasAndroidBase64: Boolean(hasAndroidBase64),
            hasJavaBase64: Boolean(hasJavaBase64)
          });
        })()
      ''');

      if (ret.isError) {
        debugPrint('TEST 1 ERROR: ${ret.stringResult}');
      }
      expect(ret.isError, isFalse);
      expect(ret.stringResult, contains('hasCryptoUtil":true'));
      expect(ret.stringResult, contains('hasAndroidBase64":true'));
      expect(ret.stringResult, contains('hasJavaBase64":true'));
      expect(ret.stringResult, contains('b64Dec":"hello"'));
      expect(ret.stringResult, contains('md5Res":"5613798082040f3671112f92667dbbb4"'));

      engine.dispose();
    });

    test('2. Jsoup DOM 解析方言三剑客 (pdfh, pdfa, pd) 高精度解析', () async {
      final engine = HikerJsEngine(rule: dummyRule);
      await engine.initSandbox(currentUrl: dummyRule.url);

      const testHtml = '''
        <div class="container">
          <ul class="nav-list">
            <li class="item" data-id="1"><a href="/path/1">第一集</a></li>
            <li class="item" data-id="2"><a href="/path/2">第二集</a></li>
            <li class="item" data-id="3"><a href="/path/3">第三集</a></li>
          </ul>
          <div class="desc-box">
            <p class="summary"><b>简介：</b>精彩视界内容</p>
          </div>
        </div>
      ''';

      final jsRuntime = engine.jsRuntime;
      final ret = jsRuntime.evaluate('''
        (function() {
          var html = ${jsonEncode(testHtml)};
          var title = pdfh(html, '.summary&&Text');
          var firstHref = pd(html, '.item,0&&a&&href', 'https://example.com/base/');
          var list = pdfa(html, '.nav-list&&li');
          var secondId = pdfh(html, '.item,1&&data-id');

          return JSON.stringify({
            title: title,
            firstHref: firstHref,
            listCount: list.length,
            secondId: secondId
          });
        })()
      ''');

      if (ret.isError) {
        debugPrint('TEST 1 ERROR: ${ret.stringResult}');
      }
      expect(ret.isError, isFalse);
      // Jsoup Element.text preserves inline adjacency; <b> does not introduce a space.
      expect(ret.stringResult, contains('title":"简介：精彩视界内容"'));
      expect(ret.stringResult, contains('firstHref":"https://example.com/path/1"'));
      expect(ret.stringResult, contains('listCount":3'));
      expect(ret.stringResult, contains('secondId":"2"'));

      engine.dispose();
    });

    test('3. Java/Android 原生反射与容器兼容垫片 (HashMap, ArrayList, Thread.sleep)', () async {
      final engine = HikerJsEngine(rule: dummyRule);
      await engine.initSandbox(currentUrl: dummyRule.url);

      final jsRuntime = engine.jsRuntime;
      final ret = jsRuntime.evaluate('''
        (function() {
          var map = new java.util.HashMap();
          map.put('key1', 'val1');
          map.put('key2', 'val2');

          var list = new java.util.ArrayList();
          list.add('itemA');
          list.add('itemB');

          var now = java.lang.System.currentTimeMillis();
          var encoded = java.net.URLEncoder.encode('海阔 视界', 'UTF-8');
          var decoded = java.net.URLDecoder.decode(encoded, 'UTF-8');

          return JSON.stringify({
            mapVal1: map.get('key1'),
            mapSize: map.size(),
            listVal0: list.get(0),
            listSize: list.size(),
            hasNow: now > 0,
            encoded: encoded,
            decoded: decoded
          });
        })()
      ''');

      if (ret.isError) {
        debugPrint('TEST 1 ERROR: ${ret.stringResult}');
      }
      expect(ret.isError, isFalse);
      expect(ret.stringResult, contains('mapVal1":"val1"'));
      expect(ret.stringResult, contains('mapSize":2'));
      expect(ret.stringResult, contains('listVal0":"itemA"'));
      expect(ret.stringResult, contains('listSize":2'));
      expect(ret.stringResult, contains('hasNow":true'));
      expect(ret.stringResult, contains('decoded":"海阔 视界"'));

      engine.dispose();
    });

    test(r'4. $ 链式 DSL 与生态扩展工具 ($.movie, $.rstrip, $.strip, $.similar)', () async {
      final engine = HikerJsEngine(rule: dummyRule);
      await engine.initSandbox(currentUrl: dummyRule.url);

      final jsRuntime = engine.jsRuntime;
      final ret = jsRuntime.evaluate('''
        (function() {
          var dslUrl = \$('https://test.com/play.mp4').lazyRule(function(p) {
            return input;
          }, { a: 1 }).toString();

          var isMovie = (Array.isArray(\$.movie) && \$.movie.indexOf('mp4') !== -1);
          var stripped = \$.strip('   hello world   ');
          var rstripped = \$.rstrip('file.mp4.bak', '.bak');
          var sim = \$.similar('斗罗大陆 第一季', '斗罗大陆 第1季');

          return JSON.stringify({
            hasLazyRule: dslUrl.indexOf('@lazyRule=') !== -1,
            isMovie: isMovie,
            stripped: stripped,
            rstripped: rstripped,
            simHigh: sim > 60
          });
        })()
      ''');

      if (ret.isError) {
        debugPrint('TEST 1 ERROR: ${ret.stringResult}');
      }
      expect(ret.isError, isFalse);
      expect(ret.stringResult, contains('hasLazyRule":true'));
      expect(ret.stringResult, contains('isMovie":true'));
      expect(ret.stringResult, contains('stripped":"hello world"'));
      expect(ret.stringResult, contains('rstripped":"file.mp4"'));
      expect(ret.stringResult, contains('simHigh":true'));

      engine.dispose();
    });
  });
}
