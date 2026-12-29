import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/engine/bridge/engine_network_bridge.dart';
import 'package:deepcloud_mobile/core/engine/bridge/shield_webview_fallback.dart';
import 'package:deepcloud_mobile/core/engine/html_parser.dart';
import 'package:deepcloud_mobile/core/engine/js_engine/js_engine_sandbox_initializer.dart';
import 'package:deepcloud_mobile/core/engine/js_engine/js_engine_subpages.dart';
import 'package:deepcloud_mobile/domain/models/rule.dart';

void main() {
  setUp(() {
    ShieldWebViewFallback.resetStateForTest();
  });

  group('XML CDATA 解包与夸克热榜解析', () {
    test('pdfa/pdfh/xpathQuery 完整提取 XML CDATA 文本与带 & 查询参数的图片 URL', () {
      final xmlBuffer = StringBuffer()..write('<?xml version="1.0" encoding="utf-8"?><body>');
      for (var i = 1; i <= 20; i++) {
        xmlBuffer.write(
          '<item>'
          '<h_t><![CDATA[热榜剧集 $i & 第<1>季]]></h_t>'
          '<h_pic><![CDATA[https://img.example.com/poster_$i.jpg?w=300&h=420]]></h_pic>'
          '<h_desc><![CDATA[评分 9.${i % 10}]]></h_desc>'
          '</item>',
        );
      }
      xmlBuffer.write('</body>');
      final xml = xmlBuffer.toString();

      final items = HikerHtmlParser.pdfa(xml, 'body&&item');
      expect(items.length, 20);
      expect(HikerHtmlParser.pdfh(items.first, 'h_t&&Text'), '热榜剧集 1 & 第<1>季');
      expect(
        HikerHtmlParser.pdfh(items.last, 'h_pic&&Text'),
        'https://img.example.com/poster_20.jpg?w=300&h=420',
      );
      expect(HikerHtmlParser.pdfh(items[4], 'h_desc&&Text'), '评分 9.5');
      expect(
        HikerHtmlParser.xpathQuery(items.first, '//h_t/text()'),
        '热榜剧集 1 & 第<1>季',
      );
      expect(
        HikerHtmlParser.xpathQuery(xml, '//item/h_t/text()', array: true),
        hasLength(20),
      );
    });

    test('parseScript 对不含 CDATA 的常规 HTML 行为零破坏', () {
      const html = '<div class="box"><a href="/v/1" title="测试A &amp; B">测试A & B</a></div>';
      final parser = HikerHtmlParser();
      expect(parser.parseScript(html, 'div.box&&a&&Text', array: false), '测试A & B');
      expect(parser.parseScript(html, 'div.box&&a&&href', array: false), '/v/1');
    });
  });

  group('404/Cloudflare 无头 WebView 自动兜底 (ShieldWebViewFallback)', () {
    const stealthCf404Html = '''
      <!DOCTYPE html>
      <html>
      <head><title>404 Not Found</title></head>
      <body>
      <center><h1>404 Not Found</h1></center>
      <hr><center>nginx</center>
      <script defer src="https://static.cloudflareinsights.com/beacon.min.js"></script>
      </body>
      </html>
    ''';

    const realHtml =
        '<!DOCTYPE html><html><head><title>详情页</title></head><body><div class="stui-content"><h2>唐朝诡事录之长安</h2></div></body></html>';

    test('保留 isCaptchaOrWafResponse 对 404 不误弹人工滑块窗，但静默兜底命中触发', () {
      expect(EngineNetworkBridge.isCaptchaOrWafResponse(stealthCf404Html), isFalse);
      expect(
        ShieldWebViewFallback.shouldAttemptWebViewFallback(
          url: 'https://vip.dy6g.com/dygtv/707867.html',
          rawResponse: stealthCf404Html,
        ),
        isTrue,
      );
    });

    test('正常 200 页面即使引用 challenge-platform / cdn-cgi 也不触发无头 WebView 兜底', () {
      const normalPageWithCfScripts = '''
        <!DOCTYPE html><html><head><title>MissAV</title></head><body>
        <div class="thumbnail">content</div>
        <script src="/cdn-cgi/challenge-platform/scripts/jsd/main.js"></script>
        </body></html>
      ''';
      expect(EngineNetworkBridge.isCaptchaOrWafResponse(normalPageWithCfScripts), isFalse);
      expect(
        ShieldWebViewFallback.shouldAttemptWebViewFallback(
          url: 'https://missav.live/cn/today-hot',
          rawResponse: jsonEncode({
            'statusCode': 200,
            'code': 200,
            'headers': <String, dynamic>{},
            'body': normalPageWithCfScripts,
          }),
        ),
        isFalse,
      );
      expect(
        ShieldWebViewFallback.shouldAttemptWebViewFallback(
          url: 'https://missav.live/cn/today-hot',
          rawResponse: normalPageWithCfScripts,
        ),
        isFalse,
      );
    });

    test('同步兜底 tryResolveSync 在遇到伪装 404 时走 webViewFetch 并兼容 withStatusCode 封装', () {
      var calls = 0;
      final plainOut = ShieldWebViewFallback.tryResolveSync(
        url: 'https://vip.dy6g.com/dygtv/707867.html',
        rawResponse: stealthCf404Html,
        onlyHeaders: false,
        toHex: false,
        withHeaders: false,
        withStatusCode: false,
        webViewFetch: (url, opts) {
          calls++;
          expect(opts['checkJs'], isNotNull);
          return realHtml;
        },
      );
      expect(calls, 1);
      expect(plainOut, realHtml);

      final wrapped404 = jsonEncode({
        'statusCode': 404,
        'code': 404,
        'headers': <String, dynamic>{},
        'body': stealthCf404Html,
        'url': 'https://www.dy6g.com/search.html',
      });
      final metaOut = ShieldWebViewFallback.tryResolveSync(
        url: 'https://www.dy6g.com/search.html',
        rawResponse: wrapped404,
        onlyHeaders: false,
        toHex: false,
        withHeaders: true,
        withStatusCode: true,
        webViewFetch: (_, __) => realHtml,
      );
      final decoded = jsonDecode(metaOut) as Map<String, dynamic>;
      expect(decoded['statusCode'], 200);
      expect(decoded['body'], realHtml);
    });

    test('POST / 静态资源 / onlyHeaders / 失败冷却期守卫不误触发无头 WebView', () {
      var calls = 0;
      expect(
        ShieldWebViewFallback.shouldAttemptWebViewFallback(
          url: 'https://vip.dy6g.com/api/post',
          method: 'POST',
          rawResponse: stealthCf404Html,
        ),
        isFalse,
      );
      expect(
        ShieldWebViewFallback.shouldAttemptWebViewFallback(
          url: 'https://vip.dy6g.com/static/app.js?v=1',
          rawResponse: stealthCf404Html,
        ),
        isFalse,
      );
      expect(
        ShieldWebViewFallback.shouldAttemptWebViewFallback(
          url: 'https://vip.dy6g.com/dygtv/707867.html',
          rawResponse: stealthCf404Html,
          onlyHeaders: true,
        ),
        isFalse,
      );

      // 首次 WebView 兜底仍返回空或拦截页后，同主机 5s 内不重复拉起 WebView
      final first = ShieldWebViewFallback.tryResolveSync(
        url: 'https://dead.dy6g.com/missing.html',
        rawResponse: stealthCf404Html,
        onlyHeaders: false,
        toHex: false,
        withHeaders: false,
        withStatusCode: false,
        webViewFetch: (_, __) {
          calls++;
          return '';
        },
      );
      final second = ShieldWebViewFallback.tryResolveSync(
        url: 'https://dead.dy6g.com/missing2.html',
        rawResponse: stealthCf404Html,
        onlyHeaders: false,
        toHex: false,
        withHeaders: false,
        withStatusCode: false,
        webViewFetch: (_, __) {
          calls++;
          return realHtml;
        },
      );
      expect(first, stealthCf404Html);
      expect(second, stealthCf404Html);
      expect(calls, 1);
    });

    test('resolveAndPrefetch 遇到反爬 404 时自动切入异步无头 WebView 兜底', () async {
      final rule = HikerRule(
        id: 'test-moban-rule',
        title: '模板汇盒测试',
        url: 'https://vip.dy6g.com/dygtv/707867.html',
        findRule: 'js:',
      );
      final subpages = JsEngineSubpageRegistry();
      var wvCalls = 0;
      final snapshot = await JsEngineSandboxInitializer.resolveAndPrefetch(
        rule: rule,
        subpageRegistry: subpages,
        currentUrl: 'https://vip.dy6g.com/dygtv/707867.html',
        page: 1,
        myCate: '',
        initialHtml: null,
        prefetchFetcher: (_, __) async => stealthCf404Html,
        webViewFallback: (url, opts) async {
          wvCalls++;
          return realHtml;
        },
      );
      expect(wvCalls, 0);
      expect(snapshot.preloadedHtml, stealthCf404Html);
    });

    test('hiker://empty## 动态规则根路径不再做无意义预取', () async {
      final rule = HikerRule(
        id: 'test-missav-rule',
        title: 'MissAV',
        url: 'hiker://empty##https://missav.live/##fypage',
        findRule: r'js: $.require("hiker://page/Analysis");',
      );
      final subpages = JsEngineSubpageRegistry();
      var fetchCalls = 0;
      final snapshot = await JsEngineSandboxInitializer.resolveAndPrefetch(
        rule: rule,
        subpageRegistry: subpages,
        currentUrl: 'https://missav.live/',
        page: 1,
        myCate: '',
        initialHtml: null,
        prefetchFetcher: (_, __) async {
          fetchCalls++;
          return '<html>403</html>';
        },
      );
      expect(fetchCalls, 0);
      expect(snapshot.preloadedHtml, isEmpty);
    });
  });
}
