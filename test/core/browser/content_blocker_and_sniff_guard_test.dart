import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:deepcloud_mobile/core/browser/headless_media_sniffer.dart';
import 'package:deepcloud_mobile/core/browser/service/headless_media_url_sniffer.dart';
import 'package:deepcloud_mobile/core/browser/service/headless_webview_eval_helper.dart';
import 'package:deepcloud_mobile/core/browser/service/headless_webview_fetcher.dart';
import 'package:deepcloud_mobile/core/player/local_ephemeral_html_handler.dart';
import 'package:deepcloud_mobile/core/router/action/action_rule_nav_helper.dart';
import 'package:deepcloud_mobile/presentation/components/webview/embedded_webview_config.dart';

void main() {
  test('ContentBlocker helpers do not crash on Windows/desktop when blocking rules or static assets are enabled', () {
    final sniffBlockers = HeadlessWebViewFetcher.buildContentBlockers({
      'blockStaticAssets': true,
      'blockAdTrackers': true,
      'blockRules': ['doubleclick.net'],
    });
    expect(sniffBlockers, isEmpty);

    final cfg = EmbeddedWebviewConfig.fromRaw(
      rawUrl: 'https://example.com',
      extra: {
        'blockStaticAssets': true,
        'blockRules': ['ads.example.com'],
      },
    );
    expect(cfg.buildContentBlockers(), isEmpty);
  });

  test('ActionRuleNavHelper skips headless sniffing for extensionless direct video CDNs like douyinvod', () {
    expect(
      ActionRuleNavHelper.needsHeadlessSniffing(
        'https://v3-colds.douyinvod.com/e3b9e10ae3433d20a969c0125d3f4bd3/6b0811be/video/tos/cn/tos-cn-v-ecaa22/oIDPP4jTEQC8mi8B8Ixo0AziORaqIyEyqgvZt/#isVideo=true#',
      ),
      isFalse,
    );
    expect(
      ActionRuleNavHelper.needsHeadlessSniffing(
        'https://v9-show.douyinvod.com/7ad3d08a567acf124ca92210f7cfe103/6b0815d1/video/tos/cn/tos-cn-v-ecaa22/o88fVBEmIZDGAVFiEK6tC4TjEEFiDReEFZEdfi/#isVideo=true#',
      ),
      isFalse,
    );
    expect(
      ActionRuleNavHelper.needsHeadlessSniffing('https://example.com/player/123'),
      isTrue,
    );
  });

  test('HeadlessWebViewFetcher aligns data URI decoding, timeout (30s), and checkTime (100ms) with Electron', () {
    expect(HeadlessWebViewFetcher.ruleWebViewTimeout({}), const Duration(milliseconds: 30000));
    expect(HeadlessWebViewFetcher.ruleWebViewCheckInterval({}), const Duration(milliseconds: 100));

    final encoded = Uri.encodeComponent('<!DOCTYPE html><html><body>WVWAIT<script>var a={中文:1};</script></body></html>');
    expect(
      HeadlessWebViewFetcher.tryDecodeDataHtml('data:text/html;charset=utf-8,$encoded#r123456'),
      '<!DOCTYPE html><html><body>WVWAIT<script>var a={中文:1};</script></body></html>',
    );
    expect(
      HeadlessWebViewFetcher.tryDecodeDataHtml('data:text/html,<html><body>{unencoded space}</body></html>#r1'),
      '<html><body>{unencoded space}</body></html>',
    );
    expect(
      HeadlessWebViewFetcher.tryDecodeDataHtml('data:text/html;charset=utf-8;base64,PGh0bWw+V1ZXQUlUPC9odG1sPg=='),
      '<html>WVWAIT</html>',
    );
    // 确保编码后的 HTML 中若含未编码 '#' 不会被误截断
    expect(
      HeadlessWebViewFetcher.tryDecodeDataHtml(
        'data:text/html;charset=utf-8,%3Cdiv%20style%3D%22color:#fff%22%3Eok%3C%2Fdiv%3E',
      ),
      '<div style="color:#fff">ok</div>',
    );
  });

  test('LocalEphemeralHtmlHandler serves registered HTML over 127.0.0.1 and returns 404 after unregister', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final handled = await LocalEphemeralHtmlHandler.tryHandle(req);
      if (!handled) {
        req.response.statusCode = HttpStatus.notFound;
        await req.response.close();
      }
    });
    final client = HttpClient();
    try {
      const sampleHtml = '<!DOCTYPE html><html><body>@@RS@@测试</body></html>';
      final token = LocalEphemeralHtmlHandler.registerHtml(sampleHtml);
      final url = LocalEphemeralHtmlHandler.buildLocalUrl(server.port, token);
      expect(url, startsWith('http://127.0.0.1:${server.port}/__ephemeral_html/'));

      final req1 = await client.getUrl(Uri.parse(url));
      final res1 = await req1.close();
      final body1 = await res1.transform(utf8.decoder).join();
      expect(res1.statusCode, HttpStatus.ok);
      expect(res1.headers.contentType?.mimeType, 'text/html');
      expect(body1, sampleHtml);

      LocalEphemeralHtmlHandler.unregister(token);
      final req2 = await client.getUrl(Uri.parse(url));
      final res2 = await req2.close();
      await res2.drain<void>();
      expect(res2.statusCode, HttpStatus.notFound);
    } finally {
      client.close(force: true);
      await server.close(force: true);
    }
  });

  test('Shared hiker-core-shim.bundle.js provides Java Integer hex/byteValue and ByteArrayOutputStream shims', () {
    final bundle = File('assets/shims/hiker-core-shim.bundle.js').readAsStringSync();
    expect(bundle, contains('toHexString'));
    expect(bundle, contains('byteValue'));
    expect(bundle, contains('ByteArrayOutputStream'));
  });

  test('P1 sniffer filters ad/preroll URLs from earlyMediaSniff and preserves target streamCookie safely', () {
    expect(HeadlessMediaUrlSniffer.isMediaStream('https://cdn.example.com/guanggao/5s.mp4'), isFalse);
    expect(HeadlessMediaUrlSniffer.isMediaStream('https://cdn.example.com/ads/preroll.m3u8'), isFalse);
    expect(HeadlessMediaUrlSniffer.isMediaStream('https://cdn.example.com/vod/ep01.m3u8'), isTrue);

    final crossHeaders = HeadlessMediaSniffer.buildPlaybackHeaders(
      streamUri: Uri.parse('https://cdn.stream.com/live/index.m3u8'),
      pageUri: Uri.parse('https://play.site.com/vod/1.html'),
      baseHeaders: const {'Cookie': 'page_secret=1'},
      pageUrl: 'https://play.site.com/vod/1.html',
      cookie: 'page_secret=1',
      streamCookie: 'cdn_token=ok',
    );
    expect(crossHeaders['Origin'], 'https://play.site.com');
    expect(crossHeaders['Referer'], 'https://play.site.com/');
    expect(crossHeaders['Cookie'], 'cdn_token=ok');

    final sameHeaders = HeadlessMediaSniffer.buildPlaybackHeaders(
      streamUri: Uri.parse('https://play.site.com/hls/index.m3u8'),
      pageUri: Uri.parse('https://play.site.com/vod/1.html'),
      baseHeaders: const {},
      pageUrl: 'https://play.site.com/vod/1.html',
      cookie: 'sid=abc',
    );
    expect(sameHeaders['Origin'], 'https://play.site.com');
    expect(sameHeaders['Cookie'], 'sid=abc');

    final mobileUa = HeadlessMediaSniffer.resolveEffectiveUserAgent(const {}, const {}, fallbackUa: 'mobile');
    expect(mobileUa, contains('Android'));
    expect(mobileUa, isNot('mobile'));
    final pcUa = HeadlessMediaSniffer.resolveEffectiveUserAgent(const {'ua': 'pc'}, const {});
    expect(pcUa, contains('Windows NT'));
  });

  test('HeadlessWebViewEvalHelper separates fcbw readiness from ewr extraction and guards window.define', () {
    // 1. fcbw (isWebRule: false): 非布尔真值（DOM 对象 {}、'ok'、1）只代表就绪，必须返回 '' 以继续抓取 outerHTML
    expect(HeadlessWebViewEvalHelper.resolveExtractedResult(null, isWebRule: false), isNull);
    expect(HeadlessWebViewEvalHelper.resolveExtractedResult(false, isWebRule: false), isNull);
    expect(HeadlessWebViewEvalHelper.resolveExtractedResult('false', isWebRule: false), isNull);
    expect(HeadlessWebViewEvalHelper.resolveExtractedResult(const [], isWebRule: false), isNull);
    expect(HeadlessWebViewEvalHelper.resolveExtractedResult(const <String, dynamic>{}, isWebRule: false), '');
    expect(HeadlessWebViewEvalHelper.resolveExtractedResult('ok', isWebRule: false), '');
    expect(HeadlessWebViewEvalHelper.resolveExtractedResult(1, isWebRule: false), '');

    // 2. ewr / 嗅探 (isWebRule: true): 直接提取 checkJs 返回结果；布尔 true 回退读 outerHTML
    expect(HeadlessWebViewEvalHelper.resolveExtractedResult('https://v.example.com/1.m3u8', isWebRule: true), 'https://v.example.com/1.m3u8');
    expect(HeadlessWebViewEvalHelper.resolveExtractedResult(const ['https://a.m3u8'], isWebRule: true), '["https://a.m3u8"]');
    expect(HeadlessWebViewEvalHelper.resolveExtractedResult(true, isWebRule: true), '');

    // 3. checkJs 脚本必须屏蔽并恢复 window.define；waitFor 上限钳制 5000ms
    final script = HeadlessWebViewEvalHelper.buildCheckJsSource('document.querySelector("[data-bg]")', {'https://cdn.example.com/a.wasm'});
    expect(script, contains('window.define = undefined'));
    expect(script, contains('prevDefine'));
    expect(script.contains("document.readyState === 'loading'"), isFalse);

    final guardedScript = HeadlessWebViewEvalHelper.buildCheckJsSource(
      'document.querySelector("[data-bg]")',
      const <String>{},
      requireDomParsed: true,
    );
    expect(guardedScript, contains("document.readyState === 'loading'"));
    expect(HeadlessWebViewEvalHelper.resolveWaitForDuration(const {'waitFor': 8000}), const Duration(milliseconds: 5000));
    expect(HeadlessWebViewEvalHelper.resolveWaitForDuration(const {'waitFor': 200}), const Duration(milliseconds: 200));
    expect(HeadlessWebViewEvalHelper.resolveWaitForDuration(const {}), Duration.zero);
  });
}
